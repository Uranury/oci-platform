variable "tenancy_ocid" {
  type        = string
  description = "OCID of the tenancy (also the root compartment)"
}

variable "compartment_ocid" {
  type        = string
  description = "Compartment for the resources; null means the root compartment"
  default     = null
}

variable "region" {
  type    = string
  default = "eu-frankfurt-1"
}

variable "app_name" {
  type        = string
  description = "Production's app_name (../variables.tf): the tag namespace is named after it"
  default     = "overlift"
}

variable "name_prefix" {
  type        = string
  description = "Prefix of the display names of everything this configuration creates"
  default     = "overlift-staging"
}

variable "subnet_name" {
  type        = string
  description = "Display name of production's subnet (../network.tf), which staging shares"
  default     = "subnet-20260918-1625"
}

variable "admin_cidr" {
  type        = string
  description = "Who may reach staging-app over HTTP, e.g. your own address as a.b.c.d/32. Staging serves a copy of production's data without TLS, so never 0.0.0.0/0"

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr must be a CIDR block, and not 0.0.0.0/0."
  }
}

variable "instance_shape" {
  type        = string
  description = "Shape of both VMs. Always Free: VM.Standard.E2.1.Micro (x86_64, AD-2 only)"
  default     = "VM.Standard.E2.1.Micro"
}

variable "instance_ocpus" {
  type        = number
  description = "OCPUs per VM, Flex shapes only"
  default     = 1
}

variable "instance_memory_gbs" {
  type        = number
  description = "Memory per VM in GB, Flex shapes only"
  default     = 6
}

variable "instance_image_id" {
  type        = string
  description = "Boot image; null means the newest Ubuntu 24.04 build for the shape"
  default     = null
}

variable "availability_domain" {
  type        = string
  description = "Availability domain, by its suffix. The free Micros exist only in AD-2"
  default     = "AD-2"
}

# Pinned like production's, and different from them (.70 / .113), so the
# Ansible inventory (inventory-staging) never changes.
variable "app_private_ip" {
  type    = string
  default = "10.0.0.80"
}

variable "db_private_ip" {
  type    = string
  default = "10.0.0.123"
}

variable "db_public_ip" {
  type        = bool
  description = "Attach a temporary public IP to staging-db, for apt and the image pull (Ansible's -e apt_online=true). Apply again with false afterwards"
  default     = false
}
