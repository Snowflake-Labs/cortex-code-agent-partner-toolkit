-- Copyright 2026 Snowflake Inc.
-- SPDX-License-Identifier: Apache-2.0
--
-- Licensed under the Apache License, Version 2.0 (the "License");
-- you may not use this file except in compliance with the License.
-- You may obtain a copy of the License at
--
--     http://www.apache.org/licenses/LICENSE-2.0
--
-- Unless required by applicable law or agreed to in writing, software
-- distributed under the License is distributed on an "AS IS" BASIS,
-- WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
-- See the License for the specific language governing permissions and
-- limitations under the License.

-- =============================================================================
-- Consumer Setup: Generate synthetic loan/bond portfolio data
-- Run this BEFORE installing the FSI app, or after in a separate database
-- =============================================================================

CREATE DATABASE IF NOT EXISTS CONSUMER_PORTFOLIO_DB;
CREATE SCHEMA IF NOT EXISTS CONSUMER_PORTFOLIO_DB.RISK;

-- =============================================================================
-- Positions: 200 loan/bond positions across sectors and instrument types
-- =============================================================================
CREATE OR REPLACE TABLE CONSUMER_PORTFOLIO_DB.RISK.POSITIONS AS
WITH cte AS (
  SELECT
    'POS-' || LPAD(SEQ4()::VARCHAR, 4, '0') AS POSITION_ID,
    CASE MOD(SEQ4(), 6)
      WHEN 0 THEN 'Bond' WHEN 1 THEN 'Loan' WHEN 2 THEN 'MBS'
      WHEN 3 THEN 'CDS'  WHEN 4 THEN 'Treasury' ELSE 'Municipal'
    END AS INSTRUMENT_TYPE,
    CASE MOD(SEQ4(), 8)
      WHEN 0 THEN 'Financial'  WHEN 1 THEN 'Energy'     WHEN 2 THEN 'Real Estate'
      WHEN 3 THEN 'Technology' WHEN 4 THEN 'Healthcare'  WHEN 5 THEN 'Consumer'
      WHEN 6 THEN 'Industrial' ELSE 'Government'
    END AS SECTOR,
    CASE MOD(SEQ4(), 20)
      WHEN 0  THEN 'JPMorgan Chase & Co'     WHEN 1  THEN 'ExxonMobil Corp'
      WHEN 2  THEN 'Simon Property Group'     WHEN 3  THEN 'Microsoft Corp'
      WHEN 4  THEN 'Pfizer Inc'               WHEN 5  THEN 'Walmart Inc'
      WHEN 6  THEN 'Caterpillar Inc'          WHEN 7  THEN 'US Treasury'
      WHEN 8  THEN 'Goldman Sachs Group'      WHEN 9  THEN 'Chevron Corp'
      WHEN 10 THEN 'Brookfield Asset Mgmt'    WHEN 11 THEN 'Apple Inc'
      WHEN 12 THEN 'Johnson & Johnson'        WHEN 13 THEN 'Amazon.com Inc'
      WHEN 14 THEN 'General Electric'         WHEN 15 THEN 'State of California'
      WHEN 16 THEN 'Bank of America'          WHEN 17 THEN 'ConocoPhillips'
      WHEN 18 THEN 'Vornado Realty Trust'     ELSE 'Alphabet Inc'
    END AS ISSUER_NAME,
    CASE
      WHEN MOD(SEQ4(), 8) = 7 THEN 'AAA'  -- Government
      WHEN MOD(SEQ4(), 50) < 3  THEN 'AAA'
      WHEN MOD(SEQ4(), 50) < 8  THEN 'AA'
      WHEN MOD(SEQ4(), 50) < 18 THEN 'A'
      WHEN MOD(SEQ4(), 50) < 30 THEN 'BBB'
      WHEN MOD(SEQ4(), 50) < 38 THEN 'BB'
      WHEN MOD(SEQ4(), 50) < 45 THEN 'B'
      ELSE 'CCC'
    END AS CREDIT_RATING,
    ROUND(UNIFORM(500000, 50000000, RANDOM()), -3) AS NOTIONAL_VALUE,
    NULL AS MARKET_VALUE,
    ROUND(UNIFORM(150, 850, RANDOM()) / 100.0, 3) AS COUPON_RATE,
    DATEADD('year', UNIFORM(1, 15, RANDOM()), CURRENT_DATE()) AS MATURITY_DATE,
    ROUND(UNIFORM(5, 120, RANDOM()) / 10.0, 2) AS MODIFIED_DURATION,
    CASE MOD(SEQ4(), 5)
      WHEN 0 THEN 'Real Property' WHEN 1 THEN 'Securities'
      WHEN 2 THEN 'Cash'          WHEN 3 THEN 'Unsecured'
      ELSE 'Equipment'
    END AS COLLATERAL_TYPE,
    NULL AS COLLATERAL_VALUE,
    NULL AS LTV_RATIO
  FROM TABLE(GENERATOR(ROWCOUNT => 200))
)
SELECT * FROM cte;

