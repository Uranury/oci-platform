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
  description = "Off-site database dumps are deleted this many days after upload"
  default     = 30
}

variable "vcn_name" {
  type        = string
  description = "Display name of the existing VCN (read until the network is imported)"
  default     = "vcn-20260918-1625"
}
