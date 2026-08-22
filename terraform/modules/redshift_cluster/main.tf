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

# ── Admin credentials ─────────────────────────────────────────────────────────
# Generated, never typed, and stored in Secrets Manager. The brief has you
# invent a password and "write it somewhere safe", which in practice means a
# sticky note or a chat message.
#
# Honest caveat: the generated value still lands in terraform state, so the
# state file is now a secret and belongs in an encrypted remote backend. The
# fully clean alternative is manage_master_password = true, which hands
# generation and rotation to Redshift entirely - worth using once you no longer
# need to read the password yourself.
resource "random_password" "admin" {
  length  = 32
  special = true
  # Redshift rejects these in a master password.
  override_special = "!#$%&*()-_=+[]{}<>:?"
}

resource "aws_secretsmanager_secret" "admin" {
  name                    = "${var.name_prefix}/redshift/admin"
  description             = "Redshift master credentials for ${var.cluster_identifier}"
  recovery_window_in_days = 0 # lab: allow immediate re-create after destroy

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-redshift-admin" })
}

resource "aws_secretsmanager_secret_version" "admin" {
  secret_id = aws_secretsmanager_secret.admin.id

  # Data API reads this shape directly, so the secret doubles as the connection
  # descriptor rather than being a password store plus a config file.
  secret_string = jsonencode({
    engine   = "redshift"
    host     = aws_redshift_cluster.main.endpoint
    port     = var.redshift_port
    dbname   = var.database_name
    username = var.admin_username
    password = random_password.admin.result
  })
}

# ── Cluster placement ─────────────────────────────────────────────────────────
resource "aws_redshift_subnet_group" "main" {
  name        = "${var.name_prefix}-subnet-group"
  description = "Private subnets for ${var.cluster_identifier}"
  subnet_ids  = var.subnet_ids

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-subnet-group" })
}

resource "aws_redshift_parameter_group" "main" {
  name        = "${var.name_prefix}-params"
  family      = var.parameter_group_family
  description = "Parameter group for ${var.cluster_identifier}"

  # Refuse unencrypted connections. Redshift accepts plaintext by default, so a
  # client that simply omits SSL gets an unencrypted session and nothing warns
  # anyone. Encryption at rest without encryption in transit is half a control.
  parameter {
    name  = "require_ssl"
    value = "true"
  }

  # Log any query slower than this, for the query-tuning lab that follows.
  parameter {
    name  = "enable_user_activity_logging"
    value = "true"
  }

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-params" })
}

# ── Role the cluster assumes for COPY/UNLOAD ──────────────────────────────────
data "aws_iam_policy_document" "assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["redshift.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "redshift" {
  name               = "${var.name_prefix}-redshift-role"
  assume_role_policy = data.aws_iam_policy_document.assume.json

  tags = merge(local.common_tags, { Name = "${var.name_prefix}-redshift-role" })
}

data "aws_iam_policy_document" "s3_access" {
  statement {
    sid       = "ReadDataBucket"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:GetBucketLocation"]
    resources = [var.data_bucket_arn, "${var.data_bucket_arn}/*"]
  }

  statement {
    sid       = "ListDataBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [var.data_bucket_arn]
  }

  # UNLOAD writes results back out.
  statement {
    sid       = "WriteUnloadPrefix"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload"]
    resources = ["${var.data_bucket_arn}/unload*"]
  }

  # Spectrum and COPY from catalogued tables read the Glue Data Catalog.
  statement {
    sid    = "ReadGlueCatalog"
    effect = "Allow"
    actions = [
      "glue:GetDatabase", "glue:GetDatabases",
      "glue:GetTable", "glue:GetTables",
      "glue:GetPartition", "glue:GetPartitions",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "s3_access" {
  name   = "${var.name_prefix}-s3-access"
  role   = aws_iam_role.redshift.id
  policy = data.aws_iam_policy_document.s3_access.json
}

# ── Audit logging ─────────────────────────────────────────────────────────────
resource "aws_cloudwatch_log_group" "redshift" {
  for_each = toset(["useractivitylog", "userlog", "connectionlog"])

  name              = "/aws/redshift/cluster/${var.cluster_identifier}/${each.key}"
  retention_in_days = var.log_retention_days

  tags = merge(local.common_tags, { Name = each.key })
}

# ── The cluster ───────────────────────────────────────────────────────────────
resource "aws_redshift_cluster" "main" {
  cluster_identifier = var.cluster_identifier
  database_name      = var.database_name
  master_username    = var.admin_username
  master_password    = random_password.admin.result

  # dc2.large, which the brief specifies, is no longer orderable for new
  # clusters - AWS retired DC2. ra3.large is the smallest current node type.
  node_type       = var.node_type
  number_of_nodes = var.number_of_nodes
  cluster_type    = var.number_of_nodes > 1 ? "multi-node" : "single-node"

  cluster_subnet_group_name    = aws_redshift_subnet_group.main.name
  cluster_parameter_group_name = aws_redshift_parameter_group.main.name
  vpc_security_group_ids       = [var.security_group_id]
  port                         = var.redshift_port

  # No public endpoint at all - not merely firewalled off.
  publicly_accessible = false

  encrypted  = true
  kms_key_id = var.kms_key_arn # null = the AWS-managed aws/redshift key

  iam_roles = [aws_iam_role.redshift.arn]

  automated_snapshot_retention_period = var.snapshot_retention_days
  preferred_maintenance_window        = var.maintenance_window

  # Lab cluster: skip the final snapshot so destroy is quick and free.
  skip_final_snapshot = true

  tags = merge(local.common_tags, { Name = var.cluster_identifier })
}

# Audit logging is a separate resource in AWS provider v6 - it used to be an
# inline `logging` block on the cluster.
resource "aws_redshift_logging" "main" {
  cluster_identifier   = aws_redshift_cluster.main.cluster_identifier
  log_destination_type = "cloudwatch"
  log_exports          = ["useractivitylog", "userlog", "connectionlog"]

  depends_on = [aws_cloudwatch_log_group.redshift]
}
