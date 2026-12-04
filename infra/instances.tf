# The two VMs and mainapp's reserved public IP.
#
#   mainapp  (main_arm_server)  nginx + the API      10.0.0.70, 92.5.116.46
#   main-db  (main_db)          PostgreSQL           10.0.0.113, no public IP
#
# Both: VM.Standard.A1.Flex (Ampere, aarch64), 1 OCPU, 6 GB RAM, a 47 GB (50 if recreated)
# boot volume at 10 VPUs/GB (Balanced), Ubuntu 24.04, AD-2. That is the whole
# Always Free A1 allowance of this tenancy (2 OCPU, 12 GB).
#
# Made in the OCI console and imported. OpenTofu creates them; everything
# inside them is Ansible's (ansible/site.yml).

locals {
  ad_name = one([
    for ad in data.oci_identity_availability_domains.ads.availability_domains :
    ad.name if endswith(ad.name, var.availability_domain)
  ])

  # The Oracle Cloud Agent plugins, as the console set them. Monitoring and
  # Cloud Guard are on; the agent itself needs the metadata service, which is
  # why Ansible's imds_guard allows its users.
  agent_plugins = [
    { name = "Vulnerability Scanning", desired_state = "DISABLED" },
    { name = "OS Management Hub Agent", desired_state = "DISABLED" },
    { name = "Management Agent", desired_state = "DISABLED" },
    { name = "Custom Logs Monitoring", desired_state = "ENABLED" },
    { name = "Compute RDMA GPU Monitoring", desired_state = "DISABLED" },
    { name = "Compute Instance Monitoring", desired_state = "ENABLED" },
    { name = "Compute HPC RDMA Auto-Configuration", desired_state = "DISABLED" },
    { name = "Compute HPC RDMA Authentication", desired_state = "DISABLED" },
    { name = "Cloud Guard Workload Protection", desired_state = "ENABLED" },
    { name = "Block Volume Management", desired_state = "DISABLED" },
    { name = "Bastion", desired_state = "DISABLED" },
  ]

  instances = {
    app = {
      display_name = "main_arm_server"
      vnic_name    = "first-vnic"
      fault_domain = "FAULT-DOMAIN-1"
      private_ip   = var.app_private_ip
      nsg_id       = oci_core_network_security_group.app.id
      ssh_key_file = "${path.module}/../ansible/files/keys/admin-mainapp.pub"
      # The tag the backup bucket's dynamic group matches (iam.tf).
      defined_tags = { "${oci_identity_tag_namespace.app.name}.${oci_identity_tag.role.name}" = "app" }
    }
    db = {
      display_name = "main_db"
      vnic_name    = "main_db"
      fault_domain = "FAULT-DOMAIN-2"
      private_ip   = var.db_private_ip
      nsg_id       = oci_core_network_security_group.db.id
      ssh_key_file = "${path.module}/../ansible/files/keys/admin-main-db.pub"
      defined_tags = {}
    }
  }
}

resource "oci_core_instance" "vm" {
  for_each = local.instances

  compartment_id      = local.compartment_id
  availability_domain = local.ad_name
  fault_domain        = each.value.fault_domain
  display_name        = each.value.display_name
  shape               = var.instance_shape
  defined_tags        = each.value.defined_tags

  shape_config {
    ocpus         = var.instance_ocpus
    memory_in_gbs = var.instance_memory_gbs
  }

  source_details {
    source_type = "image"
    source_id   = var.instance_image_id
    # OCI's minimum for a new boot volume. The running VMs have 47 GB (the
    # console allowed it then); see ignore_changes.
    boot_volume_size_in_gbs = 50
    boot_volume_vpus_per_gb = 10
  }

  create_vnic_details {
    subnet_id    = oci_core_subnet.main.id
    nsg_ids      = [each.value.nsg_id]
    private_ip   = each.value.private_ip
    display_name = each.value.vnic_name
    # No ephemeral public IP: mainapp gets the reserved one below, main-db
    # none (a temporary one is added by hand for apt_online).
    assign_public_ip = false
    # No VCN DNS name, so no hostname_label: OCI refuses a label without a
    # DNS record when creating a VM. The OS hostname is Ansible's (base role).
    assign_private_dns_record = false
  }

  # Only cloud-init reads this, at first boot: the admin key Ansible logs in
  # with on a fresh VM (-e bootstrap_user=ubuntu).
  metadata = {
    ssh_authorized_keys = trimspace(file(each.value.ssh_key_file))
  }

  agent_config {
    are_all_plugins_disabled = false
    is_management_disabled   = false
    is_monitoring_disabled   = false

    dynamic "plugins_config" {
      for_each = local.agent_plugins
      content {
        name          = plugins_config.value.name
        desired_state = plugins_config.value.desired_state
      }
    }
  }

  availability_config {
    is_live_migration_preferred = false
    recovery_action             = "RESTORE_INSTANCE"
  }

  # IMDS v2 only (requests need the "Authorization: Bearer Oracle" header).
  instance_options {
    are_legacy_imds_endpoints_disabled = true
  }

  lifecycle {
    ignore_changes = [
      # Set by OCI itself on every resource.
      defined_tags["Oracle-Tags.CreatedBy"],
      defined_tags["Oracle-Tags.CreatedOn"],
      # The console-made VMs were given other keys at creation (mainapp's
      # console-generated RSA key is gone); changing metadata now would do
      # nothing on a running VM. Keys inside the VMs are Ansible's.
      metadata,
      # mainapp's VNIC reports a public IP (the reserved one), which the
      # provider reads as assign_public_ip = true.
      create_vnic_details[0].assign_public_ip,
      # The imported VNICs still carry the console's labels (first-vnic,
      # main-db); a recreated VM gets none.
      create_vnic_details[0].hostname_label,
      # Keep the running VMs' 47 GB boot volumes as they are: resizing would
      # take the last 6 GB of the free 200 GB, which staging's 2 x 50 GB need.
      source_details[0].boot_volume_size_in_gbs,
    ]
  }
}

# mainapp's public address, kept across rebuilds so DNS (overlift.xyz) and the
# HTTPS certificate stay valid: destroying the VM only unassigns it.
resource "oci_core_public_ip" "app" {
  compartment_id = local.compartment_id
  display_name   = "app-public-ip"
  lifetime       = "RESERVED"
  private_ip_id  = data.oci_core_private_ips.app.private_ips[0].id

  lifecycle {
    prevent_destroy = true
  }
}

data "oci_core_vnic_attachments" "app" {
  compartment_id = local.compartment_id
  instance_id    = oci_core_instance.vm["app"].id
}

data "oci_core_private_ips" "app" {
  vnic_id = data.oci_core_vnic_attachments.app.vnic_attachments[0].vnic_id
}