-- Compute derived columns
UPDATE CONSUMER_PORTFOLIO_DB.RISK.POSITIONS SET
    MARKET_VALUE = ROUND(NOTIONAL_VALUE * UNIFORM(85, 110, RANDOM()) / 100.0, 2),
    COLLATERAL_VALUE = CASE
        WHEN COLLATERAL_TYPE = 'Unsecured' THEN 0
        ELSE ROUND(NOTIONAL_VALUE * UNIFORM(60, 120, RANDOM()) / 100.0, 2)
    END;

UPDATE CONSUMER_PORTFOLIO_DB.RISK.POSITIONS SET
    LTV_RATIO = CASE
        WHEN COLLATERAL_VALUE > 0 THEN ROUND(NOTIONAL_VALUE / COLLATERAL_VALUE, 2)
        ELSE NULL
    END;

-- =============================================================================
-- Counterparties: 50 counterparties with exposure limits
-- =============================================================================
CREATE OR REPLACE TABLE CONSUMER_PORTFOLIO_DB.RISK.COUNTERPARTIES AS
WITH cte AS (
  SELECT
    'CP-' || LPAD(SEQ4()::VARCHAR, 3, '0') AS COUNTERPARTY_ID,
    CASE MOD(SEQ4(), 25)
      WHEN 0  THEN 'JPMorgan Chase & Co'     WHEN 1  THEN 'ExxonMobil Corp'
      WHEN 2  THEN 'Simon Property Group'     WHEN 3  THEN 'Microsoft Corp'
      WHEN 4  THEN 'Pfizer Inc'               WHEN 5  THEN 'Walmart Inc'
      WHEN 6  THEN 'Caterpillar Inc'          WHEN 7  THEN 'US Treasury'
      WHEN 8  THEN 'Goldman Sachs Group'      WHEN 9  THEN 'Chevron Corp'
      WHEN 10 THEN 'Brookfield Asset Mgmt'    WHEN 11 THEN 'Apple Inc'
      WHEN 12 THEN 'Johnson & Johnson'        WHEN 13 THEN 'Amazon.com Inc'
      WHEN 14 THEN 'General Electric'         WHEN 15 THEN 'State of California'
      WHEN 16 THEN 'Bank of America'          WHEN 17 THEN 'ConocoPhillips'
      WHEN 18 THEN 'Vornado Realty Trust'     WHEN 19 THEN 'Alphabet Inc'
      WHEN 20 THEN 'Citigroup Inc'            WHEN 21 THEN 'BP plc'
      WHEN 22 THEN 'Prologis Inc'             WHEN 23 THEN 'Tesla Inc'
      ELSE 'UnitedHealth Group'
    END AS NAME,
    CASE MOD(SEQ4(), 8)
      WHEN 0 THEN 'Financial'  WHEN 1 THEN 'Energy'     WHEN 2 THEN 'Real Estate'
      WHEN 3 THEN 'Technology' WHEN 4 THEN 'Healthcare'  WHEN 5 THEN 'Consumer'
      WHEN 6 THEN 'Industrial' ELSE 'Government'
    END AS SECTOR,
    CASE MOD(SEQ4(), 8)
      WHEN 0 THEN 'United States' WHEN 1 THEN 'United Kingdom' WHEN 2 THEN 'United States'
      WHEN 3 THEN 'United States' WHEN 4 THEN 'Switzerland'    WHEN 5 THEN 'United States'
      WHEN 6 THEN 'Germany'       ELSE 'United States'
    END AS COUNTRY,
    CASE
      WHEN MOD(SEQ4(), 50) < 5  THEN 'AAA'
      WHEN MOD(SEQ4(), 50) < 15 THEN 'AA'
      WHEN MOD(SEQ4(), 50) < 25 THEN 'A'
      WHEN MOD(SEQ4(), 50) < 35 THEN 'BBB'
      WHEN MOD(SEQ4(), 50) < 42 THEN 'BB'
      ELSE 'B'
    END AS INTERNAL_RATING,
    ROUND(UNIFORM(10000000, 200000000, RANDOM()), -5) AS EXPOSURE_LIMIT,
    ROUND(UNIFORM(5000000, 180000000, RANDOM()), -3) AS CURRENT_EXPOSURE,
    DATEADD('day', -UNIFORM(30, 365, RANDOM()), CURRENT_DATE()) AS LAST_REVIEW_DATE
  FROM TABLE(GENERATOR(ROWCOUNT => 50))
)
SELECT * FROM cte;

