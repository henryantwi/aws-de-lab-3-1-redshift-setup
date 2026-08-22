locals {
  common_tags = {
    Project     = var.project
    Lab         = var.lab
    ManagedBy   = "terraform"
    Environment = var.environment
    Owner       = var.owner
    Purpose     = var.purpose
    CostCenter  = var.cost_center
  }
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-vpc" })
}

# Two private subnets in different AZs. Redshift requires a subnet group
# spanning at least two AZs, and a single-AZ warehouse is a single point of
# failure regardless of node count.
resource "aws_subnet" "private" {
  count = 2

  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone = data.aws_availability_zones.available.names[count.index]

  tags = merge(local.common_tags, {
    Name = "${var.name_prefix}-private-${data.aws_availability_zones.available.names[count.index]}"
    Tier = "private"
  })
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  # No routes to an internet gateway or NAT. The cluster has no path to the
  # internet in either direction - that is what "private" has to mean, and it is
  # also why this lab reaches the cluster through the Redshift Data API rather
  # than a JDBC connection from a laptop.
  tags = merge(local.common_tags, { Name = "${var.name_prefix}-private-rt" })
}

resource "aws_route_table_association" "private" {
  count = length(aws_subnet.private)

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# ── S3 gateway endpoint ───────────────────────────────────────────────────────
# COPY and UNLOAD talk to S3. With no NAT gateway there is no other route, and a
# gateway endpoint costs nothing - unlike the NAT gateway it replaces (~$32/mo).
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-s3-endpoint" })
}

# ── Cluster security group ────────────────────────────────────────────────────
resource "aws_security_group" "redshift" {
  name        = "${var.name_prefix}-redshift-sg"
  description = "Redshift cluster access"
  vpc_id      = aws_vpc.main.id

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-redshift-sg" })
}

# The brief adds an inbound rule for "your IP" on 5439 while also setting
# publicly_accessible = false. Those two settings contradict each other: a
# cluster with no public endpoint cannot be reached from a home IP no matter
# what the security group says, so that rule would be permanently dead config.
#
# Ingress is therefore limited to the VPC itself, for anything you later run
# inside it. Set allow_cidr to open it further only if you also make the cluster
# publicly accessible, which this lab deliberately does not.
resource "aws_vpc_security_group_ingress_rule" "in_vpc" {
  security_group_id = aws_security_group.redshift.id
  description       = "Redshift protocol from inside the VPC only"
  cidr_ipv4         = var.vpc_cidr
  from_port         = var.redshift_port
  to_port           = var.redshift_port
  ip_protocol       = "tcp"

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-redshift-in-vpc" })
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.redshift.id
  description       = "Allow outbound - reaches S3 via the gateway endpoint"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-redshift-egress" })
}
