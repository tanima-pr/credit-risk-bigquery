"""Download the UCI "Default of Credit Card Clients" dataset and write a BigQuery-ready CSV.

Usage:
    python scripts/prepare_csv.py            # downloads into data/
    python scripts/prepare_csv.py --xls PATH # use a copy you already downloaded

Output: data/uci_credit_card_default.csv  (30,000 rows, 25 columns, header row)

Source: Yeh, I-C. (2009). UCI Machine Learning Repository, dataset id 350.
        https://archive.ics.uci.edu/dataset/350  (licence: CC BY 4.0)
"""
import argparse
import io
import pathlib
import sys
import urllib.request
import zipfile

import pandas as pd

URL = "https://archive.ics.uci.edu/static/public/350/default+of+credit+card+clients.zip"
ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "data" / "uci_credit_card_default.csv"
EXPECTED_ROWS = 30_000
EXPECTED_COLS = 25


def load_xls(xls_path: str | None) -> pd.DataFrame:
    if xls_path:
        return pd.read_excel(xls_path, header=1)  # row 0 is a second "X1..X23" header
    print(f"Downloading {URL}")
    with urllib.request.urlopen(URL, timeout=60) as resp:
        zf = zipfile.ZipFile(io.BytesIO(resp.read()))
    name = next(n for n in zf.namelist() if n.endswith(".xls"))
    return pd.read_excel(zf.open(name), header=1)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--xls", help="path to an already-downloaded .xls file")
    args = ap.parse_args()

    df = load_xls(args.xls)
    df.columns = [c.strip().replace(" ", "_") for c in df.columns]

    # Fail fast if the source is not what the rest of the pipeline expects.
    problems = []
    if df.shape != (EXPECTED_ROWS, EXPECTED_COLS):
        problems.append(f"shape {df.shape}, expected ({EXPECTED_ROWS}, {EXPECTED_COLS})")
    if df.isna().any().any():
        problems.append("source contains nulls")
    if problems:
        print("Source check failed: " + "; ".join(problems), file=sys.stderr)
        return 1

    OUT.parent.mkdir(exist_ok=True)
    df.to_csv(OUT, index=False)
    print(f"Wrote {OUT} ({len(df):,} rows, {df.shape[1]} columns)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
