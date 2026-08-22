"""Verify the cluster's security posture, then run SQL against it.

Uses the Redshift Data API. That is not a convenience here - the cluster has no
public endpoint and sits in subnets with no internet route, so JDBC from a laptop
cannot reach it at all. The Data API is an AWS-side control-plane service that
talks to the cluster for you, authenticating with the Secrets Manager secret.

    python scripts/verify_cluster.py
"""

import argparse
import json
import subprocess
import sys
import time

import boto3


def tf(name):
    return subprocess.run(
        ["terraform", "-chdir=terraform", "output", "-raw", name],
        capture_output=True, text=True, check=True,
    ).stdout.strip()


def tf_json(name):
    return json.loads(subprocess.run(
        ["terraform", "-chdir=terraform", "output", "-json", name],
        capture_output=True, text=True, check=True,
    ).stdout)


class Warehouse:
    def __init__(self, region, cluster_id, database, secret_arn):
        self.redshift = boto3.client("redshift", region_name=region)
        self.data = boto3.client("redshift-data", region_name=region)
        self.ec2 = boto3.client("ec2", region_name=region)
        self.cluster_id = cluster_id
        self.database = database
        self.secret_arn = secret_arn
        self._describe = self.redshift.describe_clusters(
            ClusterIdentifier=cluster_id
        )["Clusters"][0]

    @property
    def described(self):
        return self._describe

    def sql(self, statement):
        """Run one statement and return its rows as plain Python values."""
        started = self.data.execute_statement(
            ClusterIdentifier=self.cluster_id,
            Database=self.database,
            SecretArn=self.secret_arn,
            Sql=statement,
        )
        statement_id = started["Id"]

        while True:
            status = self.data.describe_statement(Id=statement_id)
            if status["Status"] in ("FINISHED", "FAILED", "ABORTED"):
                break
            time.sleep(1)

        if status["Status"] != "FINISHED":
            raise RuntimeError(f"{status['Status']}: {status.get('Error', 'no detail')}")

        if not status.get("HasResultSet"):
            return []

        result = self.data.get_statement_result(Id=statement_id)
        return [
            [next(iter(cell.values())) if "isNull" not in cell else None for cell in row]
            for row in result["Records"]
        ]


CHECKS = []


def check(fn):
    CHECKS.append(fn)
    return fn


@check
def cluster_is_available(wh):
    assert wh.described["ClusterStatus"] == "available", wh.described["ClusterStatus"]


@check
def storage_is_encrypted(wh):
    assert wh.described["Encrypted"] is True
    assert wh.described.get("KmsKeyId"), "encrypted but no KMS key recorded"


@check
def not_publicly_accessible(wh):
    assert wh.described["PubliclyAccessible"] is False
    # A private cluster gets no public IP or public DNS name at all.
    assert not wh.described.get("ElasticIpStatus"), "cluster has an elastic IP"


@check
def deployed_across_two_private_subnets(wh):
    subnet_group = wh.redshift.describe_cluster_subnet_groups(
        ClusterSubnetGroupName=wh.described["ClusterSubnetGroupName"]
    )["ClusterSubnetGroups"][0]
    subnets = subnet_group["Subnets"]
    assert len(subnets) >= 2, f"only {len(subnets)} subnet(s) in the group"

    azs = {s["SubnetAvailabilityZone"]["Name"] for s in subnets}
    assert len(azs) >= 2, f"all subnets in one AZ: {azs}"

    # "Private" means no route to an internet gateway, not just a naming choice.
    for subnet in subnets:
        tables = wh.ec2.describe_route_tables(
            Filters=[{"Name": "association.subnet-id", "Values": [subnet["SubnetIdentifier"]]}]
        )["RouteTables"]
        for table in tables:
            gateways = [r.get("GatewayId", "") for r in table["Routes"]]
            assert not any(g.startswith("igw-") for g in gateways), \
                f"{subnet['SubnetIdentifier']} routes to an internet gateway"


@check
def security_group_allows_nothing_from_the_internet(wh):
    group_ids = [g["VpcSecurityGroupId"] for g in wh.described["VpcSecurityGroups"]]
    groups = wh.ec2.describe_security_groups(GroupIds=group_ids)["SecurityGroups"]
    for group in groups:
        for rule in group["IpPermissions"]:
            for cidr in rule.get("IpRanges", []):
                assert cidr["CidrIp"] != "0.0.0.0/0", \
                    f"{group['GroupId']} allows {rule.get('FromPort')} from the world"


