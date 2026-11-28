terraform {
  required_version = ">= 1.6.0"

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 7.0"
    }
  }
}

# Session-token auth: run `oci session authenticate --profile-name DEFAULT
# --region eu-frankfurt-1` first (a session lasts an hour; `oci session
# refresh` extends it).
provider "oci" {
  region              = var.region
  auth                = "SecurityToken"
  config_file_profile = "DEFAULT"
}

locals {
  # Everything lives in the root compartment unless told otherwise.
  compartment_id = coalesce(var.compartment_ocid, var.tenancy_ocid)
}

data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

data "oci_core_images" "ubuntu" {
  compartment_id           = var.tenancy_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = var.instance_shape
}
