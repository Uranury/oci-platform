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
  type        = string
  description = "Home region. IAM resources and the Always Free Object Storage quota live here"
  default     = "eu-frankfurt-1"
}

variable "instance_shape" {
  type        = string
  description = "Shape of the instances (the Ubuntu image lookup is filtered by it)"
  default     = "VM.Standard.A1.Flex"
}

variable "app_name" {
  type        = string
  description = "Prefix for resource names"
  default     = "overlift"
}

variable "backup_retention_days" {
  type        = number
  description = "Off-site database dumps are deleted this many days after upload (the privacy notice promises about two weeks)"
  default     = 14
}

variable "availability_domain" {
  type        = string
  description = "Availability domain of the VMs, by its suffix (the tenancy prefix is looked up). The A1 VMs are in AD-2; the free Micros exist only there too"
  default     = "AD-2"
}

variable "instance_ocpus" {
  type        = number
  description = "OCPUs per VM (A1.Flex)"
  default     = 1
}

variable "instance_memory_gbs" {
  type        = number
  description = "Memory per VM in GB (A1.Flex)"
  default     = 6
}

variable "instance_image_id" {
  type        = string
  description = "Boot image of the VMs: Canonical-Ubuntu-24.04-aarch64-2026.08.25-0, the build they were made from. Changing it replaces both VMs"
  default     = "ocid1.image.oc1.eu-frankfurt-1.aaaaaaaatnudwzlqzctpx5rrxohiionypan5fngceqdbybtw6ve7oyhmnnqq"
}

# Pinned, so the Ansible inventory (group_vars/all/vars.yml) never changes.
variable "app_private_ip" {
  type    = string
  default = "10.0.0.70"
}

variable "db_private_ip" {
  type    = string
  default = "10.0.0.113"
}
