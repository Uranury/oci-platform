# The network both VMs live in: one VCN with one regional public subnet.
#
# Made in the OCI console on 2026-09-18 and imported as is, so the names are
# still the console's defaults. main-db sits in the same public subnet but has
# no public IP; what can reach whom is decided by the NSGs below, plus each
# VM's own nftables rules (Ansible's firewall role).
#
# The network outlives the VMs: the rebuild destroys and recreates only the
# instances.

resource "oci_core_vcn" "main" {
  compartment_id = local.compartment_id
  display_name   = "vcn-20260918-1625"
  cidr_blocks    = ["10.0.0.0/16"]
  dns_label      = "vcn09181629"
}

resource "oci_core_internet_gateway" "main" {
  compartment_id = local.compartment_id
  vcn_id         = oci_core_vcn.main.id
  display_name   = "Internet Gateway vcn-20260918-1625"
  enabled        = true
}

# The VCN's default route table, security list and DHCP options come with it;
# OCI deletes them with the VCN, so these only manage their contents.

resource "oci_core_default_route_table" "main" {
  manage_default_resource_id = oci_core_vcn.main.default_route_table_id
  compartment_id             = local.compartment_id
  display_name               = "Default Route Table for vcn-20260918-1625"

  # Internet only: this tenancy's limits allow no service or NAT gateway.
  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.main.id
  }
}

# Applies to every VNIC in the subnet: SSH from anywhere (main-db is reached
# through mainapp, as it has no public IP) and the ICMP that path-MTU
# discovery needs.
resource "oci_core_default_security_list" "main" {
  manage_default_resource_id = oci_core_vcn.main.default_security_list_id
  compartment_id             = local.compartment_id
  display_name               = "Default Security List for vcn-20260918-1625"

  egress_security_rules {
    destination      = "0.0.0.0/0"
    destination_type = "CIDR_BLOCK"
    protocol         = "all"
    stateless        = false
  }

  ingress_security_rules {
    protocol    = "1" # ICMP: destination unreachable, from inside the VCN
    source      = "10.0.0.0/16"
    source_type = "CIDR_BLOCK"
    stateless   = false
    icmp_options {
      type = 3
      code = -1
    }
  }

  ingress_security_rules {
    protocol    = "1" # ICMP: fragmentation needed (path-MTU discovery)
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    stateless   = false
    icmp_options {
      type = 3
      code = 4
    }
  }

  ingress_security_rules {
    protocol    = "6" # TCP
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    stateless   = false
    tcp_options {
      min = 22
      max = 22
    }
  }
}

resource "oci_core_default_dhcp_options" "main" {
  manage_default_resource_id = oci_core_vcn.main.default_dhcp_options_id
  compartment_id             = local.compartment_id
  display_name               = "Default DHCP Options for vcn-20260918-1625"
  domain_name_type           = "CUSTOM_DOMAIN"

  options {
    type                = "SearchDomain"
    search_domain_names = ["vcn09181629.oraclevcn.com"]
  }

  # The VCN resolver (169.254.169.254), which also answers internet names.
  options {
    type        = "DomainNameServer"
    server_type = "VcnLocalPlusInternet"
  }
}

resource "oci_core_subnet" "main" {
  compartment_id             = local.compartment_id
  vcn_id                     = oci_core_vcn.main.id
  display_name               = "subnet-20260918-1625"
  cidr_block                 = "10.0.0.0/24"
  dns_label                  = "subnet09181629"
  prohibit_public_ip_on_vnic = false
  route_table_id             = oci_core_default_route_table.main.id
  security_list_ids          = [oci_core_default_security_list.main.id]
  dhcp_options_id            = oci_core_default_dhcp_options.main.id
}

# NSGs, attached per VNIC.

# mainapp: the web (nginx) and all outbound traffic.
resource "oci_core_network_security_group" "app" {
  compartment_id = local.compartment_id
  vcn_id         = oci_core_vcn.main.id
  display_name   = "devops-tokyNSG"
}

resource "oci_core_network_security_group_security_rule" "app_egress" {
  network_security_group_id = oci_core_network_security_group.app.id
  direction                 = "EGRESS"
  protocol                  = "all"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
  stateless                 = false
}

resource "oci_core_network_security_group_security_rule" "app_http" {
  network_security_group_id = oci_core_network_security_group.app.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = "0.0.0.0/0"
  source_type               = "CIDR_BLOCK"
  stateless                 = false
  tcp_options {
    destination_port_range {
      min = 80
      max = 80
    }
  }
}

resource "oci_core_network_security_group_security_rule" "app_https" {
  network_security_group_id = oci_core_network_security_group.app.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = "0.0.0.0/0"
  source_type               = "CIDR_BLOCK"
  stateless                 = false
  tcp_options {
    destination_port_range {
      min = 443
      max = 443
    }
  }
}

# main-db: PostgreSQL from mainapp's NSG only. It needs no egress rule of its
# own: the security list's egress-all covers it, and with no public IP (and no
# NAT gateway) that reaches only the VCN, except in the temporary-public-IP
# window for apt (Ansible's apt_online).
resource "oci_core_network_security_group" "db" {
  compartment_id = local.compartment_id
  vcn_id         = oci_core_vcn.main.id
  display_name   = "db-nsg"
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
