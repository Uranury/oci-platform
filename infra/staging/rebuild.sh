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
# Also the GitHub button: .github/workflows/staging-rebuild.yml runs it on a
# self-hosted runner on the operator's machine.
#
# Needs: tofu, ansible-playbook, the oci CLI with a session for the DEFAULT
# profile (oci session authenticate --profile-name DEFAULT --region
# eu-frankfurt-1), and the admin keys named in
# ansible/inventory-staging/hosts.yml. Everything that must survive between
# runs lives outside the checkout, in $OVERLIFT_STAGING_HOME (default
# ~/.config/overlift-staging), so this working copy and the runner's share it:
#   terraform.tfvars    the variables (see terraform.tfvars.example)
#   terraform.tfstate   OpenTofu's state
#   secrets/            staging's generated database password and JWT secret
#   logs/               a log of every run
#
# The order, and why (see also inventory-staging/hosts.yml):
#   0. tofu init, Ansible collections   a fresh checkout needs both
#   1. tofu destroy                     the VMs, their NSGs and public IPs;
#                                       then wait until OCI has freed their
#                                       boot volumes (quota)
#   2. tofu apply, db_public_ip=true    staging-db gets egress for apt
#   3. forget the old host keys, wait for SSH and cloud-init
#   4. site.yml on staging-db           PostgreSQL (Ubuntu package), appdb empty
#   5. tofu apply                       the temporary public IP goes again
#   6. restore.yml                      production's newest dump into appdb,
#                                       before the API ever starts (it would
#                                       migrate an empty appdb, and the restore
#                                       refuses a non-empty one)
#   7. site.yml on staging-app          nginx, the API (its checks run once,
#                                       in step 8)
#   8. site.yml on both                 the second run: changes nothing, and
#                                       runs every check
#   9. tofu plan                        must show no changes
#  10. oci compute instance list        the two VMs, RUNNING
# Staging makes no off-site backups and has no access to the bucket
# (infra/staging/instances.tf); the restore downloads with your own login.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
export OVERLIFT_STAGING_HOME="${OVERLIFT_STAGING_HOME:-$HOME/.config/overlift-staging}"
home_dir=$OVERLIFT_STAGING_HOME
tfvars=$home_dir/terraform.tfvars
ansible_dir=$(cd "$here/../../ansible" && pwd)
inv=inventory-staging/hosts.yml
profile=DEFAULT

yes=false
# --summary: the full output goes to the log only; the terminal gets the step
# banners, the smoke tests' recap and the VM list. The GitHub button uses it
# (the default there): a public repository's run logs are public, and the full
# output has the operator's address (admin_cidr), the tenancy OCID and the
# email OCI tags resources with.
summary=${GITHUB_ACTIONS:-false}
for arg in "$@"; do
  case $arg in
    --yes) yes=true ;;
    --summary) summary=true ;;
    *) echo "usage: $0 [--yes] [--summary]" >&2; exit 2 ;;
  esac
done

mkdir -p "$home_dir/logs"
chmod 0700 "$home_dir"
log_name=rebuild-$(date -u +%Y%m%dT%H%M%SZ).log
log=$home_dir/logs/$log_name
# fd 3: what the terminal (or the Actions log) shows.
if [ "$summary" = true ]; then
  exec 3>&1 >>"$log" 2>&1
else
  exec > >(tee -a "$log") 2>&1
  exec 3>/dev/null
fi
# Shown in summary mode as well as logged; in full mode stdout already is both.
show() {
  printf '%s\n' "$@"
  [ "$summary" = true ] && printf '%s\n' "$@" >&3
  return 0
}

# The variables for every command that reads them; init, output and state don't.
for cmd in plan apply destroy; do
  export "TF_CLI_ARGS_$cmd=-var-file=$tfvars"
done

start=$(date +%s)
step_no=0
step_name=
step() {
  step_no=$((step_no + 1))
  step_name=$*
  show "" "$(printf '==== %s  step %d: %s  (%s since start)' "$(date -u +%H:%M:%S)" "$step_no" "$*" "$(elapsed)")"
}
elapsed() {
  local s=$(( $(date +%s) - start ))
  printf '%dm%02ds' $((s / 60)) $((s % 60))
}
die() { show "rebuild: $*"; exit 1; }
# A path with $HOME spelled ~, so the Actions log doesn't show the account name.
# The ~ is display text, not an expansion.
# shellcheck disable=SC2088
tilde() {
  case $1 in
    "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;;
    *) printf '%s' "$1" ;;
  esac
}
# Whatever ends the run, say where and point at the full log.
keepalive_pid=
finish() {
  local rc=$?
  if [ -n "$keepalive_pid" ]; then
    kill "$keepalive_pid" 2>/dev/null || true
    wait "$keepalive_pid" 2>/dev/null || true
  fi
  if [ "$rc" -ne 0 ]; then
    show "" "==== FAILED in step $step_no ($step_name) after $(elapsed), exit $rc" \
      "full log on the operator's machine: $(tilde "$log")"
  fi
}
trap finish EXIT

