# The staging pair: two Always Free VM.Standard.E2.1.Micro VMs (x86_64, 1/8
# OCPU, 1 GB) that run the same Ansible roles as production (Podman: the API,
# PostgreSQL; not the off-site backup). This is the pair SIS5's "delete all your
# VMs and recreate them from scratch" runs on:
#
#   tofu destroy && tofu apply
#
# A separate configuration with its own state, so neither command can touch
# production (../). It only reads what it shares with production: the subnet
# (and through it the VCN) and the tag namespace. Everything it creates goes
# away with `tofu destroy`: the two VMs, their NSGs, the public IPs.
#
#   staging-app  10.0.0.80   ephemeral public IP; HTTP from admin_cidr only
#   staging-db   10.0.0.123  no public IP; a temporary one with db_public_ip=true

terraform {
  required_version = ">= 1.6.0"

  # Local state, but outside the checkout, so a run from the GitHub button
  # (a self-hosted runner, which works in its own checkout) and a run from
  # this working copy see the same state. rebuild.sh sets the path:
  #   tofu init -backend-config=path=$HOME/.config/overlift-staging/terraform.tfstate
  backend "local" {}

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 7.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# Same session-token auth as production (../main.tf).
provider "oci" {
  region              = var.region
  auth                = "SecurityToken"
  config_file_profile = "DEFAULT"
}

locals {
  compartment_id = coalesce(var.compartment_ocid, var.tenancy_ocid)
  # Fixed shapes (E2.1.Micro) take no shape_config; only Flex shapes do.
  flex = endswith(var.instance_shape, ".Flex")
}

data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

# Production's subnet; the VCN comes with it.
data "oci_core_subnets" "main" {
  compartment_id = local.compartment_id
  display_name   = var.subnet_name
}

# The newest plain (not Minimal) Ubuntu 24.04 build for the shape, unless
# instance_image_id pins one. Each `tofu apply` from scratch takes the newest;
# a newer build doesn't replace running VMs (ignore_changes in instances.tf).
data "oci_core_images" "ubuntu" {
  compartment_id           = var.tenancy_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = var.instance_shape
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"

  filter {
    name   = "display_name"
    values = ["^Canonical-Ubuntu-24\\.04-(aarch64-)?\\d{4}\\.\\d{2}\\.\\d{2}-\\d+$"]
    regex  = true
  }
}
