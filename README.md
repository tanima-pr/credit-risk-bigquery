# Credit Card Default: a BigQuery data pipeline and PD model

A small end-to-end credit risk project built in the **BigQuery sandbox** (free, no billing account):

1. **Load** 30,000 credit card accounts (public UCI dataset) into a raw layer
2. **Stage** them into readable, documented columns → [data dictionary](docs/data_dictionary.md)
3. **QC gate**: 18 data quality checks; the run stops if any ERROR-level check fails
4. **Features**: delinquency, utilization and repayment-behaviour features
5. **Model**: logistic regression probability-of-default (PD) model in BigQuery ML
6. **Evaluate**: AUC / Gini, KS, a decile table, and a fairness check by group

```
 UCI .xls ──prepare_csv.py──► CSV ──upload──► credit_raw.uci_credit_card_default
                                                   │  01_staging.sql
                                                   ▼
                                        credit_staging.accounts ──02_quality_checks.sql──► credit_staging.qc_results
                                                   │                                         (ASSERT: stop on ERROR)
                                                   │  03_features.sql
                                                   ▼
                                        credit_mart.model_features ──04_train_model.sql──► credit_mart.pd_logreg
                                                   │  05_evaluate.sql
                                                   ▼
                              credit_mart.test_scores / model_summary / score_deciles
```

## Repo layout

| Path | What it is |
|---|---|
| `sql/00_setup.sql` … `sql/05_evaluate.sql` | The pipeline. Run in order. |
| `docs/data_dictionary.md` | Every column: source, meaning, valid values, known issues, QC check |
| `schema/raw_schema.json` | Explicit schema for the raw load (no auto-detect) |
| `scripts/prepare_csv.py` | Downloads the source and writes a BigQuery-ready CSV, with a shape check |
| `scripts/run_pipeline.py` | Optional: runs steps 01–05 from Python and stops on a QC failure |

---

## Runbook

Each step has a **Verify** line. Don't go on to the next step until it matches.

### 0. One-time setup (≈10 min)

1. Open <https://console.cloud.google.com/bigquery> and sign in with a Google account. Accept the sandbox prompt and create a project. No credit card needed.
2. Locally:
   ```bash
   python -m venv .venv && source .venv/bin/activate
   pip install -r requirements.txt
   ```

> Sandbox limits worth knowing: tables expire after **60 days**, and `INSERT/UPDATE/DELETE` aren't allowed. That's why every step uses `CREATE OR REPLACE TABLE … AS SELECT`. To rebuild after expiry, rerun the runbook.

### 1. Create the datasets

Paste `sql/00_setup.sql` into the query editor and click **Run**.

**Verify:** `credit_raw`, `credit_staging`, `credit_mart` appear in the Explorer panel.

### 2. Get the data

```bash
python scripts/prepare_csv.py
```

**Verify:** prints `Wrote …/data/uci_credit_card_default.csv (30,000 rows, 25 columns)`.

### 3. Load raw

In the Explorer: `credit_raw` → **⋮** → **Create table**

| Field | Value |
|---|---|
| Create table from | Upload → `data/uci_credit_card_default.csv` |
| File format | CSV |
| Table | `uci_credit_card_default` |
| Schema | Toggle **Edit as text**, paste the contents of `schema/raw_schema.json` |
| Advanced options → Header rows to skip | `1` |

(CLI alternative: `bq load --source_format=CSV --skip_leading_rows=1 credit_raw.uci_credit_card_default data/uci_credit_card_default.csv schema/raw_schema.json`)

**Verify:** `SELECT COUNT(*) FROM credit_raw.uci_credit_card_default` returns `30000`.

### 4. Stage

Run `sql/01_staging.sql`.

**Verify:** `credit_staging.accounts` has 30,000 rows and 29 columns.

### 5. QC gate

Run `sql/02_quality_checks.sql`.

**Verify:** the query finishes (the ASSERT didn't fire) and `qc_results` shows **13 PASS, 5 WARN, 0 FAIL**:

| Check | Expected | Meaning |
|---|---|---|
| QC05 | WARN 70 | 35 pairs of rows identical except for ID |
| QC09 | WARN 345 | Undocumented education codes → `unknown` |
| QC11 | WARN 54 | Undocumented marital code → `unknown` |
| QC16 | WARN 1,930 | Negative bill in some month (customer in credit) |
| QC17 | WARN 3,931 | Bill above limit in some month (over-limit) |
| all others | PASS 0 | |

Any other numbers mean the load went wrong. Fix it before going on.

### 6. Features

Run `sql/03_features.sql`.

**Verify:** the split query shows about 24,000 train / 6,000 test, both with a default rate near 22%.

### 7. Train

Run `sql/04_train_model.sql` (takes a minute or two).

**Verify:** `credit_mart.pd_logreg` exists. In the weights output, the delinquency features (`pay_status_m1_cat`, `max_months_late_6m`) should carry the largest weights.

### 8. Evaluate

Run `sql/05_evaluate.sql`.

**Verify (sanity ranges, not exact targets):**
- AUC **≈ 0.76–0.79**, Gini ≈ 0.52–0.58, KS ≈ 0.40–0.45. If AUC is well above 0.85, suspect leakage. Check that no target-derived column is a model input.
- `avg_predicted_pd` within about 1 point of `actual_default_rate` (the model is calibrated overall)
- Decile 1 default rate ≈ 65–75%, falling to ≈ 5–8% by decile 10

### Or: steps 4–8 from Python

```bash
gcloud auth application-default login
python scripts/run_pipeline.py --project YOUR_PROJECT_ID
```

---

## Results

> Fill in from your own run: `SELECT * FROM credit_mart.model_summary` and `credit_mart.score_deciles`.

| Metric | Value |
|---|---|
| Test accounts | |
| Actual default rate | |
| Avg predicted PD | |
| AUC | |
| Gini | |
| KS | |

**Findings**

- *Which features carry the most weight, and does that make business sense?*
- *What share of all defaults is in the riskiest 20% of accounts?* (`cum_share_of_defaults`, decile 2)
- *Fairness check (5d): which group's predicted PD differs most from its actual rate?*

## Design decisions

- **Three layers (raw / staging / mart).** Raw is never edited, so any number can be traced back to the source file.
- **Explicit schema** instead of auto-detect, so a changed source file fails loudly at load time.
- **QC gate with ASSERT.** ERROR checks stop the run. WARN checks record known quirks with counts, so a change between loads stands out.
- **Reproducible split.** Train/test comes from a hash of `account_id`, not `RAND()`, so every rerun gives the same split and the same metrics.
- **No protected attributes in the model.** Sex, marital status and age are only used afterwards, to check results by group.
- **No class re-weighting.** The output is meant to be a probability. Re-weighting would push every score up. Where to set the decline cut-off is a separate business decision.

## Limitations / next steps

- The target is "missed next month's payment". That's not the 90+ days past due over 12 months that a regulatory PD model would use.
- A single 2005 snapshot from one bank, so there's no out-of-time validation. With monthly snapshots I would train on earlier months and test on later ones.
- Next: Weight-of-Evidence binning and a points-based scorecard, Population Stability Index (PSI) between snapshots, and a boosted-tree challenger (`BOOSTED_TREE_CLASSIFIER`) to see how much a linear model leaves on the table.

## Data source & licence

Yeh, I-C. & Lien, C-H. (2009). *The comparisons of data mining techniques for the predictive accuracy of probability of default of credit card clients.* Expert Systems with Applications 36(2). Dataset: UCI Machine Learning Repository #350, licence CC BY 4.0. Raw data is not committed to this repo (`data/` is git-ignored). `prepare_csv.py` downloads it.
