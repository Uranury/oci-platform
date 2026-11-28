# Who may touch the backup bucket.
#
# The app VM makes the off-site copy: it runs pg_dump over its own database
# connection and streams the result into the bucket. main-db can't do it
# itself: it has no public IP, and this tenancy's limits allow neither a
# service gateway nor a NAT gateway. The app VM already reads the whole
# database through that connection, so this exposes nothing new.
#
# The app VM is recognised by a defined tag, not by its OCID: the OCID changes
# every time the VM is recreated, the tag is set again by the instance's own
# config. Freeform tags can't be used in dynamic-group rules, hence the
# namespace. Tag namespaces are slow and awkward to delete in OCI, so they
# stay like the bucket.

resource "oci_identity_tag_namespace" "app" {
  compartment_id = var.tenancy_ocid
  name           = var.app_name
  description    = "Tags read by ${var.app_name} IAM rules"

  lifecycle {
    prevent_destroy = true
  }
}

resource "oci_identity_tag" "role" {
  tag_namespace_id = oci_identity_tag_namespace.app.id
  name             = "role"
  description      = "What the instance is for: app or db"

  validator {
    validator_type = "ENUM"
    values         = ["app", "db"]
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "oci_identity_dynamic_group" "app" {
  compartment_id = var.tenancy_ocid
  name           = "${var.app_name}-app"
  description    = "The ${var.app_name} application VM"
  matching_rule  = "ALL {instance.compartment.id = '${local.compartment_id}', tag.${oci_identity_tag_namespace.app.name}.${oci_identity_tag.role.name}.value = 'app'}"
}

# The app VM may add dumps and read them back (restore), nothing else: no
# delete and no overwrite, so a compromised app VM can't wipe the backups.
# Ageing out is the lifecycle rule's job.
resource "oci_identity_policy" "backups" {
  compartment_id = local.compartment_id
  name           = "${var.app_name}-backups"
  description    = "The app VM writes and reads database dumps in ${oci_objectstorage_bucket.backups.name}"
  statements = [
    "Allow dynamic-group ${oci_identity_dynamic_group.app.name} to read buckets in compartment id ${local.compartment_id} where target.bucket.name = '${oci_objectstorage_bucket.backups.name}'",
    "Allow dynamic-group ${oci_identity_dynamic_group.app.name} to manage objects in compartment id ${local.compartment_id} where all {target.bucket.name = '${oci_objectstorage_bucket.backups.name}', any {request.permission = 'OBJECT_CREATE', request.permission = 'OBJECT_INSPECT', request.permission = 'OBJECT_READ'}}",
  ]
}

# Lifecycle rules act as the Object Storage service of the region.
resource "oci_identity_policy" "objectstorage_lifecycle" {
  compartment_id = local.compartment_id
  name           = "${var.app_name}-objectstorage-lifecycle"
  description    = "Object Storage may delete expired objects for lifecycle rules"
  statements = [
    "Allow service objectstorage-${var.region} to manage object-family in compartment id ${local.compartment_id}",
  ]
}
