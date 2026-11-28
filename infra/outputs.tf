output "availability_domains" {
  value = data.oci_identity_availability_domains.ads.availability_domains[*].name
}

# Read by Ansible's backup role.
output "backup_bucket" {
  value = {
    namespace = data.oci_objectstorage_namespace.ns.namespace
    name      = oci_objectstorage_bucket.backups.name
    prefix    = local.backup_prefix
  }
}

output "backup_role_tag" {
  description = "Defined tag the app instance must carry to get bucket access"
  value       = "${oci_identity_tag_namespace.app.name}.${oci_identity_tag.role.name} = app"
}
