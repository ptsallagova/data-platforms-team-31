"""Orchestrate Spark on YARN and publish a verified Parquet snapshot in Hive."""

import argparse
import fcntl
import json
import os
import re
import subprocess
from pathlib import Path
from uuid import uuid4

from prefect import flow, get_run_logger, task
from prefect.cache_policies import NO_CACHE

from flow import spark_yarn_flow
from spark_runner import cluster_environment

DATABASE = "hw5"
TABLE = "covid_monthly"
TARGET = f"{DATABASE}.{TABLE}"
HDFS_ROOT = "hdfs://team-31-nn:9000/user/hadoop/hw5/covid_monthly"
MODULES = (
    Path("/opt/prefect_project/load_data.py"),
    Path("/home/hadoop/hw5_part3/transformations.py"),
)
SCRIPT = Path(__file__).with_name("covid_monthly.py").resolve()
COLUMN_NAME = re.compile(r"[a-z_][a-z0-9_]*", re.ASCII)
HIVE_TYPE = re.compile(
    r"(?:string|boolean|tinyint|smallint|int|bigint|float|double|date|timestamp"
    r"|binary|decimal\([0-9]+,[0-9]+\))"
)


def beeline(sql):
    env = cluster_environment(os.environ)
    hive_home = Path(env.get("HIVE_HOME") or Path.home() / "hive")
    env["HIVE_HOME"] = str(hive_home)
    env.setdefault("HIVE_CONF_DIR", str(Path.home() / "hive-server2-conf"))
    result = subprocess.run(
        [
            str(hive_home / "bin" / "beeline"),
            "-u", os.getenv("HW5_HIVE_JDBC", "jdbc:hive2://team-31-nn:10000/default"),
            "-n", os.getenv("HW5_HIVE_USER", "hadoop"),
            "--silent=true", "--showHeader=false", "--outputformat=tsv2", "--force=false",
            "-e", sql,
        ],
        env=env,
        check=True,
        timeout=300,
        stdout=subprocess.PIPE,
        text=True,
    )
    return result.stdout.strip()


def read_schema(run_path):
    env = cluster_environment(os.environ)
    result = subprocess.run(
        [str(Path(env["HADOOP_HOME"]) / "bin" / "hdfs"), "dfs", "-cat",
         f"{run_path}/schema/part-*"],
        env=env,
        check=True,
        timeout=30,
        stdout=subprocess.PIPE,
        text=True,
    )
    schema = [tuple(field) for field in json.loads(result.stdout)]
    names = set()
    for name, hive_type in schema:
        if not COLUMN_NAME.fullmatch(name) or not HIVE_TYPE.fullmatch(hive_type):
            raise ValueError(f"Unsupported Hive column from part 3: {name!r} {hive_type!r}")
        if name in names:
            raise ValueError(f"Duplicate Hive column: {name}")
        names.add(name)
    if not {"country", "month", "report_date"}.issubset(names):
        raise ValueError("Hive schema must include country, month and report_date")
    return schema


def create_table(table, schema, location):
    columns = ", ".join(f"`{name}` {hive_type}" for name, hive_type in schema)
    beeline(
        f"CREATE EXTERNAL TABLE {table} ({columns}) STORED AS PARQUET "
        f"LOCATION '{location}' TBLPROPERTIES ('external.table.purge'='false');"
    )


def validate_snapshot(table, expected_rows):
    result = beeline(
        f"""
        SET hive.compute.query.using.stats=false;
        SELECT COALESCE(SUM(group_size), 0),
               COALESCE(SUM(CASE WHEN group_size > 1 THEN 1 ELSE 0 END), 0),
               COALESCE(SUM(CASE WHEN country IS NULL OR `month` IS NULL
                                 OR report_dates <> group_size THEN 1 ELSE 0 END), 0)
        FROM (
            SELECT country, `month`, COUNT(*) AS group_size,
                   COUNT(report_date) AS report_dates
            FROM {table} GROUP BY country, `month`
        ) grouped;
        """
    )
    rows, duplicate_keys, invalid_groups = map(int, result.split("\t"))
    if rows == 0 or duplicate_keys or invalid_groups:
        raise ValueError(
            f"Invalid Hive data: rows={rows}, duplicate_keys={duplicate_keys}, "
            f"groups_with_null_keys_or_report_date={invalid_groups}"
        )
    if expected_rows is not None and rows != expected_rows:
        raise ValueError(f"Expected {expected_rows} rows, Hive returned {rows}")
    return rows


