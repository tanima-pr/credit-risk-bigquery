-- 02_quality_checks.sql
-- Data quality gate. Writes one row per check to credit_staging.qc_results,
-- then ASSERTs that no ERROR-level check failed. If the ASSERT fires, the run
-- stops here and nothing downstream (features, model) is rebuilt on bad data.
--
-- Severity:
--   ERROR : the data is wrong or the load is broken. Stop the run.
--   WARN  : a known quirk of the source. Record the count, keep going, and
--           compare against last run. A big change is worth asking about.
--
-- `exceptions` = number of rows breaking the rule (or the size of the gap,
-- for count/rate checks). 0 means PASS.

CREATE OR REPLACE TABLE credit_staging.qc_results
OPTIONS (description = 'Output of sql/02_quality_checks.sql. One row per check per run.')
AS
WITH
raw AS (SELECT * FROM credit_raw.uci_credit_card_default),
stg AS (SELECT * FROM credit_staging.accounts),

checks AS (
  -- ---------- Completeness & reconciliation ----------
  SELECT 'QC01' AS check_id, 'raw' AS layer, 'ERROR' AS severity,
         'Raw row count equals the published source count (30,000)' AS rule,
         ABS((SELECT COUNT(*) FROM raw) - 30000) AS exceptions
  UNION ALL
  SELECT 'QC02', 'staging', 'ERROR',
         'Staging row count reconciles to raw (no rows lost or duplicated)',
         ABS((SELECT COUNT(*) FROM stg) - (SELECT COUNT(*) FROM raw))
  UNION ALL
  SELECT 'QC03', 'staging', 'ERROR',
         'No NULLs in any column',
         (SELECT COUNTIF(
             account_id IS NULL OR credit_limit_ntd IS NULL OR sex_code IS NULL
             OR education_code IS NULL OR marital_code IS NULL OR age_years IS NULL
             OR pay_status_m1 IS NULL OR pay_status_m2 IS NULL OR pay_status_m3 IS NULL
             OR pay_status_m4 IS NULL OR pay_status_m5 IS NULL OR pay_status_m6 IS NULL
             OR bill_amt_m1 IS NULL OR bill_amt_m2 IS NULL OR bill_amt_m3 IS NULL
             OR bill_amt_m4 IS NULL OR bill_amt_m5 IS NULL OR bill_amt_m6 IS NULL
             OR pay_amt_m1 IS NULL OR pay_amt_m2 IS NULL OR pay_amt_m3 IS NULL
             OR pay_amt_m4 IS NULL OR pay_amt_m5 IS NULL OR pay_amt_m6 IS NULL
             OR is_default IS NULL)
          FROM stg)

  -- ---------- Uniqueness ----------
  UNION ALL
  SELECT 'QC04', 'staging', 'ERROR',
         'account_id is unique (primary key)',
         (SELECT COUNT(*) - COUNT(DISTINCT account_id) FROM stg)
  UNION ALL
  SELECT 'QC05', 'staging', 'WARN',
         'Rows identical on every field except account_id (possible duplicate customers)',
         (SELECT IFNULL(SUM(n), 0) FROM (
            SELECT COUNT(*) AS n
            FROM stg
            GROUP BY credit_limit_ntd, sex_code, education_code, marital_code, age_years,
                     pay_status_m1, pay_status_m2, pay_status_m3, pay_status_m4, pay_status_m5, pay_status_m6,
                     bill_amt_m1, bill_amt_m2, bill_amt_m3, bill_amt_m4, bill_amt_m5, bill_amt_m6,
                     pay_amt_m1, pay_amt_m2, pay_amt_m3, pay_amt_m4, pay_amt_m5, pay_amt_m6, is_default
            HAVING COUNT(*) > 1))

  -- ---------- Valid values (domain checks) ----------
  UNION ALL
  SELECT 'QC06', 'staging', 'ERROR',
         'Target is_default is 0 or 1',
         (SELECT COUNTIF(is_default NOT IN (0, 1)) FROM stg)
  UNION ALL
  SELECT 'QC07', 'staging', 'ERROR',
         'sex_code in documented set {1, 2}',
         (SELECT COUNTIF(sex_code NOT IN (1, 2)) FROM stg)
  UNION ALL
  SELECT 'QC08', 'staging', 'ERROR',
         'education_code in observed set {0..6}',
         (SELECT COUNTIF(education_code NOT BETWEEN 0 AND 6) FROM stg)
  UNION ALL
  SELECT 'QC09', 'staging', 'WARN',
         'education_code is undocumented or unknown (0, 5, 6) -> mapped to "unknown"',
         (SELECT COUNTIF(education_code IN (0, 5, 6)) FROM stg)
  UNION ALL
  SELECT 'QC10', 'staging', 'ERROR',
         'marital_code in observed set {0..3}',
         (SELECT COUNTIF(marital_code NOT BETWEEN 0 AND 3) FROM stg)
  UNION ALL
  SELECT 'QC11', 'staging', 'WARN',
         'marital_code is undocumented (0) -> mapped to "unknown"',
         (SELECT COUNTIF(marital_code = 0) FROM stg)
  UNION ALL
  SELECT 'QC12', 'staging', 'ERROR',
         'All six pay_status values in valid range {-2..9}',
         (SELECT COUNTIF(
             pay_status_m1 NOT BETWEEN -2 AND 9 OR pay_status_m2 NOT BETWEEN -2 AND 9
             OR pay_status_m3 NOT BETWEEN -2 AND 9 OR pay_status_m4 NOT BETWEEN -2 AND 9
             OR pay_status_m5 NOT BETWEEN -2 AND 9 OR pay_status_m6 NOT BETWEEN -2 AND 9)
          FROM stg)

  -- ---------- Plausible ranges ----------
  UNION ALL
  SELECT 'QC13', 'staging', 'ERROR',
         'age_years between 18 and 100',
         (SELECT COUNTIF(age_years NOT BETWEEN 18 AND 100) FROM stg)
  UNION ALL
  SELECT 'QC14', 'staging', 'ERROR',
         'credit_limit_ntd is positive',
         (SELECT COUNTIF(credit_limit_ntd <= 0) FROM stg)
  UNION ALL
  SELECT 'QC15', 'staging', 'ERROR',
         'pay_amt values are non-negative',
         (SELECT COUNTIF(LEAST(pay_amt_m1, pay_amt_m2, pay_amt_m3,
                               pay_amt_m4, pay_amt_m5, pay_amt_m6) < 0) FROM stg)
  UNION ALL
  SELECT 'QC16', 'staging', 'WARN',
         'Accounts with a negative bill in any month (customer in credit)',
         (SELECT COUNTIF(LEAST(bill_amt_m1, bill_amt_m2, bill_amt_m3,
                               bill_amt_m4, bill_amt_m5, bill_amt_m6) < 0) FROM stg)
  UNION ALL
  SELECT 'QC17', 'staging', 'WARN',
         'Accounts with a bill above the credit limit in any month (over-limit)',
         (SELECT COUNTIF(GREATEST(bill_amt_m1, bill_amt_m2, bill_amt_m3,
                                  bill_amt_m4, bill_amt_m5, bill_amt_m6) > credit_limit_ntd) FROM stg)

  -- ---------- Distribution sanity ----------
  UNION ALL
  SELECT 'QC18', 'staging', 'WARN',
         'Default rate within expected band 15%-30% (gap in basis points if outside)',
         (SELECT CAST(GREATEST(0, 0.15 - AVG(is_default), AVG(is_default) - 0.30) * 10000 AS INT64)
          FROM stg)
)

SELECT
  check_id,
  layer,
  severity,
  rule,
  exceptions,
  (SELECT COUNT(*) FROM stg) AS rows_checked,
  CASE
    WHEN exceptions = 0    THEN 'PASS'
    WHEN severity = 'ERROR' THEN 'FAIL'
    ELSE 'WARN'
  END AS status,
  CURRENT_TIMESTAMP() AS checked_at
FROM checks;

-- Show results in the console.
SELECT * FROM credit_staging.qc_results ORDER BY check_id;

-- Hard stop if any ERROR check failed.
ASSERT (SELECT COUNTIF(status = 'FAIL') FROM credit_staging.qc_results) = 0
  AS 'QC gate failed: at least one ERROR check failed. Run: SELECT * FROM credit_staging.qc_results WHERE status = "FAIL"';
