"""Run a PySpark application in YARN cluster mode under Prefect."""

import argparse
import os
from pathlib import Path

from prefect import flow, get_run_logger, task
from prefect.cache_policies import NO_CACHE
from prefect.runtime import flow_run

from spark_runner import (
    cluster_environment,
    check_environment,
    submit_application,
    verify_application,
)


PROJECT_DIR = Path(__file__).resolve().parent


@task(name="check-yarn-environment", retries=0, cache_policy=NO_CACHE)
def preflight(app: Path) -> None:
    env = cluster_environment(os.environ)
    running = check_environment(env, app)
    get_run_logger().info(
        "Found %s RUNNING YARN node(s) using %s",
        running,
        env["HADOOP_CONF_DIR"],
    )


@task(name="submit-spark-on-yarn", retries=0, cache_policy=NO_CACHE)
def submit(app: Path, app_args: list[str], log_dir: Path, py_files: list[str] | None = None) -> str:
    logger = get_run_logger()
    logger.info(
        "Submitting %s to YARN. Spark client log: %s",
        app,
        log_dir / "spark-submit.log",
    )
    app_id = submit_application(
        cluster_environment(os.environ), app, app_args, log_dir, py_files=py_files
    )
    logger.info("spark-submit completed for %s", app_id)
    return app_id


@task(name="verify-yarn-application", retries=0, cache_policy=NO_CACHE)
def verify(app_id: str, log_dir: Path) -> dict[str, str]:
    return verify_application(
        cluster_environment(os.environ), app_id, log_dir
    )


@flow(name="hw4-spark-yarn", retries=0)
def spark_yarn_flow(
    app_path: str = str(PROJECT_DIR / "spark_smoke.py"),
    app_args: list[str] | None = None,
    py_files: list[str] | None = None,
) -> dict[str, str]:
    app = Path(app_path).expanduser().resolve()
    preflight(app)

    log_root = Path(os.environ.get("HW4_LOG_DIR") or PROJECT_DIR / "logs")
    log_dir = log_root.expanduser().resolve() / flow_run.id
    log_dir.mkdir(parents=True, exist_ok=True)

    app_id = submit(app, app_args or [], log_dir, py_files)
    receipt = verify(app_id, log_dir)

    get_run_logger().info(
        "HW4_SUCCESS application_id=%s state=%s final_state=%s logs=%s",
        app_id,
        receipt["state"],
        receipt["final_state"],
        log_dir,
    )
    return {**receipt, "log_dir": str(log_dir)}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "app", nargs="?", default=str(PROJECT_DIR / "spark_smoke.py")
    )
    parser.add_argument("app_args", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    spark_yarn_flow(args.app, args.app_args)


if __name__ == "__main__":
    main()
