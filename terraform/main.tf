terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.44"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  profile = "default"
  region  = var.aws_region
}

data "aws_caller_identity" "current" {}

locals {
  account_id  = data.aws_caller_identity.current.account_id
  bucket_name = "redshift-lake-${var.environment}-${local.account_id}"

  tag_vars = {
    project     = var.project
    lab         = var.lab
    environment = var.environment
    owner       = var.owner
    purpose     = var.purpose
    cost_center = var.cost_center
  }
}

module "network" {
  source = "./modules/network"

  name_prefix   = var.name_prefix
  vpc_cidr      = var.vpc_cidr
  aws_region    = var.aws_region
  redshift_port = var.redshift_port

  project     = local.tag_vars.project
  lab         = local.tag_vars.lab
  environment = local.tag_vars.environment
  owner       = local.tag_vars.owner
  purpose     = local.tag_vars.purpose
  cost_center = local.tag_vars.cost_center
}

# Staging bucket for the COPY/UNLOAD work in the labs that follow. Created here
# so the cluster's IAM role can be scoped to a real ARN rather than "*".
resource "aws_s3_bucket" "data" {
  bucket        = local.bucket_name
  force_destroy = true

  tags = merge({
    Project     = var.project
    Lab         = var.lab
    ManagedBy   = "terraform"
    Environment = var.environment
    Owner       = var.owner
    Purpose     = var.purpose
    CostCenter  = var.cost_center
  }, { Name = local.bucket_name })
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket = aws_s3_bucket.data.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  bucket = aws_s3_bucket.data.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

module "redshift" {
  source = "./modules/redshift_cluster"

  name_prefix        = var.name_prefix
  cluster_identifier = var.cluster_identifier
  database_name      = var.database_name
  admin_username     = var.admin_username

  node_type       = var.node_type
  number_of_nodes = var.number_of_nodes

  subnet_ids        = module.network.private_subnet_ids
  security_group_id = module.network.security_group_id
  redshift_port     = var.redshift_port

  parameter_group_family  = var.parameter_group_family
  data_bucket_arn         = aws_s3_bucket.data.arn
  snapshot_retention_days = var.snapshot_retention_days
  maintenance_window      = var.maintenance_window
  log_retention_days      = var.log_retention_days

  project     = local.tag_vars.project
  lab         = local.tag_vars.lab
  environment = local.tag_vars.environment
  owner       = local.tag_vars.owner
  purpose     = local.tag_vars.purpose
  cost_center = local.tag_vars.cost_center
}