tf() { tofu -chdir="$here" "$@"; }
ap() { (cd "$ansible_dir" && ansible-playbook -i "$inv" "$@"); }
an() { (cd "$ansible_dir" && ansible -i "$inv" "$@"); }

# A session lasts an hour; a rebuild on the Micros can take longer. Refresh
# extends it (up to the session's 24-hour limit) without a new browser login.
session() {
  oci session refresh --profile "$profile" >/dev/null 2>&1 || true
  # Captured first: grep -q in a pipe can end it early, and pipefail would
  # count that as a failure.
  local out
  out=$(oci session validate --profile "$profile" 2>&1 || true)
  grep -q 'Session is valid' <<<"$out" ||
    die "no valid OCI session: oci session authenticate --profile-name $profile --region eu-frankfurt-1"
}

# A token can only be refreshed while it is still valid, and the Ansible
# steps between two OCI steps (site.yml on staging-app, then the full run with
# every check) can take longer than its hour on the Micros. So the session is
# also refreshed every half hour in the background for the whole run; finish()
# stops it. The sleep runs in the background so the TERM ends it at once
# instead of leaving it behind. A failed refresh is left to the next session()
# check, which says what to do.
keepalive() {
  local sleep_pid=
  trap 'kill "$sleep_pid" 2>/dev/null; exit 0' TERM
  while :; do
    sleep 1800 &
    sleep_pid=$!
    wait "$sleep_pid" || true
    oci session refresh --profile "$profile" >/dev/null 2>&1 || true
  done
}

step "preflight"
for cmd in tofu ansible-playbook ansible oci ssh-keygen; do
  command -v "$cmd" >/dev/null || die "$cmd is not installed"
done
[ -f "$tfvars" ] || die "missing $tfvars (see infra/staging/terraform.tfvars.example)"
for key in ~/.ssh/mainapp_keys ~/.ssh/maindbprivate.key; do
  [ -r "$key" ] || die "missing SSH key $key (inventory-staging/hosts.yml)"
done
session
keepalive &
keepalive_pid=$!
show "log: $(tilde "$log")"

# A fresh checkout has neither: both are no-ops when already done.
step "install the OpenTofu providers and Ansible collections"
tf init -input=false -backend-config="path=$home_dir/terraform.tfstate"
(cd "$ansible_dir" && ansible-galaxy collection install -r requirements.yml)

# Ask only when there is something to destroy: from nothing, there isn't.
if [ -n "$(tf state list 2>/dev/null)" ] && ! $yes; then
  show "" \
    "This destroys the staging VMs (overlift-staging-app, overlift-staging-db) and" \
    "everything else in infra/staging's state, then builds them again. Production" \
    "is a separate state and is not touched."
  if [ "$summary" = true ]; then
    printf "Type 'staging' to continue: " >&3
    read -r answer
  else
    read -r -p "Type 'staging' to continue: " answer
  fi
  [ "$answer" = staging ] || die "cancelled"
fi

# Remembered before the destroy, to drop its host key afterwards. Only read
# from a state that holds something: from an empty one, `tofu output` prints
# a "No outputs found" warning on stdout, which would be taken for a value
# (and the boot volume wait below has nothing to wait for anyway).
old_app_ip=
compartment=
if [ -n "$(tf state list 2>/dev/null)" ]; then
  old_app_ip=$(tf output -raw app_public_ip 2>/dev/null || true)
  compartment=$(tf output -raw compartment_id 2>/dev/null || true)
fi

step "tofu destroy"
tf destroy -auto-approve -input=false

# tofu destroy returns while OCI is still terminating the VMs' boot volumes,
# and until they are gone they count toward the tenancy's boot volume quota
# (200 GB free: production's two plus two staging pairs is over it, so the
# apply fails with QuotaExceeded). Wait for them, at most 15 minutes.
if [ -n "$compartment" ]; then
  echo "waiting for the old staging boot volumes to finish terminating"
  for _ in $(seq 1 90); do
    # The backticks are JMESPath literals for the CLI, not shell expansions.
    # shellcheck disable=SC2016
    left=$(oci bv boot-volume list --profile "$profile" --auth security_token \
      --compartment-id "$compartment" --all \
      --query 'length(data[?starts_with("display-name", `overlift-staging`) && "lifecycle-state" == `TERMINATING`])')
    [ "$left" = 0 ] && break
    sleep 10
  done
  [ "$left" = 0 ] || die "the old staging boot volumes are still terminating after 15 minutes"
fi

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

step "site.yml on staging-app (its checks run in the next step)"
ap site.yml --limit staging-app -e bootstrap_user=ubuntu --skip-tags verify

step "site.yml on both: nothing to change, every check"
recap=$(mktemp)
rc=0
ap site.yml | tee "$recap" || rc=$?
# The smoke tests' verdict, for the summary too (hosts and counts only), and
# also when they fail.
show "$(sed -n '/^PLAY RECAP/,$p' "$recap")"
rm -f "$recap"
[ "$rc" -eq 0 ] || die "site.yml failed (exit $rc)"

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
  --output table | tee /dev/fd/3

show "" "==== done in $(elapsed)"
# The full log only: the summary leaves the address out.
echo "staging-app: http://$app_ip/   log: $log"
