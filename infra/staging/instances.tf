# The two VMs. Like production's (../instances.tf), minus what only a
# console-made VM needed, plus a shape switch and the temporary db address.

locals {
  ad_name = one([
    for ad in data.oci_identity_availability_domains.ads.availability_domains :
    ad.name if endswith(ad.name, var.availability_domain)
  ])

  instances = {
    app = {
      private_ip       = var.app_private_ip
      nsg_id           = oci_core_network_security_group.app.id
      assign_public_ip = true
      # Production's admin keys: the same laptop logs in to both pairs.
      ssh_key_file = "${path.module}/../../ansible/files/keys/admin-mainapp.pub"
      # No overlift.role = app tag: that tag puts a VM in the dynamic group
      # that may add objects anywhere in the backup bucket (../iam.tf), and
      # the policy can't limit it to a prefix. Staging makes no off-site
      # backups (inventory-staging) and its restores download with the
      # operator's login, so it needs no access to the bucket at all.
      defined_tags = {}
    }
    db = {
      private_ip       = var.db_private_ip
      nsg_id           = oci_core_network_security_group.db.id
      assign_public_ip = false
      ssh_key_file     = "${path.module}/../../ansible/files/keys/admin-main-db.pub"
      defined_tags     = {}
    }
  }
}

resource "oci_core_instance" "vm" {
  for_each = local.instances

  compartment_id      = local.compartment_id
  availability_domain = local.ad_name
  display_name        = "${var.name_prefix}-${each.key}"
  shape               = var.instance_shape
  defined_tags        = each.value.defined_tags

  dynamic "shape_config" {
    for_each = local.flex ? [1] : []
    content {
      ocpus         = var.instance_ocpus
      memory_in_gbs = var.instance_memory_gbs
    }
  }

  source_details {
    source_type = "image"
    source_id   = coalesce(var.instance_image_id, data.oci_core_images.ubuntu.images[0].id)
    # OCI's minimum for a new boot volume.
    boot_volume_size_in_gbs = 50
    boot_volume_vpus_per_gb = 10
  }

  create_vnic_details {
    subnet_id        = one(data.oci_core_subnets.main.subnets).id
    nsg_ids          = [each.value.nsg_id]
    private_ip       = each.value.private_ip
    display_name     = "${var.name_prefix}-${each.key}"
    assign_public_ip = each.value.assign_public_ip
    # No VCN DNS name (OCI then refuses a hostname_label); the OS hostname
    # is Ansible's (base role).
    assign_private_dns_record = false
  }

  # Read by cloud-init at first boot: the key Ansible's first run logs in
  # with (-e bootstrap_user=ubuntu).
  metadata = {
    ssh_authorized_keys = trimspace(file(each.value.ssh_key_file))
  }

  availability_config {
    is_live_migration_preferred = false
    recovery_action             = "RESTORE_INSTANCE"
  }

  # IMDS v2 only, as in production.
  instance_options {
    are_legacy_imds_endpoints_disabled = true
  }

  lifecycle {
    ignore_changes = [
      defined_tags["Oracle-Tags.CreatedBy"],
      defined_tags["Oracle-Tags.CreatedOn"],
      # A newer Ubuntu build must not replace running VMs; the next
      # destroy + apply picks it up.
      source_details[0].source_id,
    ]
  }
}

# staging-db's temporary public IP (db_public_ip). Only for egress: apt and
# the PostgreSQL image pull. Ansible still reaches it through staging-app.
data "oci_core_vnic_attachments" "db" {
  compartment_id = local.compartment_id
  instance_id    = oci_core_instance.vm["db"].id
}

data "oci_core_private_ips" "db" {
  vnic_id = data.oci_core_vnic_attachments.db.vnic_attachments[0].vnic_id
}

resource "oci_core_public_ip" "db_temporary" {
  count = var.db_public_ip ? 1 : 0

  compartment_id = local.compartment_id
  display_name   = "${var.name_prefix}-db-temporary"
  lifetime       = "EPHEMERAL"
  private_ip_id  = data.oci_core_private_ips.db.private_ips[0].id
}
