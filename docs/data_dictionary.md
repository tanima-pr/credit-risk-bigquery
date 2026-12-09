# Data Dictionary: Credit Card Default (Taiwan, 2005)

| | |
|---|---|
| **Source** | Yeh, I-C. (2009). *Default of Credit Card Clients*. UCI Machine Learning Repository, dataset 350. Licence CC BY 4.0. |
| **Population** | 30,000 credit card holders at a Taiwanese bank |
| **Observation window** | April–September 2005 (6 monthly statements) |
| **Outcome window** | October 2005 ("default payment next month") |
| **Currency** | New Taiwan dollars (NT$) |
| **Grain** | One row per account. `account_id` is the primary key. |
| **Refresh** | Static. In a production setting this would be the monthly snapshot. |

## Tables

| Table | Layer | Built by | Purpose |
|---|---|---|---|
| `credit_raw.uci_credit_card_default` | raw | console upload / `bq load` | Source file exactly as received. Never edited. |
| `credit_staging.accounts` | staging | `sql/01_staging.sql` | Renamed, decoded, month-aligned copy of raw. |
| `credit_staging.qc_results` | staging | `sql/02_quality_checks.sql` | One row per data quality check. |
| `credit_mart.model_features` | mart | `sql/03_features.sql` | Model inputs, target, train/test flag. |
| `credit_mart.pd_logreg` | mart | `sql/04_train_model.sql` | BigQuery ML logistic regression (PD model). |
| `credit_mart.test_scores` | mart | `sql/05_evaluate.sql` | Predicted PD for each test account. |
| `credit_mart.model_summary` | mart | `sql/05_evaluate.sql` | AUC, Gini, KS, log loss, calibration. |
| `credit_mart.score_deciles` | mart | `sql/05_evaluate.sql` | Decile table for rank-ordering and calibration. |

---

## `credit_staging.accounts`

Month suffixes: **m1 = Sep 2005** (most recent), m2 = Aug, m3 = Jul, m4 = Jun, m5 = May, **m6 = Apr 2005**.

### Identifiers and target

| Column | Source column | Type | Description | Valid values | QC |
|---|---|---|---|---|---|
| `account_id` | `ID` | INT64 | Account identifier. Primary key. | 1–30,000, unique | QC03, QC04 |
| `is_default` | `default payment next month` | INT64 | **Target.** 1 = client defaulted on the October 2005 payment. | 0, 1 | QC06, QC18 |

**Target definition.** "Default" here means a missed payment in the month after the observation window. That is a short-horizon delinquency flag, not the 90-days-past-due / 12-month definition common in regulatory PD models. Overall rate: **22.12%** (6,636 of 30,000).

### Account

| Column | Source column | Type | Description | Valid values | QC |
|---|---|---|---|---|---|
| `credit_limit_ntd` | `LIMIT_BAL` | INT64 | Credit limit, covering the individual and any supplementary cards. NT$. | > 0. Observed 10,000–1,000,000 | QC14 |

### Demographics (fairness review only, not model inputs)

| Column | Source column | Type | Description | Valid values | QC |
|---|---|---|---|---|---|
| `sex_code` | `SEX` | INT64 | Source code. | 1, 2 | QC07 |
| `sex` | derived | STRING | 1 → `male`, 2 → `female`. | male, female | |
| `education_code` | `EDUCATION` | INT64 | Source code. | 0–6 observed | QC08, QC09 |
| `education` | derived | STRING | 1 → `graduate_school`, 2 → `university`, 3 → `high_school`, 4 → `other`, 0/5/6 → `unknown`. | see left | |
| `marital_code` | `MARRIAGE` | INT64 | Source code. | 0–3 observed | QC10, QC11 |
| `marital_status` | derived | STRING | 1 → `married`, 2 → `single`, 3 → `other`, 0 → `unknown`. | see left | |
| `age_years` | `AGE` | INT64 | Age in years. | 18–100. Observed 21–79 | QC13 |

`education` **is** a model input. `sex`, `marital_status` and `age_years` are **not**: they are protected grounds under the *Canadian Human Rights Act*, so they're used only to check the model's results by group (`sql/05_evaluate.sql`, step 5d).

### Repayment status: `pay_status_m1` … `pay_status_m6`

| Column | Source column | Month |
|---|---|---|
| `pay_status_m1` | `PAY_0` | Sep 2005 |
| `pay_status_m2` | `PAY_2` | Aug 2005 |
| `pay_status_m3` | `PAY_3` | Jul 2005 |
| `pay_status_m4` | `PAY_4` | Jun 2005 |
| `pay_status_m5` | `PAY_5` | May 2005 |
| `pay_status_m6` | `PAY_6` | Apr 2005 |

INT64. QC12 (range −2 to 9).

| Code | Meaning | Documented? |
|---|---|---|
| −2 | No balance to pay / card not used | **No**, widely used interpretation |
| −1 | Paid in full ("pay duly") | Yes |
| 0 | Paid the minimum, revolving the rest | **No**, widely used interpretation |
| 1 … 8 | Payment delayed 1 … 8 months | Yes |
| 9 | Delayed 9+ months | Yes (not observed) |

