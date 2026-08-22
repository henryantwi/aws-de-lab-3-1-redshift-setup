# Lab 3.1 User Guide — Redshift Cluster Setup + Security

My notes from standing up a warehouse that is actually private, and from noticing that the
brief's network design cannot work as written.

---

## Why this lab matters

Everything so far has been storage and compute you rent by the second. A Redshift cluster is
different in two ways that change how you treat it: it **bills continuously whether or not
anyone queries it**, and it is **long-lived infrastructure with a security boundary** — a
single endpoint holding all your analytical data.

That makes this the first lab where the interesting work is the configuration around the
thing rather than the thing itself. Creating a cluster is one API call. Creating one that
isn't reachable from the internet, doesn't have a password in a chat message, refuses
plaintext connections, and records who ran what — that's the lab.

---

## The mental model

**Columnar storage.** A row store keeps `(1, Shoes, 50, 2024-01-01)` together. Redshift keeps
all the `product` values together, all the `price` values together. A query touching 2 of 30
columns reads 2 columns' worth of blocks. That single fact explains the performance
difference the brief quotes, and it's also why compression is per-column (`az64` for numbers
and dates, `lzo` for text — visible in `pg_table_def` at the end of the verifier).

**Leader and compute nodes.** The leader parses SQL, builds a plan, and distributes it;
compute nodes hold slices of the data and execute in parallel. You pay per compute node.
Two nodes means the data is spread across two, which is what makes DISTKEY choice matter in
the next lab.

**RA3 vs DC2.** DC2 bundled compute and local SSD, so growing storage meant buying compute.
RA3 separates them: managed storage in S3 with local SSD as cache, scaled independently.
This is why AWS retired DC2 — and why the brief's node type no longer exists.

**The Data API.** A control-plane service that runs SQL for you: you call
`redshift-data:ExecuteStatement`, AWS reaches the cluster internally, you poll for results.
No JDBC, no driver, no network path from your machine. For a private cluster it isn't a
convenience, it's the only option — and it's how Query Editor v2 works too.

---

## What I built

### A genuinely private network

Two subnets in two AZs, a route table with **no** internet gateway and **no** NAT, and an S3
gateway endpoint:

```hcl
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  # deliberately no routes
}

resource "aws_vpc_endpoint" "s3" {
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]
}
```

COPY and UNLOAD still need S3. Without a route they'd fail; a NAT gateway would fix it at
about $32/month plus data processing. A **gateway endpoint costs nothing** and keeps the
traffic on the AWS network. For S3 and DynamoDB specifically, there is no reason to pay for
NAT.

Two AZs isn't decoration either — Redshift requires a subnet group spanning at least two, and
a single-AZ warehouse is a single point of failure regardless of node count.

### The contradiction in the brief

The brief says, in the same cluster:

- Step 6.5: `Publicly accessible: OFF / Disabled`, deployed to private subnets
- Step 6.6: security group inbound `Redshift (5439)` from `Your IP address only`
- Step 7.2: connect from Query Editor v2 and run queries

Steps 6.5 and 6.6 cannot both be meaningful. With no public endpoint, the cluster has no
internet-routable address; a packet from a home IP has nowhere to go. The security group rule
is dead config — and dead security config is worse than none, because it reads like a control
during review.

What makes step 7.2 work anyway is that Query Editor v2 doesn't connect from your machine —
it uses the Data API from AWS's side. The brief never says so, so the reader concludes the IP
rule is what granted them access.

My version keeps the cluster private, drops the useless rule, restricts ingress to the VPC
CIDR for anything later run inside it, and does all testing through the Data API. The
verifier asserts there is no `0.0.0.0/0` rule and no route to an internet gateway — checking
the property rather than the label.

### Credentials nobody types

```hcl
resource "random_password" "admin" {
  length           = 32
  override_special = "!#$%&*()-_=+[]{}<>:?"   # Redshift rejects some symbols
}
```

stored in Secrets Manager in the shape the Data API expects, so the secret is also the
connection descriptor. The brief has you invent a password and "write it somewhere safe",
which in practice is a sticky note or a Slack message.

**The honest caveat, which I'd raise before a reviewer does:** the generated password is in
Terraform state. State is now a secret and belongs in an encrypted remote backend with
restricted access. The fully clean option is `manage_master_password = true`, which hands
generation and rotation to Redshift and never exposes the value — worth taking once you don't
need to read the password yourself. I kept the visible version because the Data API path is
clearer when you can see exactly what the secret holds.

### Encryption on both axes

`encrypted = true` covers data at rest. On its own that's half a control — Redshift accepts
plaintext connections by default, so a client that omits SSL gets an unencrypted session and
nothing warns anyone. The parameter group closes it:

```hcl
parameter {
  name  = "require_ssl"
  value = "true"
}
```

The brief covers at-rest encryption and never mentions in-transit.

### Audit logging

Three log types — `useractivitylog`, `userlog`, `connectionlog` — to CloudWatch with capped
retention. `useractivitylog` also needs `enable_user_activity_logging=true` in the parameter
group; enabling the export alone gives you an empty log, which is the same silent-observability
trap as the Firehose and DataSync labs.

Provider note: `aws_redshift_logging` is a separate resource in AWS provider v6. It used to be
an inline `logging` block, and `skip_final_cluster_snapshot` is now `skip_final_snapshot` —
both caught by `terraform validate`.

### A scoped role, not a blanket one

The cluster's role gets read on one bucket, write on the `unload*` prefix only, and read on
the Glue Catalog for Spectrum. Not `AmazonS3FullAccess`. Because the bucket is created in the
same stack, the ARN is knowable and the policy can name it.

---

## Issues I ran into

### 1. `dc2.large` cannot be ordered any more

