# Staging's own NSGs, in production's VCN. Production's NSGs don't know them,
# so staging-app can't reach production's database, and staging-db accepts
# PostgreSQL from staging-app only. SSH comes from the subnet's security list,
# as in production.

resource "oci_core_network_security_group" "app" {
  compartment_id = local.compartment_id
  vcn_id         = one(data.oci_core_subnets.main.subnets).vcn_id
  display_name   = "${var.name_prefix}-app"
}

resource "oci_core_network_security_group_security_rule" "app_egress" {
  network_security_group_id = oci_core_network_security_group.app.id
  direction                 = "EGRESS"
  protocol                  = "all"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
  stateless                 = false
}

# Plain HTTP (no domain, no certificate) to the operator only.
resource "oci_core_network_security_group_security_rule" "app_http" {
  network_security_group_id = oci_core_network_security_group.app.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = var.admin_cidr
  source_type               = "CIDR_BLOCK"
  stateless                 = false
  tcp_options {
    destination_port_range {
      min = 80
      max = 80
    }
  }
}

resource "oci_core_network_security_group" "db" {
  compartment_id = local.compartment_id
  vcn_id         = one(data.oci_core_subnets.main.subnets).vcn_id
  display_name   = "${var.name_prefix}-db"
}

resource "oci_core_network_security_group_security_rule" "db_postgres" {
  network_security_group_id = oci_core_network_security_group.db.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = oci_core_network_security_group.app.id
  source_type               = "NETWORK_SECURITY_GROUP"
  stateless                 = false
  tcp_options {
    destination_port_range {
      min = 5432
      max = 5432
    }
  }
}
