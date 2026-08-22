output "vpc_id" {
  description = "VPC the cluster lives in"
  value       = aws_vpc.main.id
}

output "vpc_cidr" {
  description = "VPC CIDR"
  value       = aws_vpc.main.cidr_block
}

output "private_subnet_ids" {
  description = "Private subnets for the Redshift subnet group"
  value       = aws_subnet.private[*].id
}

output "security_group_id" {
  description = "Security group attached to the cluster"
  value       = aws_security_group.redshift.id
}

output "s3_endpoint_id" {
  description = "Gateway endpoint giving the private subnets a route to S3"
  value       = aws_vpc_endpoint.s3.id
}
