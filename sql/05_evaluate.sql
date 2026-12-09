-- 05_evaluate.sql
-- Scores the held-out test set and reports the metrics a credit-risk team
-- actually looks at: AUC / Gini, KS, a decile table (rank-ordering and
-- calibration), and a fairness check across groups the model did not see.

-- 5a. Score the test set. pd_score = predicted probability of default.
CREATE OR REPLACE TABLE credit_mart.test_scores
OPTIONS (description = 'Test-split accounts with predicted PD from credit_mart.pd_logreg.')
AS
SELECT
  account_id,
  is_default,
  sex,
  marital_status,
  age_years,
  (SELECT p.prob FROM UNNEST(predicted_is_default_probs) AS p WHERE p.label = 1) AS pd_score
FROM ML.PREDICT(
  MODEL credit_mart.pd_logreg,
  (SELECT * FROM credit_mart.model_features WHERE split = 'test')
);

-- 5b. Headline metrics: AUC, Gini, KS, log loss, calibration in one row.
CREATE OR REPLACE TABLE credit_mart.model_summary AS
WITH
bqml AS (
  SELECT roc_auc, log_loss
  FROM ML.EVALUATE(
    MODEL credit_mart.pd_logreg,
    (SELECT * FROM credit_mart.model_features WHERE split = 'test')
  )
),
cumulative AS (
  -- KS = largest gap between the share of defaulters and the share of
  -- non-defaulters captured as you move down the score ranking.
  SELECT
    SUM(is_default)     OVER w / SUM(is_default)     OVER () AS cum_bad_share,
    SUM(1 - is_default) OVER w / SUM(1 - is_default) OVER () AS cum_good_share
  FROM credit_mart.test_scores
  WINDOW w AS (ORDER BY pd_score DESC, account_id
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
)
SELECT
  (SELECT COUNT(*) FROM credit_mart.test_scores)                       AS test_accounts,
  ROUND((SELECT AVG(is_default) FROM credit_mart.test_scores), 4)      AS actual_default_rate,
  ROUND((SELECT AVG(pd_score)   FROM credit_mart.test_scores), 4)      AS avg_predicted_pd,
  ROUND((SELECT roc_auc  FROM bqml), 4)                                AS auc,
  ROUND(2 * (SELECT roc_auc FROM bqml) - 1, 4)                         AS gini,
  ROUND((SELECT MAX(cum_bad_share - cum_good_share) FROM cumulative), 4) AS ks,
  ROUND((SELECT log_loss FROM bqml), 4)                                AS log_loss,
  CURRENT_TIMESTAMP()                                                  AS evaluated_at;

SELECT * FROM credit_mart.model_summary;

-- 5c. Decile table. Decile 1 = riskiest 10% of scores.
-- Good model: observed default rate falls steadily from decile 1 to 10
-- (rank-ordering), and avg_predicted_pd tracks observed_default_rate (calibration).
CREATE OR REPLACE TABLE credit_mart.score_deciles AS
WITH ranked AS (
  SELECT *, NTILE(10) OVER (ORDER BY pd_score DESC, account_id) AS risk_decile
  FROM credit_mart.test_scores
)
SELECT
  risk_decile,
  COUNT(*)                                   AS accounts,
  SUM(is_default)                            AS defaults,
  ROUND(AVG(is_default), 4)                  AS observed_default_rate,
  ROUND(AVG(pd_score), 4)                    AS avg_predicted_pd,
  ROUND(MIN(pd_score), 4)                    AS min_pd,
  ROUND(MAX(pd_score), 4)                    AS max_pd,
  ROUND(SUM(SUM(is_default)) OVER (ORDER BY risk_decile)
        / SUM(SUM(is_default)) OVER (), 4)   AS cum_share_of_defaults
FROM ranked
GROUP BY risk_decile
ORDER BY risk_decile;

SELECT * FROM credit_mart.score_deciles ORDER BY risk_decile;

-- 5d. Fairness check: the model never saw these columns. Compare, per group,
-- the actual default rate with the average predicted PD. A large gap in one
-- group means the model is systematically over- or under-scoring it.
SELECT
  'sex' AS attribute, sex AS grp, COUNT(*) AS accounts,
  ROUND(AVG(is_default), 4) AS actual_default_rate,
  ROUND(AVG(pd_score), 4)   AS avg_predicted_pd
FROM credit_mart.test_scores GROUP BY sex
UNION ALL
SELECT
  'marital_status', marital_status, COUNT(*),
  ROUND(AVG(is_default), 4), ROUND(AVG(pd_score), 4)
FROM credit_mart.test_scores GROUP BY marital_status
UNION ALL
SELECT
  'age_band',
  CASE WHEN age_years < 30 THEN '21-29' WHEN age_years < 40 THEN '30-39'
       WHEN age_years < 50 THEN '40-49' ELSE '50+' END,
  COUNT(*), ROUND(AVG(is_default), 4), ROUND(AVG(pd_score), 4)
FROM credit_mart.test_scores GROUP BY 2
ORDER BY attribute, grp;
