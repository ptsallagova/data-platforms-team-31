"""Exercise one small Spark SQL job on YARN without external input."""

import argparse


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fail", action="store_true", help="raise an error in the YARN driver")
    args = parser.parse_args()

    from pyspark.sql import SparkSession

    spark = SparkSession.builder.appName("hw4-yarn-smoke").getOrCreate()
    try:
        master = spark.sparkContext.master
        if master != "yarn":
            raise RuntimeError(f"Expected Spark master yarn, got {master!r}")
        if args.fail:
            raise RuntimeError("Intentional HW4 smoke application failure")

        result = (
            spark.range(0, 1000, 1, 2)
            .selectExpr("count(*) AS row_count", "sum(id) AS id_sum")
            .first()
        )
        if (result.row_count, result.id_sum) != (1000, 499500):
            raise RuntimeError(f"Unexpected smoke result: {result}")
        print(f"HW4_SMOKE_OK master={master} rows={result.row_count} sum={result.id_sum}", flush=True)
    finally:
        spark.stop()


if __name__ == "__main__":
    main()
