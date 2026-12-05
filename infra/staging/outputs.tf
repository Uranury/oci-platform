output "compartment_id" {
  value = local.compartment_id
}

output "app_public_ip" {
  value = oci_core_instance.vm["app"].public_ip
}

output "db_private_ip" {
  value = oci_core_instance.vm["db"].private_ip
}

output "db_temporary_public_ip" {
  value = one(oci_core_public_ip.db_temporary[*].ip_address)
}

output "image" {
  description = "The boot image both VMs were created from"
  value       = oci_core_instance.vm["app"].source_details[0].source_id
}

# The ephemeral address changes with every recreate; Ansible reads it from
# here (inventory-staging/hosts.yml). Gitignored; removed by `tofu destroy`.
resource "local_file" "ansible_vars" {
  filename        = "${path.module}/../../ansible/inventory-staging/group_vars/all/tofu.yml"
  file_permission = "0644"
  content         = <<-EOT
    # Written by infra/staging (tofu apply). Do not edit.
    app_public_ip: ${oci_core_instance.vm["app"].public_ip}
  EOT
}
