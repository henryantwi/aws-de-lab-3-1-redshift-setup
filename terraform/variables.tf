variable "aws_region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "eu-west-1"
}

variable "name_prefix" {
  description = "Prefix applied to network and cluster resource names"
  type        = string
  default     = "redshift-lab"
}

variable "cluster_identifier" {
  description = "Redshift cluster identifier"
  type        = string
  default     = "redshift-tier3-lab"
}

variable "database_name" {
  description = "Initial database created with the cluster"
  type        = string
  default     = "analytics"
}

variable "admin_username" {
  description = "Master username. The password is generated and stored in Secrets Manager."
  type        = string
  default     = "awsadmin"
}

variable "node_type" {
  description = "Node type. The brief says dc2.large, which AWS has retired for new clusters; ra3.large is the smallest current option."
  type        = string
  default     = "ra3.large"
}

variable "number_of_nodes" {
  description = "Node count. 2 gives multi-node placement across two AZs."
  type        = number
  default     = 2

  validation {
    condition     = var.number_of_nodes >= 1 && var.number_of_nodes <= 4
    error_message = "Keep the lab between 1 and 4 nodes - each node bills hourly."
  }
}

variable "vpc_cidr" {
  description = "CIDR block for the lab VPC"
  type        = string
  default     = "10.40.0.0/16"
}

variable "redshift_port" {
  description = "Port the cluster listens on"
  type        = number
  default     = 5439
}

variable "parameter_group_family" {
  description = "Parameter group family"
  type        = string
  default     = "redshift-1.0"
}

variable "snapshot_retention_days" {
  description = "Automated snapshot retention"
  type        = number
  default     = 1
}

variable "maintenance_window" {
  description = "Preferred maintenance window"
  type        = string
  default     = "sun:03:00-sun:04:00"
}

variable "log_retention_days" {
  description = "CloudWatch retention for audit logs"
  type        = number
  default     = 7
}

variable "project" {
  description = "Project name applied to all resource tags"
  type        = string
  default     = "data-platform"
}

variable "lab" {
  description = "Lab identifier applied to all resource tags"
  type        = string
  default     = "lab-3-1-redshift-setup"
}

variable "environment" {
  description = "Deployment environment (dev, staging, prod)"
  type        = string
  default     = "dev"
}

variable "owner" {
  description = "Team or individual responsible for these resources"
  type        = string
  default     = "data-engineering-team"
}

variable "purpose" {
  description = "Business purpose of the resources"
  type        = string
  default     = "data-warehouse-foundation"
}

variable "cost_center" {
  description = "Cost centre for billing allocation"
  type        = string
  default     = "de-platform"
}
