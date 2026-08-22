variable "name_prefix" {
  description = "Prefix for network resource names"
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
}

variable "aws_region" {
  description = "Region, used for the S3 endpoint service name"
  type        = string
}

variable "redshift_port" {
  description = "Port the cluster listens on"
  type        = number
}

variable "project" {
  description = "Project name for tagging"
  type        = string
}

variable "lab" {
  description = "Lab identifier for tagging"
  type        = string
}

variable "environment" {
  description = "Environment for governance tagging"
  type        = string
}

variable "owner" {
  description = "Owner for governance tagging"
  type        = string
}

variable "purpose" {
  description = "Purpose for governance tagging"
  type        = string
}

variable "cost_center" {
  description = "Cost centre for governance tagging"
  type        = string
}
