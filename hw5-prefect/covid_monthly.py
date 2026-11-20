"""Spark entry point. Read the team's dataset and save one Parquet snapshot."""

import argparse
import json

from pyspark.sql import SparkSession

from load_data import load_data
from transformations import transform_data


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("run_path", help="HDFS directory reserved for this run")
    args = parser.parse_args()

    spark = SparkSession.builder.appName("hw5-covid-monthly").getOrCreate()
    try:
        if spark.sparkContext.master != "yarn":
            raise RuntimeError(f"Expected YARN, got {spark.sparkContext.master}")

        monthly = transform_data(load_data(spark))
        schema = [(field.name, field.dataType.simpleString()) for field in monthly.schema]
        required = {"country", "month", "report_date"}
        missing = required.difference(monthly.columns)
        if missing:
            raise ValueError(f"Missing columns from part 3: {sorted(missing)}")

        monthly.coalesce(1).write.mode("errorifexists").parquet(f"{args.run_path}/data")
        spark.createDataFrame([(json.dumps(schema),)], ["value"]).coalesce(1).write.mode(
            "errorifexists"
        ).text(f"{args.run_path}/schema")
        print(f"Saved Spark snapshot to {args.run_path}/data")
    finally:
        spark.stop()


if __name__ == "__main__":
    main()
