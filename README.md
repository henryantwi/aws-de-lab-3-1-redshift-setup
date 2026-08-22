# Lab 3.1 — Redshift Cluster Setup + Security

Terraform-managed Redshift cluster in private subnets with no public endpoint, encrypted
storage, enforced SSL, generated credentials in Secrets Manager, audit logging to CloudWatch,
and a verifier that asserts the security posture before running any SQL.

Self-contained: own VPC, own subnets, own bucket, own cluster.

```
VPC 10.40.0.0/16
├── private subnet (eu-west-1a)  ─┐
├── private subnet (eu-west-1b)  ─┤ redshift subnet group
├── S3 gateway endpoint            │   (no IGW, no NAT, no internet route)
└── security group: 5439 from VPC CIDR only
                                   │
                    redshift-tier3-lab: 2 x ra3.large
                    encrypted (KMS) · require_ssl · publicly_accessible = false
                    IAM role for COPY/UNLOAD · audit logs to CloudWatch
                                   │
              Secrets Manager  ──> Redshift Data API  <── verify_cluster.py
```

## Layout

```
terraform/
  main.tf / variables.tf / outputs.tf
  modules/
    network/           VPC, two private subnets, S3 gateway endpoint, security group
    redshift_cluster/  generated password, secret, subnet group, parameter group,
                       IAM role, log groups, cluster, logging
scripts/verify_cluster.py   9 security assertions + the brief's SQL suite, over the Data API
user-guide.md
```

## Two substitutions from the brief

**`dc2.large` no longer exists for new clusters.** AWS has retired DC2:

```bash
aws redshift describe-orderable-cluster-options --region eu-west-1 \
  --query 'OrderableClusterOptions[].NodeType' --output text | tr '\t' '\n' | sort -u
# ra3.16xlarge  ra3.4xlarge  ra3.large  ra3.xlplus  rg.*
```

`ra3.large` is the smallest current node type, so that is what this builds.

**The brief's network design contradicts itself.** It sets `Publicly accessible: OFF` and puts
the cluster in private subnets, then tells you to add a security group rule for your home IP
on port 5439 and connect from Query Editor v2. A cluster with no public endpoint cannot be
reached from a home IP whatever the security group says — that rule is permanently dead
config that only looks like access control.

This lab keeps the cluster genuinely private and reaches it through the **Redshift Data API**,
an AWS-side service that talks to the cluster on your behalf and authenticates with the
Secrets Manager secret. Query Editor v2 works the same way, which is why the brief's setup
appears to work despite the contradiction.

## Run it

```bash
cd terraform && terraform init && terraform apply     # ~10 minutes to provision
```

```bash
python scripts/verify_cluster.py
```

Ad-hoc SQL without any network path to the cluster:

```bash
aws redshift-data execute-statement --cluster-identifier redshift-tier3-lab --database analytics --secret-arn $(cd terraform && terraform output -raw secret_arn) --sql "SELECT current_user" --region eu-west-1
```

## What the verifier asserts

| Check | Why it matters |
|---|---|
| `cluster_is_available` | baseline |
| `storage_is_encrypted` | GDPR/HIPAA/PCI; confirms a KMS key is recorded |
| `not_publicly_accessible` | no public endpoint, no elastic IP |
| `deployed_across_two_private_subnets` | 2+ AZs, and **no route to an internet gateway** |
| `security_group_allows_nothing_from_the_internet` | no `0.0.0.0/0` on any rule |
| `iam_role_attached_for_copy` | COPY without credentials in SQL text |
| `audit_logging_enabled` | logging on, destination CloudWatch |
| `ssl_is_required` | `require_ssl=true`; Redshift accepts plaintext otherwise |
| `automated_snapshots_retained` | recoverable |

Then it runs the brief's SQL — `version()`, create/insert/select — plus a `pg_table_def`
query showing the column encodings Redshift picked (`az64`, `lzo`), which is the subject of
lab 3.2.

## Tear down

```bash
cd terraform && terraform destroy
```

**Do this the moment you finish.** 2 × ra3.large bills continuously while the cluster exists,
whether or not anyone queries it. Everything else here (VPC, endpoint, secret, log groups) is
free or negligible.
