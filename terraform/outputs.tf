output "account_id" {
  description = "AWS account the resources were deployed into"
  value       = data.aws_caller_identity.current.account_id
}

output "aws_region" {
  description = "Region the stack is deployed in"
  value       = var.aws_region
}

output "cluster_identifier" {
  description = "Cluster identifier"
  value       = module.redshift.cluster_identifier
}

output "endpoint" {
  description = "Cluster endpoint. Not reachable from the internet by design."
  value       = module.redshift.endpoint
}

output "database_name" {
  description = "Initial database"
  value       = module.redshift.database_name
}

output "admin_username" {
  description = "Master username"
  value       = module.redshift.admin_username
}

output "secret_arn" {
  description = "Secrets Manager secret the Data API authenticates with"
  value       = module.redshift.secret_arn
}

output "redshift_iam_role_arn" {
  description = "Role the cluster assumes for COPY and UNLOAD"
  value       = module.redshift.iam_role_arn
}

output "data_bucket" {
  description = "Staging bucket the cluster may read and write"
  value       = aws_s3_bucket.data.id
}

output "vpc_id" {
  description = "Lab VPC"
  value       = module.network.vpc_id
}

output "private_subnet_ids" {
  description = "Subnets hosting the cluster"
  value       = module.network.private_subnet_ids
}

output "security_group_id" {
  description = "Cluster security group"
  value       = module.network.security_group_id
}
