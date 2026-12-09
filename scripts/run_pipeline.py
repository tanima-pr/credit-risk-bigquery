"""Run the SQL pipeline end to end from Python (optional; the console works too).

Runs sql/01..05 in order against your BigQuery project. Stops at the first
failure; if the QC gate (02) fails, prints the failing checks and exits 1, so
features and the model are never rebuilt on bad data.

Setup (once):
    pip install -r requirements.txt
    gcloud auth application-default login

Usage:
    python scripts/run_pipeline.py --project YOUR_PROJECT_ID
    python scripts/run_pipeline.py --project YOUR_PROJECT_ID --from-step 03
"""
import argparse
import pathlib
import sys
import time

from google.cloud import bigquery

SQL_DIR = pathlib.Path(__file__).resolve().parents[1] / "sql"
STEPS = ["01_staging", "02_quality_checks", "03_features", "04_train_model", "05_evaluate"]


def print_rows(client: bigquery.Client, sql: str) -> None:
    rows = list(client.query(sql).result())
    if not rows:
        print("  (no rows)")
        return
    cols = list(rows[0].keys())
    print("  " + " | ".join(cols))
    for r in rows:
        print("  " + " | ".join(str(r[c]) for c in cols))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--project", required=True, help="GCP project id (the sandbox project)")
    ap.add_argument("--from-step", default="01", help="first step to run, e.g. 03")
    args = ap.parse_args()

    client = bigquery.Client(project=args.project, location="US")
    steps = [s for s in STEPS if s[:2] >= args.from_step]

    for step in steps:
        sql = (SQL_DIR / f"{step}.sql").read_text()
        print(f"\n=== {step} ===")
        t0 = time.time()
        try:
            client.query(sql).result()
        except Exception as exc:  # BigQuery raises BadRequest for ASSERT failures
            print(f"FAILED after {time.time() - t0:.0f}s: {exc}")
            if step == "02_quality_checks":
                print("\nFailing QC checks:")
                print_rows(client, "SELECT check_id, rule, exceptions FROM credit_staging.qc_results "
                                   "WHERE status = 'FAIL' ORDER BY check_id")
            return 1
        print(f"ok ({time.time() - t0:.0f}s)")

        if step == "02_quality_checks":
            print_rows(client, "SELECT check_id, severity, status, exceptions, rule "
                               "FROM credit_staging.qc_results ORDER BY check_id")
        if step == "05_evaluate":
            print_rows(client, "SELECT * EXCEPT(evaluated_at) FROM credit_mart.model_summary")

    print("\nPipeline finished.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
