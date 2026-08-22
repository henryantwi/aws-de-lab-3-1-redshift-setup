output "cluster_identifier" {
  description = "Cluster identifier"
  value       = aws_redshift_cluster.main.cluster_identifier
}

output "endpoint" {
  description = "Cluster endpoint (host:port)"
  value       = aws_redshift_cluster.main.endpoint
}

output "database_name" {
  description = "Initial database"
  value       = aws_redshift_cluster.main.database_name
}

output "admin_username" {
  description = "Master username"
  value       = aws_redshift_cluster.main.master_username
}

output "secret_arn" {
  description = "Secrets Manager secret holding the credentials - used by the Data API"
  value       = aws_secretsmanager_secret.admin.arn
}

output "iam_role_arn" {
  description = "Role the cluster assumes for COPY/UNLOAD"
  value       = aws_iam_role.redshift.arn
}

output "encrypted" {
  description = "Whether storage is encrypted"
  value       = aws_redshift_cluster.main.encrypted
}

output "publicly_accessible" {
  description = "Whether the cluster has a public endpoint"
  value       = aws_redshift_cluster.main.publicly_accessible
}
