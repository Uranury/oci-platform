#!/usr/bin/env bash
# The single button: provisions the whole project from scratch on the
# staging pair, or deletes and recreates it if it exists (SIS5, task 4).
# OpenTofu (re)creates the two VMs, Ansible builds them, the database gets
# production's newest off-site dump, every check runs, and it ends by listing
# the running VMs as OCI sees them.
#
#   infra/staging/rebuild.sh          asks first if there is something to destroy
#   infra/staging/rebuild.sh --yes    never asks
#
# Needs: tofu, ansible-playbook, the oci CLI with a session for the DEFAULT
# profile (oci session authenticate --profile-name DEFAULT --region
# eu-frankfurt-1), infra/staging/terraform.tfvars, and the admin keys named in
# ansible/inventory-staging/hosts.yml. A log of the whole run is written to
# infra/staging/logs/ (gitignored).
#
# The order, and why (see also inventory-staging/hosts.yml):
#   0. tofu init, Ansible collections   a fresh checkout needs both
#   1. tofu destroy                     the VMs, their NSGs and public IPs
#   2. tofu apply, db_public_ip=true    staging-db gets egress for apt and the pull
#   3. forget the old host keys, wait for SSH and cloud-init
#   4. site.yml on staging-db           PostgreSQL in Podman, appdb empty
#   5. tofu apply                       the temporary public IP goes again
#   6. restore.yml                      production's newest dump into appdb,
#                                       before the API ever starts (it would
#                                       migrate an empty appdb, and the restore
#                                       refuses a non-empty one)
#   7. site.yml on staging-app          nginx, the API, the off-site backup
#                                       (its checks wait for step 9)
#   8. an off-site backup               verify wants a recent dump in staging/
#   9. site.yml on both                 the second run: changes nothing, and
#                                       runs every check
#  10. tofu plan                        must show no changes
#  11. oci compute instance list        the two VMs, RUNNING
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
ansible_dir=$(cd "$here/../../ansible" && pwd)
inv=inventory-staging/hosts.yml
profile=DEFAULT

yes=false
case "${1:-}" in
  --yes) yes=true ;;
  "") ;;
  *) echo "usage: $0 [--yes]" >&2; exit 2 ;;
esac

mkdir -p "$here/logs"
log="$here/logs/rebuild-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(tee -a "$log") 2>&1

start=$(date +%s)
step_no=0
step() {
  step_no=$((step_no + 1))
  printf '\n==== %s  step %d: %s  (%s since start)\n' "$(date -u +%H:%M:%S)" "$step_no" "$*" \
    "$(elapsed)"
}
elapsed() {
  local s=$(( $(date +%s) - start ))
  printf '%dm%02ds' $((s / 60)) $((s % 60))
}
die() { echo "rebuild: $*" >&2; exit 1; }

tf() { tofu -chdir="$here" "$@"; }
ap() { (cd "$ansible_dir" && ansible-playbook -i "$inv" "$@"); }
an() { (cd "$ansible_dir" && ansible -i "$inv" "$@"); }

# A session lasts an hour; a rebuild on the Micros can take longer. Refresh
# extends it (up to the session's 24-hour limit) without a new browser login.
session() {
  oci session refresh --profile "$profile" >/dev/null 2>&1 || true
  oci session validate --profile "$profile" 2>&1 | grep -q 'Session is valid' ||
    die "no valid OCI session: oci session authenticate --profile-name $profile --region eu-frankfurt-1"
}

step "preflight"
for cmd in tofu ansible-playbook ansible oci ssh-keygen; do
  command -v "$cmd" >/dev/null || die "$cmd is not installed"
done
[ -f "$here/terraform.tfvars" ] || die "missing $here/terraform.tfvars (see terraform.tfvars.example)"
for key in ~/.ssh/mainapp_keys ~/.ssh/maindbprivate.key; do
  [ -r "$key" ] || die "missing SSH key $key (inventory-staging/hosts.yml)"
done
session
echo "log: $log"