@check
def iam_role_attached_for_copy(wh):
    roles = wh.described.get("IamRoles", [])
    assert roles, "no IAM role attached - COPY from S3 would need credentials in SQL"
    assert all(r["ApplyStatus"] == "in-sync" for r in roles), roles


@check
def audit_logging_enabled(wh):
    logging = wh.redshift.describe_logging_status(ClusterIdentifier=wh.cluster_id)
    assert logging["LoggingEnabled"] is True, logging
    assert logging.get("LogDestinationType") == "cloudwatch", logging


@check
def ssl_is_required(wh):
    group_name = wh.described["ClusterParameterGroups"][0]["ParameterGroupName"]
    params = wh.redshift.describe_cluster_parameters(ParameterGroupName=group_name)
    by_name = {p["ParameterName"]: p["ParameterValue"] for p in params["Parameters"]}
    assert by_name.get("require_ssl") == "true", by_name.get("require_ssl")


@check
def automated_snapshots_retained(wh):
    assert wh.described["AutomatedSnapshotRetentionPeriod"] >= 1


def run_sql_suite(wh):
    print("\n-- SQL over the Data API --")

    version = wh.sql("SELECT version(), current_user, current_database()")
    print(f"  {version[0][0][:52]}")
    print(f"  user={version[0][1]}  database={version[0][2]}")

    wh.sql("DROP TABLE IF EXISTS customers")
    wh.sql("""
        CREATE TABLE customers (
            customer_id   INTEGER,
            customer_name VARCHAR(100),
            country       VARCHAR(50),
            signup_date   DATE
        )
    """)
    wh.sql("""
        INSERT INTO customers VALUES
        (1, 'Alice Johnson', 'USA',       '2024-01-15'),
        (2, 'Bob Smith',     'Canada',    '2024-01-20'),
        (3, 'Charlie Brown', 'USA',       '2024-02-01'),
        (4, 'Diana Prince',  'UK',        '2024-02-10'),
        (5, 'Eve Wilson',    'Australia', '2024-02-15')
    """)

    rows = wh.sql("SELECT customer_id, customer_name, country FROM customers ORDER BY customer_id")
    for row in rows:
        print(f"  {row[0]}  {row[1]:<15} {row[2]}")
    assert len(rows) == 5, f"expected 5 rows, got {len(rows)}"

    grouped = wh.sql(
        "SELECT country, COUNT(*) FROM customers GROUP BY country ORDER BY 2 DESC, 1"
    )
    print(f"  countries: {[(r[0], r[1]) for r in grouped]}")
    assert grouped[0] == ["USA", 2], grouped[0]

    # Redshift is columnar, so every table carries per-column encoding. Worth
    # seeing now because it is the whole subject of the next lab.
    encodings = wh.sql("""
        SELECT "column", type, encoding, distkey, sortkey
        FROM pg_table_def
        WHERE tablename = 'customers'
        ORDER BY "column"
    """)
    print("\n  column encodings chosen automatically:")
    for col, coltype, encoding, distkey, sortkey in encodings:
        print(f"    {col:<14} {coltype:<20} encoding={encoding:<8} distkey={distkey} sortkey={sortkey}")

    wh.sql("DROP TABLE customers")
    print("\n  test table dropped")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--region")
    args = parser.parse_args()

    region = args.region or tf("aws_region")
    wh = Warehouse(region, tf("cluster_identifier"), tf("database_name"), tf("secret_arn"))

    described = wh.described
    print(f"cluster:  {described['ClusterIdentifier']}  ({described['ClusterStatus']})")
    print(f"nodes:    {described['NumberOfNodes']} x {described['NodeType']}")
    print(f"endpoint: {described['Endpoint']['Address']}:{described['Endpoint']['Port']}")
    print(f"vpc:      {described['VpcId']}\n")

    failures = 0
    for fn in CHECKS:
        try:
            fn(wh)
            print(f"ok    {fn.__name__}")
        except AssertionError as exc:
            failures += 1
            print(f"FAIL  {fn.__name__}: {exc}")

    run_sql_suite(wh)

    print("\nall checks passed" if not failures else f"\n{failures} check(s) failed")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