Default rate by `pay_status_m1` (full dataset):

| Code | −2 | −1 | 0 | 1 | 2 | 3+ |
|---|---|---|---|---|---|---|
| Accounts | 2,759 | 5,686 | 14,737 | 3,688 | 2,667 | 463 |
| Default rate | 13.2% | 16.8% | **12.8%** | 33.9% | 69.1% | 71.9% |

The rate is **not monotonic** in −2 / −1 / 0, which is why the most recent status goes into the model as a category instead of a number.

### Statement balance: `bill_amt_m1` … `bill_amt_m6`

| Column | Source column | Month |
|---|---|---|
| `bill_amt_m1` … `bill_amt_m6` | `BILL_AMT1` … `BILL_AMT6` | Sep … Apr 2005 |

INT64, NT$. Amount on the monthly statement. **Can be negative** (customer overpaid and is in credit). Can exceed `credit_limit_ntd` (over-limit). QC16, QC17.

### Payment amount: `pay_amt_m1` … `pay_amt_m6`

| Column | Source column | Month |
|---|---|---|
| `pay_amt_m1` … `pay_amt_m6` | `PAY_AMT1` … `PAY_AMT6` | Sep … Apr 2005 |

INT64, NT$, ≥ 0. Amount the customer paid during that month. **Timing:** the payment in month *k* settles the statement from month *k+1* (the September payment pays the August bill). QC15.

### Audit

| Column | Type | Description |
|---|---|---|
| `_staged_at` | TIMESTAMP | When `01_staging.sql` built the row. |

---

## Known data issues

Counts are from the full 30,000 rows. Each one has a WARN check, so a later load with a very different count stands out.

| # | Issue | Rows | Handling | Check |
|---|---|---|---|---|
| 1 | `EDUCATION` codes 0, 5, 6 are undocumented / "unknown" (0: 14, 5: 280, 6: 51) | 345 | Mapped to `unknown` | QC09 |
| 2 | `MARRIAGE` code 0 is undocumented | 54 | Mapped to `unknown` | QC11 |
| 3 | `PAY_*` codes −2 and 0 are undocumented | many | Interpreted as above, kept as categories | n/a |
| 4 | Source names the Sep status `PAY_0`, but the Sep bill is `BILL_AMT1`, and there's no `PAY_1` | n/a | Renamed to aligned `_m1`…`_m6` suffixes | n/a |
| 5 | Code `1` (1 month late) appears 3,688 times in Sep but only 0–28 times in each earlier month. Suggests the coding of earlier months differs. | n/a | Noted. Earlier months are only used through the "≥ 1 month late" flags. | n/a |
| 6 | Negative statement balance in at least one month | 1,930 | Kept (legitimate credit balance). Utilization clipped at −1. | QC16 |
| 7 | Statement balance above the credit limit in at least one month | 3,931 | Kept (over-limit is a real risk signal). Utilization clipped at 2. | QC17 |
| 8 | Rows identical on every field except `ID` | 70 (35 pairs) | Kept. Could be distinct customers with the same profile. Can't tell without more data. | QC05 |
| 9 | All six bills are 0 (inactive account) | 866 | Kept. Payment ratio treats "nothing owed" as fully paid. | n/a |

---

## `credit_mart.model_features`

| Column | Model input? | Type | Derivation |
|---|---|---|---|
| `account_id` | No | INT64 | Key |
| `is_default` | **Label** | INT64 | From staging |
| `split` | No | STRING | `train` if `MOD(ABS(FARM_FINGERPRINT(account_id)), 10) < 8`, else `test`. About 80/20, the same on every run. |
| `sex`, `marital_status`, `age_years` | No | | Carried through for the fairness check only |
| `log_credit_limit` | Yes | FLOAT64 | `LN(credit_limit_ntd)`. Log because limits are right-skewed. |
| `education` | Yes | STRING | From staging (one-hot encoded by BigQuery ML) |
| `pay_status_m1_cat` | Yes | STRING | `pay_status_m1` cast to text, so each code gets its own weight |
| `max_months_late_6m` | Yes | INT64 | Worst delay over 6 months, floored at 0 |
| `n_months_late_6m` | Yes | INT64 | Months (of 6) with status ≥ 1 |
| `utilization_m1` | Yes | FLOAT64 | `bill_amt_m1 / credit_limit_ntd`, clipped to [−1, 2] |
| `avg_utilization_6m` | Yes | FLOAT64 | Mean of monthly utilization, clipped to [−1, 2] |
| `utilization_change_6m` | Yes | FLOAT64 | `(bill_amt_m1 − bill_amt_m6) / credit_limit_ntd`, clipped to [−2, 2]. Positive = balance growing. |
| `avg_payment_ratio_5m` | Yes | FLOAT64 | Mean over 5 months of `pay_amt_mk / bill_amt_m(k+1)`, capped at 1. A bill ≤ 0 counts as 1 (nothing owed). |
| `n_months_no_payment_5m` | Yes | INT64 | Months (of 5) where a balance was owed and nothing was paid |
