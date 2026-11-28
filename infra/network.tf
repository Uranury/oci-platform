# The existing network, created in the console on 2026-09-18. Step 3 of the
# rebuild imports all of it; until then the VCN and internet gateway are only
# read, and the default route table is adopted so it can gain the service
# gateway route.
data "oci_core_vcns" "main" {
  compartment_id = local.compartment_id
  display_name   = var.vcn_name
}

locals {
  vcn = data.oci_core_vcns.main.virtual_networks[0]
}

data "oci_core_internet_gateways" "main" {
  compartment_id = local.compartment_id
  vcn_id         = local.vcn.id
}

# Object Storage only, not "All FRA services": that's all the backups need.
data "oci_core_services" "objectstorage" {
  filter {
    name   = "name"
    values = ["OCI .* Object Storage"]
    regex  = true
  }
}

# main-db has no public IP, so the internet gateway can't carry its traffic.
# A service gateway reaches Oracle services over Oracle's network without
# giving the VM a way onto the internet.
resource "oci_core_service_gateway" "main" {
  compartment_id = local.compartment_id
  vcn_id         = local.vcn.id
  display_name   = "${var.app_name}-sgw"

  services {
    service_id = data.oci_core_services.objectstorage.services[0].id
  }
}

# This replaces the table's whole rule list: the internet gateway rule must
# stay listed or mainapp drops off the internet.
resource "oci_core_default_route_table" "main" {
  manage_default_resource_id = local.vcn.default_route_table_id

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = data.oci_core_internet_gateways.main.gateways[0].id
  }

  route_rules {
    description       = "Object Storage (off-site backups) for VMs without a public IP"
    destination       = data.oci_core_services.objectstorage.services[0].cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.main.id
  }
}
