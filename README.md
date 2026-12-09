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

Run in the BigQuery sandbox on 2026-12-09. All ERROR-level QC checks passed (the ASSERT gate did not fire).

### Model performance (held-out test set)

| Metric | Value |
|---|---|
| Test accounts | 6,092 |
| Actual default rate | 21.6% |
| Avg predicted PD | 23.1% |
| AUC | 0.765 |
| Gini | 0.530 |
| KS | 0.414 |
| Log loss | 0.435 |

### Fairness check (step 5d)

The model never saw these attributes. *Over-prediction* = avg predicted PD − actual default rate.

| Attribute | Group | Accounts | Actual default rate | Avg predicted PD | Over-prediction |
|---|---|---|---|---|---|
| sex | male | 2,423 | 24.1% | 24.2% | +0.1 pts |
| sex | female | 3,669 | 19.9% | 22.3% | +2.4 pts |
| marital_status | married | 2,711 | 22.5% | 22.6% | +0.1 pts |
| marital_status | single | 3,304 | 20.9% | 23.4% | +2.5 pts |
| marital_status | other | 68 | 23.5% | 26.2% | +2.7 pts |
| age_band | 21–29 | 1,997 | 24.0% | 25.3% | +1.3 pts |
| age_band | 30–39 | 2,259 | 19.4% | 21.5% | +2.1 pts |
| age_band | 40–49 | 1,292 | 21.4% | 22.3% | +0.8 pts |
| age_band | 50+ | 544 | 22.2% | 23.5% | +1.2 pts |

(9 accounts with `unknown` marital status are left out: too few to read anything into.)

### Findings

- **The model ranks risk well.** AUC 0.765 and KS 0.41, measured on 6,092 accounts the model never saw during training.
- **It slightly overstates risk overall.** It predicts 23.1% against an actual 21.6%. Part of the gap is the split: the test set's default rate (21.6%) is a little below the training set's (about 22.3%). Overstating is the safer direction for a lender to be wrong, but the scores should be recalibrated before being used as probabilities.
- **Leaving protected attributes out didn't make the outcomes even.** Sex and marital status were not model inputs. Even so, the model overstates risk for women (+2.4 pts) and single customers (+2.5 pts) far more than for men (+0.1) and married customers (+0.1). Some of the remaining features must be partly standing in for those attributes. This is one test set of about 6,000 accounts, so it calls for a closer look rather than a firm conclusion. The next step would be to check which features differ most between these groups.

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