-- =============================================================================
-- Risk Limits: 15 segment-level risk limits
-- =============================================================================
CREATE OR REPLACE TABLE CONSUMER_PORTFOLIO_DB.RISK.RISK_LIMITS AS
SELECT column1 AS LIMIT_ID, column2 AS SEGMENT_TYPE, column3 AS SEGMENT_VALUE,
       column4 AS MAX_EXPOSURE, column5 AS MAX_LOSS_PCT, column6 AS MAX_VAR_95,
       column7 AS MAX_VAR_99, column8 AS REGULATORY_CAPITAL_FLOOR_PCT,
       column9 AS APPROVED_BY, column10 AS EFFECTIVE_DATE
FROM VALUES
    ('RL-001', 'sector',          'Financial',      500000000, 8.0,  35000000, 50000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-002', 'sector',          'Energy',         300000000, 10.0, 25000000, 40000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-003', 'sector',          'Real Estate',    400000000, 12.0, 40000000, 60000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-004', 'sector',          'Technology',     350000000, 7.0,  20000000, 35000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-005', 'sector',          'Healthcare',     250000000, 6.0,  12000000, 20000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-006', 'sector',          'Consumer',       200000000, 8.0,  15000000, 25000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-007', 'sector',          'Industrial',     200000000, 7.0,  12000000, 20000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-008', 'instrument_type', 'MBS',            300000000, 15.0, 35000000, 55000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-009', 'instrument_type', 'CDS',            200000000, 20.0, 30000000, 50000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-010', 'rating',          'BB',             250000000, 12.0, 25000000, 40000000, 10.5, 'Board', '2025-01-15'::DATE),
    ('RL-011', 'rating',          'B',              150000000, 18.0, 20000000, 35000000, 10.5, 'Board', '2025-01-15'::DATE),
    ('RL-012', 'rating',          'CCC',            50000000,  25.0, 10000000, 20000000, 10.5, 'Board', '2025-01-15'::DATE),
    ('RL-013', 'total',           'Portfolio',      2500000000,10.0, 150000000,250000000,10.5, 'Board', '2025-01-15'::DATE),
    ('RL-014', 'instrument_type', 'Loan',           600000000, 10.0, 45000000, 70000000, 10.5, 'CRO',  '2025-01-15'::DATE),
    ('RL-015', 'instrument_type', 'Bond',           800000000, 8.0,  50000000, 75000000, 10.5, 'CRO',  '2025-01-15'::DATE);

-- =============================================================================
-- Grant access to the FSI app (consumer runs these after installing)
-- =============================================================================
-- GRANT USAGE ON DATABASE CONSUMER_PORTFOLIO_DB TO APPLICATION FSI_STRESS_TEST_APP;
-- GRANT USAGE ON SCHEMA CONSUMER_PORTFOLIO_DB.RISK TO APPLICATION FSI_STRESS_TEST_APP;
-- GRANT SELECT ON ALL TABLES IN SCHEMA CONSUMER_PORTFOLIO_DB.RISK TO APPLICATION FSI_STRESS_TEST_APP;
-- GRANT CALLER USAGE ON WAREHOUSE COMPUTE_WH TO APPLICATION FSI_STRESS_TEST_APP;

SELECT 'Consumer portfolio created: '
  || (SELECT COUNT(*) FROM CONSUMER_PORTFOLIO_DB.RISK.POSITIONS) || ' positions, '
  || (SELECT COUNT(*) FROM CONSUMER_PORTFOLIO_DB.RISK.COUNTERPARTIES) || ' counterparties, '
  || (SELECT COUNT(*) FROM CONSUMER_PORTFOLIO_DB.RISK.RISK_LIMITS) || ' risk limits'
  AS setup_status;
