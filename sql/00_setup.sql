-- 00_setup.sql
-- Creates the three layers of the project. Run once.
--   credit_raw     : the source file exactly as received (never edited)
--   credit_staging : typed, renamed, decoded copy of raw + QC results
--   credit_mart    : model-ready features, the model, and its evaluation
--
-- BigQuery sandbox note: tables in the sandbox expire after 60 days.
-- Keep this repo on GitHub so the whole thing can be rebuilt in minutes.

CREATE SCHEMA IF NOT EXISTS credit_raw
  OPTIONS (location = 'US', description = 'Source data as received. Do not modify.');

CREATE SCHEMA IF NOT EXISTS credit_staging
  OPTIONS (location = 'US', description = 'Cleaned, renamed, decoded data and QC results.');

CREATE SCHEMA IF NOT EXISTS credit_mart
  OPTIONS (location = 'US', description = 'Model features, PD model, and evaluation tables.');
