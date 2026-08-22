variable "name_prefix" {
  description = "Prefix for cluster-related resource names"
  type        = string
}

variable "cluster_identifier" {
  description = "Redshift cluster identifier"
  type        = string
}

variable "database_name" {
  description = "Initial database created with the cluster"
  type        = string
}

variable "admin_username" {
  description = "Master username"
  type        = string
}

variable "node_type" {
  description = "Node type. dc2.large is retired; ra3.large is the smallest current option."
  type        = string
}

variable "number_of_nodes" {
  description = "Node count. More than one gives multi-node placement."
  type        = number
}

variable "subnet_ids" {
  description = "Private subnets for the cluster subnet group"
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group to attach"
  type        = string
}

variable "redshift_port" {
  description = "Port the cluster listens on"
  type        = number
}

variable "parameter_group_family" {
  description = "Parameter group family, e.g. redshift-1.0"
  type        = string
}

variable "kms_key_arn" {
  description = "Customer managed KMS key, or null for the AWS-managed aws/redshift key"
  type        = string
  default     = null
}

variable "data_bucket_arn" {
  description = "Bucket the cluster may COPY from and UNLOAD to"
  type        = string
}

variable "snapshot_retention_days" {
  description = "Automated snapshot retention"
  type        = number
}

variable "maintenance_window" {
  description = "Preferred maintenance window"
  type        = string
}

variable "log_retention_days" {
  description = "CloudWatch retention for audit logs"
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
