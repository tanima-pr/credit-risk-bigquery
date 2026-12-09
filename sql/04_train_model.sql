-- 04_train_model.sql
-- Fits a logistic regression probability-of-default (PD) model with BigQuery ML.
--
-- * Trains on the 'train' split only. The 'test' split is never seen here.
-- * data_split_method = 'NO_SPLIT' because we made our own reproducible split.
-- * No class re-weighting: a PD model's output should be a usable probability
--   (avg predicted PD close to the actual default rate). Re-weighting would
--   inflate every score. The cut-off for "decline" is a separate business call.
-- * BigQuery ML standardizes numeric inputs and one-hot encodes STRING inputs
--   (education, pay_status_m1_cat) automatically.
-- * Input columns are listed explicitly so an ID, the split flag, or a
--   protected attribute can never leak into the model by accident.

CREATE OR REPLACE MODEL credit_mart.pd_logreg
OPTIONS (
  model_type         = 'LOGISTIC_REG',
  input_label_cols   = ['is_default'],
  data_split_method  = 'NO_SPLIT',
  l2_reg             = 0.1,
  max_iterations     = 50
) AS
SELECT
  is_default,
  log_credit_limit,
  education,
  pay_status_m1_cat,
  max_months_late_6m,
  n_months_late_6m,
  utilization_m1,
  avg_utilization_6m,
  utilization_change_6m,
  avg_payment_ratio_5m,
  n_months_no_payment_5m
FROM credit_mart.model_features
WHERE split = 'train';

-- Coefficients on the standardized scale, so their sizes can be compared.
-- Positive weight = pushes PD up. Category weights are inside category_weights.
SELECT
  processed_input,
  ROUND(weight, 4) AS weight,
  category_weights
FROM ML.WEIGHTS(MODEL credit_mart.pd_logreg, STRUCT(TRUE AS standardize))
ORDER BY ABS(IFNULL(weight, 0)) DESC;