Rather than assume, I asked:

```
ra3.16xlarge  ra3.4xlarge  ra3.large  ra3.xlplus  rg.12xlarge  rg.4xlarge  rg.large  rg.xlarge
```

No DC2 at all. Substituted `ra3.large`, the smallest current type. Worth checking rather than
copying a node type out of any document written more than a year ago — and a reminder that a
brief written against retired hardware will fail at the API, not at review.

### 2. Provider v6 moved two cluster arguments

`skip_final_cluster_snapshot` → `skip_final_snapshot`, and the inline `logging` block → the
`aws_redshift_logging` resource. Ten seconds to fix, but only because `terraform validate`
runs before `apply`. Validating a 10-minute-to-provision resource before paying for it is a
habit worth having.

### 3. Console encoding killed the verifier after the checks passed

All nine security checks printed, then:

```
UnicodeEncodeError: 'charmap' codec can't encode characters in position 2-3
```

Windows console is cp1252 and my section header used box-drawing characters. Cosmetic, but it
crashed the script *after* the expensive part — a passing test suite that exits non-zero is
indistinguishable from a failing one in CI. Replaced with ASCII.

My first fix attempt didn't take because I did a literal string replace on a line containing
escape sequences that didn't match the file's actual bytes; the second pass replaced the
character itself. Small thing, but I re-ran a script twice for no reason by not checking that
the edit had applied.

---

## Verification (what I actually observed)

```
terraform apply → 25 resources, ~10 minutes

cluster:  redshift-tier3-lab  (available)
nodes:    2 x ra3.large
endpoint: redshift-tier3-lab.cifzyphanewz.eu-west-1.redshift.amazonaws.com:5439

ok    cluster_is_available
ok    storage_is_encrypted
ok    not_publicly_accessible
ok    deployed_across_two_private_subnets
ok    security_group_allows_nothing_from_the_internet
ok    iam_role_attached_for_copy
ok    audit_logging_enabled
ok    ssl_is_required
ok    automated_snapshots_retained

-- SQL over the Data API --
  PostgreSQL 8.0.2 on i686-pc-linux-gnu, compiled by G
  user=awsadmin  database=analytics
  1  Alice Johnson   USA
  ...
  countries: [('USA', 2), ('Australia', 1), ('Canada', 1), ('UK', 1)]

  column encodings chosen automatically:
    country        character varying(50)  encoding=lzo   distkey=False sortkey=0
    customer_id    integer                encoding=az64  distkey=False sortkey=0
    customer_name  character varying(100) encoding=lzo   distkey=False sortkey=0
    signup_date    date                   encoding=az64  distkey=False sortkey=0

all checks passed
terraform destroy → 25 destroyed, no clusters remain
```

`PostgreSQL 8.0.2` in the version string is not a mistake — Redshift forked Postgres 8.0.2 in
2012 and kept the wire protocol, which is why Postgres drivers work and why Postgres features
newer than 2005 largely don't.

Note every column came back `distkey=False, sortkey=0`. Redshift picked compression
automatically but chose no distribution or sort key at all. That default is exactly what lab
3.2 exists to fix.

---

## Questions I'd expect at code review

**Why not Redshift Serverless?** For a lab it's cheaper and starts in ~2 minutes instead of
10, and it auto-pauses. I stayed provisioned because the brief is about cluster-level
security — subnet groups, parameter groups, node counts — and because lab 3.2's DISTKEY work
is about how data spreads across compute nodes, which is clearer when you can point at the
nodes. For genuinely spiky workloads Serverless is the better default now.

**Why two nodes?** The brief says HA, which isn't quite right — Redshift replicates within the
cluster and recovers failed nodes automatically; it isn't an active-active pair. The real
reasons for two are throughput and making distribution style meaningful. One node makes every
DISTKEY choice irrelevant because there's nowhere to distribute to.

**How would you connect a BI tool?** It has to originate inside the VPC or a peered network:
a private endpoint in the same VPC, a Direct Connect/VPN, or PrivateLink. Not by making the
cluster public.

**What's the recovery story?** Automated snapshots retained 1 day here (7–35 in production),
plus manual snapshots before risky changes. RA3 managed storage also keeps backups in S3
continuously.

**Is `require_ssl` enough for in-transit?** It forces TLS. You'd also want clients configured
with `sslmode=verify-full` so they validate the certificate rather than accepting any.

**Where's the cost risk?** The cluster itself. It bills every hour it exists, idle or not —
unlike every other lab in this programme, where cost tracked usage. That's why teardown is
step one of finishing, not an afterthought.

---

## Cost

| Item | Rate |
|---|---|
| 2 × ra3.large | billed continuously while the cluster exists |
| VPC, subnets, route table, S3 gateway endpoint | free |
| Secrets Manager secret | ~$0.40/month, prorated |
| CloudWatch logs | pennies at this volume |

This run: roughly 25 minutes from apply to destroy.

```bash
cd terraform && terraform destroy
```

---

## What I learned

- "Private subnet" is a claim about routes, not a naming convention — assert the absence of an
  IGW route, don't trust the label
- A security group rule that cannot be exercised is worse than no rule: it reads as a control
  during review
- Query Editor v2 reaches private clusters through the Data API, which is why the brief's
  contradictory network setup appears to work
- Encryption at rest without `require_ssl` is half a control
- Enabling a log export without its parameter-group switch produces an empty log
- `dc2.large` is retired; check `describe-orderable-cluster-options` rather than trusting a
  document
- A generated password still lands in Terraform state — either protect the state or use
  `manage_master_password`
- Redshift chooses compression automatically but no DISTKEY or SORTKEY, which is the entire
  premise of the next lab
- A cluster bills for existing, not for being used — teardown is part of finishing