def table_metadata(table):
    fields = {}
    for line in beeline(f"DESCRIBE FORMATTED {table};").splitlines():
        parts = line.split("\t")
        if len(parts) >= 2:
            fields[parts[0].strip().rstrip(":")] = parts[1].strip()
    return fields


def publish_snapshot(staging_table, schema, location, expected_rows):
    beeline(f"CREATE DATABASE IF NOT EXISTS {DATABASE};")
    try:
        create_table(staging_table, schema, location)
        rows = validate_snapshot(staging_table, expected_rows)

        tables = beeline(f"SHOW TABLES IN {DATABASE} LIKE '{TABLE}';").splitlines()
        if TABLE in tables:
            old_metadata = table_metadata(TARGET)
            if (
                old_metadata.get("Table Type") != "EXTERNAL_TABLE"
                or not old_metadata.get("Location", "").startswith(f"{HDFS_ROOT}/run_")
                or not old_metadata.get("InputFormat", "").endswith(".MapredParquetInputFormat")
            ):
                raise RuntimeError(f"{TARGET} already exists outside the expected configuration")

            existing_schema = [
                (parts[0].strip(), parts[1].replace(" ", "").strip())
                for parts in (
                    row.split("\t") for row in beeline(f"DESCRIBE {TARGET};").splitlines()
                )
                if len(parts) >= 2
            ]
            if existing_schema != schema:
                raise RuntimeError(f"{TARGET} schema differs from part 3: {existing_schema!r}")
            beeline(f"ALTER TABLE {TARGET} SET LOCATION '{location}';")
        else:
            create_table(TARGET, schema, location)

        if table_metadata(TARGET).get("Location", "").rstrip("/") != location:
            raise RuntimeError(f"{TARGET} does not point to {location}")
        get_run_logger().info(
            "Hive OK: %s | rows=%s | duplicate_keys=0 | location=%s", TARGET, rows, location
        )
        return rows
    finally:
        try:
            beeline(f"DROP TABLE IF EXISTS {staging_table};")
        except (OSError, subprocess.SubprocessError) as exc:
            get_run_logger().warning("Could not drop staging table %s: %s", staging_table, exc)


@task(name="publish-and-check-hive-table", retries=0, cache_policy=NO_CACHE)
def publish_covid_monthly(run_path: str, run_id: str, expected_rows: int | None) -> int:
    schema = read_schema(run_path)
    staging_table = f"{DATABASE}.covid_monthly_stage_{run_id}"
    return publish_snapshot(staging_table, schema, f"{run_path}/data", expected_rows)


@flow(name="hw5-covid-hdfs-to-hive", retries=0)
def hw5_flow(expected_rows: int | None = None) -> dict:
    if expected_rows is not None and expected_rows <= 0:
        raise ValueError("expected_rows must be positive")
    for path in (*MODULES, SCRIPT):
        if not path.is_file() or not os.access(path, os.R_OK):
            raise FileNotFoundError(f"Required readable input file: {path}")

    lock_dir = Path.home() / ".cache" / "hw5-prefect"
    lock_dir.mkdir(parents=True, exist_ok=True)
    with (lock_dir / "publish.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise RuntimeError("Another HW5 publication is running on this node") from exc
        run_id = uuid4().hex
        run_path = f"{HDFS_ROOT}/run_{run_id}"
        receipt = spark_yarn_flow(
            str(SCRIPT), [run_path], py_files=[str(path) for path in MODULES]
        )
        rows = publish_covid_monthly(run_path, run_id, expected_rows)
        return {**receipt, "table": TARGET, "rows": rows, "location": f"{run_path}/data"}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--expected-rows", type=int)
    args = parser.parse_args()
    hw5_flow(expected_rows=args.expected_rows)
