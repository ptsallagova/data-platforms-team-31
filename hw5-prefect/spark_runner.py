"""Local subprocess boundary for the Prefect Spark-on-YARN flow."""

from pathlib import Path
import os
import re
import subprocess
import time


SPARK_PYTHON = "/usr/bin/python3"
SUBMISSION = re.compile(
    r"(?:^|\s)(?:[\w.$]+\.)?(?:YarnClientImpl|Client):\s+"
    r"Submitted application (application_[0-9]+_[0-9]+)\b"
)
RUNNING_NODE = re.compile(r"^\s*\S+\s+RUNNING(?:\s|$)", re.MULTILINE)


def cluster_environment(source):
    env = dict(source)
    for key, directory in (
        ("JAVA_HOME", "java"),
        ("HADOOP_HOME", "hadoop"),
        ("SPARK_HOME", "spark"),
    ):
        env[key] = str(Path(env.get(key) or Path.home() / directory).expanduser().absolute())

    conf_dir = (
        env.pop("YARN_CONF_DIR", None)
        or env.get("HADOOP_CONF_DIR")
        or Path(env["HADOOP_HOME"]) / "etc" / "hadoop"
    )
    env["HADOOP_CONF_DIR"] = str(Path(conf_dir).expanduser().absolute())
    return env


def yarn_command(env, *args):
    return subprocess.run(
        [str(Path(env["HADOOP_HOME"]) / "bin/yarn"), *args],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        errors="replace",
        timeout=20,
    )


def check_environment(env, app):
    for binary in (
        Path(env["JAVA_HOME"]) / "bin/java",
        Path(env["SPARK_HOME"]) / "bin/spark-submit",
        Path(env["HADOOP_HOME"]) / "bin/yarn",
        Path(env.get("HW4_SPARK_PYTHON") or SPARK_PYTHON),
    ):
        if not binary.is_file() or not os.access(binary, os.X_OK):
            raise RuntimeError(f"Expected an executable file at {binary}")

    conf_dir = Path(env["HADOOP_CONF_DIR"])
    for file in (app, conf_dir / "core-site.xml", conf_dir / "yarn-site.xml"):
        if not file.is_file() or not os.access(file, os.R_OK):
            raise RuntimeError(f"Expected a readable file at {file}")

    try:
        report = yarn_command(env, "node", "-list")
    except subprocess.TimeoutExpired as exc:
        raise RuntimeError("Timed out waiting for yarn node -list") from exc
    running = len(RUNNING_NODE.findall(report.stdout))
    if report.returncode or not running:
        raise RuntimeError(f"Could not confirm a RUNNING YARN node.\n{report.stdout.strip()}")
    return running


def submitted_id(log_path):
    with log_path.open(encoding="utf-8", errors="replace") as log:
        matches = {match.group(1) for line in log for match in SUBMISSION.finditer(line)}
    return matches.pop() if len(matches) == 1 else None


def log_tail(log_path):
    with log_path.open("rb") as log:
        log.seek(max(0, log_path.stat().st_size - 8192))
        return "\n".join(log.read().decode("utf-8", errors="replace").splitlines()[-24:])


def submit_application(env, app, app_args, log_dir, py_files=None):
    timeout = int(env.get("HW4_SPARK_TIMEOUT_SECONDS") or "600")
    if timeout <= 0:
        raise ValueError("HW4_SPARK_TIMEOUT_SECONDS must be a positive integer")

    python = env.get("HW4_SPARK_PYTHON") or SPARK_PYTHON
    command = [
        str(Path(env["SPARK_HOME"]) / "bin/spark-submit"),
        "--master", "yarn",
        "--deploy-mode", "cluster",
        "--driver-memory", env.get("HW4_DRIVER_MEMORY") or "512m",
        "--executor-memory", env.get("HW4_EXECUTOR_MEMORY") or "512m",
        "--num-executors", env.get("HW4_EXECUTOR_INSTANCES") or "1",
        "--executor-cores", "1",
        "--conf", "spark.yarn.submit.waitAppCompletion=true",
        "--conf", "spark.yarn.maxAppAttempts=1",
        "--conf", "spark.dynamicAllocation.enabled=false",
        "--conf", "spark.sql.shuffle.partitions=2",
        "--conf", f"spark.pyspark.python={python}",
        "--conf", f"spark.pyspark.driver.python={python}",
    ]
    if py_files:
        command.extend(["--py-files", ",".join(py_files)])
    command.extend([str(app), *app_args])

    log_path = log_dir / "spark-submit.log"
    try:
        with log_path.open("w", encoding="utf-8") as log:
            result = subprocess.run(
                command, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=timeout
            )
    except subprocess.TimeoutExpired as exc:
        app_id = submitted_id(log_path)
        cleanup = "No unique submitted application ID was found for cleanup."
        if app_id:
            cleanup_path = log_dir / "yarn-kill.log"
            try:
                kill_result = yarn_command(env, "application", "-kill", app_id)
                cleanup_path.write_text(kill_result.stdout, encoding="utf-8")
                cleanup = f"YARN cleanup exit code {kill_result.returncode}. See {cleanup_path}."
            except (OSError, subprocess.TimeoutExpired) as error:
                cleanup = f"YARN cleanup could not complete ({error})."
        raise RuntimeError(
            f"spark-submit timed out after {timeout}s for {app_id or 'an unidentified application'}. "
            f"{cleanup} See {log_path}.\n{log_tail(log_path)}"
        ) from exc

    app_id = submitted_id(log_path)
    if result.returncode:
        raise RuntimeError(
            f"spark-submit exited with code {result.returncode} for "
            f"{app_id or 'an unidentified application'}. See {log_path}.\n{log_tail(log_path)}"
        )
    if not app_id:
        raise RuntimeError(f"No unique submitted application ID found in {log_path}.\n{log_tail(log_path)}")
    return app_id


def verify_application(env, app_id, log_dir):
    log_path = log_dir / "yarn-status.log"
    state = final_state = "UNKNOWN"

    with log_path.open("w", encoding="utf-8") as log:
        for attempt in range(1, 4):
            if attempt > 1:
                time.sleep(2)

            log.write(f"YARN status attempt {attempt} for {app_id}\n")
            try:
                report = yarn_command(env, "application", "-status", app_id)
            except subprocess.TimeoutExpired:
                log.write("The YARN status command timed out.\n")
                continue

            log.write(f"{report.stdout}\n")
            if report.returncode:
                continue

            report_header = re.split(
                r"^[ \t]*Diagnostics[ \t]*:", report.stdout, maxsplit=1, flags=re.M
            )[0]
            fields = dict(
                re.findall(
                    r"^\s*(Application-Id|State|Final-State)[ \t]*:[ \t]*(\S+)",
                    report_header,
                    re.M,
                )
            )

            if fields.get("Application-Id") != app_id:
                continue

            state = fields.get("State", "UNKNOWN")
            final_state = fields.get("Final-State", "UNKNOWN")

            if state == "FINISHED" and final_state == "SUCCEEDED":
                return {
                    "application_id": app_id,
                    "state": state,
                    "final_state": final_state,
                }

            if state in {"FAILED", "KILLED"} or final_state in {"FAILED", "KILLED"}:
                break

    raise RuntimeError(
        f"YARN application {app_id} reported {state}/{final_state}. See {log_path}."
    )
