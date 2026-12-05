# Off-site database dumps. The app VM uploads them as itself (instance
# principal, see iam.tf for why it's the app VM); a lifecycle rule ages them out.
#
# The bucket and its data must outlive `tofu destroy` of the VMs, hence
# prevent_destroy: to really delete it, remove that line on purpose first.

data "oci_objectstorage_namespace" "ns" {
  compartment_id = var.tenancy_ocid
}

resource "oci_objectstorage_bucket" "backups" {
  compartment_id = local.compartment_id
  namespace      = data.oci_objectstorage_namespace.ns.namespace
  name           = "${var.app_name}-backups"
  access_type    = "NoPublicAccess"
  storage_tier   = "Standard"
  versioning     = "Disabled"

  lifecycle {
    prevent_destroy = true
  }
}

resource "oci_objectstorage_object_lifecycle_policy" "backups" {
  namespace = data.oci_objectstorage_namespace.ns.namespace
  bucket    = oci_objectstorage_bucket.backups.name

  rules {
    name        = "expire-db-dumps"
    action      = "DELETE"
    target      = "objects"
    is_enabled  = true
    time_amount = var.backup_retention_days
    time_unit   = "DAYS"

    object_name_filter {
      # Staging's dumps are copies of production's data: same retention.
      inclusion_prefixes = [local.backup_prefix, local.staging_backup_prefix]
    }
  }

  # An upload cut off halfway leaves parts that count against the quota.
  rules {
    name        = "abort-stale-uploads"
    action      = "ABORT"
    target      = "multipart-uploads"
    is_enabled  = true
    time_amount = 2
    time_unit   = "DAYS"
  }

  # Object Storage runs lifecycle rules as itself and needs this policy first,
  # otherwise the rule is refused.
  depends_on = [oci_identity_policy.objectstorage_lifecycle]
}

locals {
  backup_prefix = "db/"
  # The staging pair uploaded here before it lost bucket access; kept so
  # those dumps (copies of production's data) expire too. Remove after
  # 2026-12-20, when the last of them is gone.
  staging_backup_prefix = "staging/"
}