# A fresh checkout has neither: both are no-ops when already done.
step "install the OpenTofu providers and Ansible collections"
tf init -input=false
(cd "$ansible_dir" && ansible-galaxy collection install -r requirements.yml)

# Ask only when there is something to destroy: from nothing, there isn't.
if [ -n "$(tf state list 2>/dev/null)" ] && ! $yes; then
  echo
  echo "This destroys the staging VMs (overlift-staging-app, overlift-staging-db) and"
  echo "everything else in infra/staging's state, then builds them again. Production"
  echo "is a separate state and is not touched."
  read -r -p "Type 'staging' to continue: " answer
  [ "$answer" = staging ] || die "cancelled"
fi

# Remembered before the destroy, to drop its host key afterwards.
old_app_ip=$(tf output -raw app_public_ip 2>/dev/null || true)

step "tofu destroy"
tf destroy -auto-approve -input=false

step "tofu apply, with staging-db's temporary public IP"
session
tf apply -auto-approve -input=false -var db_public_ip=true
app_ip=$(tf output -raw app_public_ip)
db_ip=$(tf output -raw db_private_ip)
echo "staging-app: $app_ip   staging-db: $db_ip (through staging-app)"

step "forget the old host keys, wait for SSH and cloud-init"
# New VMs, new host keys: the private address is the same as before, the
# public one may be. StrictHostKeyChecking=accept-new then takes the new keys.
for host in "$old_app_ip" "$app_ip" "$db_ip"; do
  [ -n "$host" ] && ssh-keygen -R "$host" >/dev/null 2>&1 || true
done
# Ad-hoc, as the image's own login; staging-db through staging-app.
first=(-e bootstrap_user=ubuntu -e jump_user=ubuntu)
an staging-app -m ansible.builtin.wait_for_connection -a 'timeout=900' "${first[@]}"
an staging-db -m ansible.builtin.wait_for_connection -a 'timeout=900' "${first[@]}"
# cloud-init holds the apt lock while it finishes. Exit status 2 means it
# finished with recoverable errors, which doesn't stop a build.
an all -b -m ansible.builtin.shell -a 'cloud-init status --wait >/dev/null; test $? -le 2' "${first[@]}"

step "site.yml on staging-db (empty appdb)"
ap site.yml --limit staging-db "${first[@]}" -e apt_online=true

step "tofu apply: drop staging-db's temporary public IP"
session
tf apply -auto-approve -input=false

step "restore production's newest off-site dump into appdb"
session
ap restore.yml -e restore_target=appdb -e jump_user=ubuntu

step "site.yml on staging-app (checks after the backup)"
ap site.yml --limit staging-app -e bootstrap_user=ubuntu --skip-tags verify

step "an off-site backup, as the timer would run it"
an staging-app -b -m ansible.builtin.command \
  -a 'systemctl --user --machine=tsis1linux-backup@ start tsis1linux-offsite-backup.service'
an staging-app -b -m ansible.builtin.command \
  -a 'journalctl -q --no-pager -o cat -n 3 _SYSTEMD_USER_UNIT=tsis1linux-offsite-backup.service'

step "site.yml on both: nothing to change, every check"
ap site.yml

step "tofu plan: no changes"
session
rc=0
tf plan -detailed-exitcode -input=false || rc=$?
case $rc in
  0) ;;
  2) die "tofu plan shows changes after the rebuild" ;;
  *) die "tofu plan failed" ;;
esac

step "the staging VMs, as OCI lists them"
# The backticks are JMESPath literals for the CLI, not shell expansions.
# shellcheck disable=SC2016
oci compute instance list --profile "$profile" --auth security_token \
  --compartment-id "$(tf output -raw compartment_id)" --lifecycle-state RUNNING \
  --query 'data[?starts_with("display-name", `overlift-staging`)].{name:"display-name", shape:shape, state:"lifecycle-state", created:"time-created"}' \
  --output table

printf '\n==== done in %s. staging-app: http://%s/   log: %s\n' "$(elapsed)" "$app_ip" "$log"
