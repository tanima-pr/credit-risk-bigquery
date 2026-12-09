-- 03_features.sql
-- Staging -> model-ready feature table, plus a fixed train/test split.
--
-- Design choices (each is a talking point):
--  * sex, marital_status and age_years are carried through for fairness review
--    but are NOT model inputs. They are protected grounds under Canadian human
--    rights law, and a credit model that uses them would not pass review.
--  * The split is a hash of account_id, not RAND(), so every rerun puts the
--    same customer in the same set. Results are reproducible.
--  * Most recent pay status is a category, not a number: the default rate is
--    not monotonic across -2 / -1 / 0 (see docs/data_dictionary.md).
--  * Ratios are clipped so a handful of extreme accounts cannot dominate the fit.

CREATE OR REPLACE TABLE credit_mart.model_features
OPTIONS (description = 'One row per account. Model inputs + target + split. Built by sql/03_features.sql.')
AS
WITH base AS (
  SELECT
    *,
    [pay_status_m1, pay_status_m2, pay_status_m3,
     pay_status_m4, pay_status_m5, pay_status_m6]                     AS pay_hist,
    [bill_amt_m1, bill_amt_m2, bill_amt_m3,
     bill_amt_m4, bill_amt_m5, bill_amt_m6]                           AS bill_hist,
    -- Payment made in month k is set against the statement from month k+1
    -- (the September payment pays the August bill). 5 pairs available.
    [STRUCT(pay_amt_m1 AS paid, bill_amt_m2 AS owed),
     STRUCT(pay_amt_m2 AS paid, bill_amt_m3 AS owed),
     STRUCT(pay_amt_m3 AS paid, bill_amt_m4 AS owed),
     STRUCT(pay_amt_m4 AS paid, bill_amt_m5 AS owed),
     STRUCT(pay_amt_m5 AS paid, bill_amt_m6 AS owed)]                               AS pay_vs_bill
  FROM credit_staging.accounts
)
SELECT
  -- Keys, target, split
  account_id,
  is_default,
  IF(MOD(ABS(FARM_FINGERPRINT(CAST(account_id AS STRING))), 10) < 8, 'train', 'test') AS split,

  -- Fairness-review columns (NOT model inputs)
  sex,
  marital_status,
  age_years,

  -- ===== Model inputs =====
  -- Capacity
  LN(credit_limit_ntd)                                                AS log_credit_limit,
  education,

  -- Delinquency behaviour
  CAST(pay_status_m1 AS STRING)                                       AS pay_status_m1_cat,
  GREATEST(pay_status_m1, pay_status_m2, pay_status_m3,
           pay_status_m4, pay_status_m5, pay_status_m6, 0)            AS max_months_late_6m,
  (SELECT COUNTIF(p >= 1) FROM UNNEST(pay_hist) AS p)                 AS n_months_late_6m,

  -- Utilization (balance / limit), clipped to [-1, 2]
  LEAST(GREATEST(SAFE_DIVIDE(bill_amt_m1, credit_limit_ntd), -1), 2)  AS utilization_m1,
  LEAST(GREATEST(
    (SELECT AVG(SAFE_DIVIDE(b, credit_limit_ntd)) FROM UNNEST(bill_hist) AS b),
    -1), 2)                                                           AS avg_utilization_6m,
  LEAST(GREATEST(
    SAFE_DIVIDE(bill_amt_m1 - bill_amt_m6, credit_limit_ntd),
    -2), 2)                                                           AS utilization_change_6m,

  -- Repayment behaviour: share of the prior bill actually paid, in [0, 1].
  -- Nothing owed (bill <= 0) counts as fully paid.
  (SELECT AVG(IF(x.owed <= 0, 1.0, LEAST(x.paid / x.owed, 1.0)))
   FROM UNNEST(pay_vs_bill) AS x)                                     AS avg_payment_ratio_5m,
  (SELECT COUNTIF(x.paid = 0 AND x.owed > 0) FROM UNNEST(pay_vs_bill) AS x)
                                                                      AS n_months_no_payment_5m
FROM base;

-- Check the split: both sets should be ~80/20 with a similar default rate.
SELECT
  split,
  COUNT(*)                         AS accounts,
  ROUND(AVG(is_default), 4)        AS default_rate
FROM credit_mart.model_features
GROUP BY split
ORDER BY split DESC;
