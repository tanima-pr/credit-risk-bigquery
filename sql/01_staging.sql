-- 01_staging.sql
-- Raw -> staging: rename to readable snake_case, decode coded fields, keep the
-- original codes alongside the labels so nothing is lost.
--
-- Month suffixes: m1 = Sep 2005 (most recent) ... m6 = Apr 2005 (oldest).
-- The source calls the Sep repayment status PAY_0 but the Sep bill BILL_AMT1;
-- here both are m1 so the months line up.
-- Full column definitions: docs/data_dictionary.md

CREATE OR REPLACE TABLE credit_staging.accounts
OPTIONS (description = 'One row per credit card account. Grain: account_id. See docs/data_dictionary.md.')
AS
SELECT
  ID                                   AS account_id,
  LIMIT_BAL                            AS credit_limit_ntd,

  -- Demographics (kept for fairness review; NOT used as model inputs)
  SEX                                  AS sex_code,
  CASE SEX WHEN 1 THEN 'male' WHEN 2 THEN 'female' ELSE 'unknown' END AS sex,
  EDUCATION                            AS education_code,
  CASE EDUCATION
    WHEN 1 THEN 'graduate_school'
    WHEN 2 THEN 'university'
    WHEN 3 THEN 'high_school'
    WHEN 4 THEN 'other'
    ELSE 'unknown'                     -- 0, 5, 6: undocumented / unknown in source
  END                                  AS education,
  MARRIAGE                             AS marital_code,
  CASE MARRIAGE
    WHEN 1 THEN 'married'
    WHEN 2 THEN 'single'
    WHEN 3 THEN 'other'
    ELSE 'unknown'                     -- 0: undocumented in source
  END                                  AS marital_status,
  AGE                                  AS age_years,

  -- Repayment status by month (-2, -1, 0 = no delay; 1..9 = months behind)
  PAY_0                                AS pay_status_m1,
  PAY_2                                AS pay_status_m2,
  PAY_3                                AS pay_status_m3,
  PAY_4                                AS pay_status_m4,
  PAY_5                                AS pay_status_m5,
  PAY_6                                AS pay_status_m6,

  -- Statement balance by month (NT$; negative = customer in credit)
  BILL_AMT1                            AS bill_amt_m1,
  BILL_AMT2                            AS bill_amt_m2,
  BILL_AMT3                            AS bill_amt_m3,
  BILL_AMT4                            AS bill_amt_m4,
  BILL_AMT5                            AS bill_amt_m5,
  BILL_AMT6                            AS bill_amt_m6,

  -- Amount paid by month (NT$)
  PAY_AMT1                             AS pay_amt_m1,
  PAY_AMT2                             AS pay_amt_m2,
  PAY_AMT3                             AS pay_amt_m3,
  PAY_AMT4                             AS pay_amt_m4,
  PAY_AMT5                             AS pay_amt_m5,
  PAY_AMT6                             AS pay_amt_m6,

  -- Target
  default_payment_next_month           AS is_default,

  CURRENT_TIMESTAMP()                  AS _staged_at
FROM credit_raw.uci_credit_card_default;
