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
-- FSI Portfolio Stress Testing Agent — Native App Setup Script
-- Provider ships: market scenarios, credit ratings, Basel III regulatory docs
-- Consumer grants: loan/bond portfolio, counterparties, risk limits
-- Agent uses code_toolset_all: SQL + Python + Read + Web — no custom skills
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS CORE;
CREATE APPLICATION ROLE IF NOT EXISTS APP_USER;
GRANT USAGE ON SCHEMA CORE TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- Read-only SQL Executor (owner's rights — accesses consumer-granted tables)
-- Guard: a single statement starting with SELECT / WITH / SHOW / DESCRIBE / DESC.
-- Multi-statement input (any ';' other than trailing, or the ->> pipe operator) and
-- anything else is rejected (fail-closed: leading comments or ';' inside string
-- literals are also rejected). SELECT/WITH input is executed wrapped in
-- SELECT * FROM (...) so it can only run as a query. Results are capped at 1,000 rows.
-- =============================================================================
CREATE OR REPLACE PROCEDURE CORE.EXECUTE_STRESS_QUERY(SQL_QUERY VARCHAR)
RETURNS VARCHAR
LANGUAGE SQL
AS $$
DECLARE
    stmt VARCHAR;
    first_kw VARCHAR;
BEGIN
    stmt := REGEXP_REPLACE(TRIM(NVL(:SQL_QUERY, '')), '[;\\s]+$', '');
    first_kw := UPPER(REGEXP_SUBSTR(:stmt, '^[A-Za-z]+'));
    IF (:stmt = '' OR CONTAINS(:stmt, ';') OR CONTAINS(:stmt, '->>')
        OR :first_kw IS NULL
        OR :first_kw NOT IN ('SELECT', 'WITH', 'SHOW', 'DESCRIBE', 'DESC')) THEN
        RETURN '{"error": "Rejected: only a single read-only SELECT, WITH, SHOW or DESCRIBE statement is allowed."}';
    END IF;
    IF (:first_kw IN ('SELECT', 'WITH')) THEN
        stmt := 'SELECT * FROM (' || :stmt || '\n) LIMIT 1000';
    END IF;
    -- Use the block-local SQLID rather than session-level LAST_QUERY_ID(), which can
    -- return NULL when the agent issues concurrent tool calls.
    LET rs RESULTSET := (EXECUTE IMMEDIATE :stmt);
    LET qid VARCHAR := SQLID;
    LET res VARCHAR;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*))::VARCHAR INTO :res
    FROM (SELECT * FROM TABLE(RESULT_SCAN(:qid)) LIMIT 1000);
    RETURN NVL(:res, '[]');
END;
$$;

GRANT USAGE ON PROCEDURE CORE.EXECUTE_STRESS_QUERY(VARCHAR) TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- Provider Data: Historical Market Stress Scenarios
-- =============================================================================
CREATE OR REPLACE TABLE CORE.MARKET_SCENARIOS (
    SCENARIO_ID NUMBER AUTOINCREMENT,
    SCENARIO_NAME VARCHAR,
    DESCRIPTION VARCHAR,
    YEAR_REFERENCE NUMBER,
    EQUITY_SHOCK_PCT FLOAT,
    BOND_SPREAD_SHOCK_BPS FLOAT,
    REAL_ESTATE_SHOCK_PCT FLOAT,
    COMMODITY_SHOCK_PCT FLOAT,
    INTEREST_RATE_SHOCK_BPS FLOAT,
    DEFAULT_RATE_MULTIPLIER FLOAT,
    RECOVERY_RATE_HAIRCUT_PCT FLOAT,
    GDP_SHOCK_PCT FLOAT,
    UNEMPLOYMENT_SHOCK_PCT FLOAT,
    DURATION_MONTHS NUMBER,
    SEVERITY VARCHAR
);

INSERT INTO CORE.MARKET_SCENARIOS
    (SCENARIO_NAME, DESCRIPTION, YEAR_REFERENCE,
     EQUITY_SHOCK_PCT, BOND_SPREAD_SHOCK_BPS, REAL_ESTATE_SHOCK_PCT, COMMODITY_SHOCK_PCT,
     INTEREST_RATE_SHOCK_BPS, DEFAULT_RATE_MULTIPLIER, RECOVERY_RATE_HAIRCUT_PCT,
     GDP_SHOCK_PCT, UNEMPLOYMENT_SHOCK_PCT, DURATION_MONTHS, SEVERITY)
SELECT column1, column2, column3, column4, column5, column6, column7, column8, column9, column10, column11, column12, column13, column14
FROM VALUES
    ('2008 Housing Crisis',
     'Subprime mortgage collapse triggering global financial crisis. Severe real estate and credit losses, bank failures, liquidity freeze.',
     2008, -55.0, 600, -33.0, -35.0, -400, 4.5, 25.0, -4.3, 5.0, 18, 'SEVERE'),
    ('COVID-19 Crash',
     'Pandemic-driven market shock with rapid V-shaped equity recovery but prolonged credit stress in hospitality, retail, and travel sectors.',
     2020, -34.0, 350, -8.0, -30.0, -150, 2.8, 15.0, -3.5, 10.0, 6, 'SEVERE'),
    ('Rate Shock +300bp',
     'Aggressive monetary tightening cycle. Central bank raises rates 300bp in 12 months. Duration-sensitive assets hit hardest.',
     2022, -20.0, 200, -15.0, -10.0, 300, 2.0, 10.0, -1.5, 2.0, 12, 'MODERATE'),
    ('2013 Taper Tantrum',
     'Fed signals tapering of QE. Emerging market bonds sell off, treasury yields spike 130bp. Short duration stress.',
     2013, -6.0, 130, -3.0, -5.0, 130, 1.3, 5.0, -0.5, 0.5, 4, 'MILD'),
    ('1997 Asian Financial Crisis',
     'Currency collapses across Southeast Asia. Contagion to EM debt and equities. Flight to quality in US treasuries.',
     1997, -15.0, 400, -10.0, -20.0, -100, 3.0, 20.0, -2.0, 3.0, 12, 'MODERATE'),
    ('2000 Dot-com Bust',
     'Technology bubble burst. Equity-heavy portfolios decimated. Credit spreads widen as corporate defaults rise.',
     2000, -49.0, 250, -5.0, -15.0, 50, 2.2, 12.0, -0.3, 2.0, 30, 'SEVERE'),
    ('Stagflation Scenario',
     'Hypothetical: persistent high inflation with economic stagnation. Rates rise, equities fall, real assets mixed.',
     2025, -25.0, 300, 5.0, 20.0, 250, 2.5, 15.0, -2.0, 4.0, 24, 'SEVERE'),
    ('Sovereign Debt Crisis',
     'European-style sovereign debt contagion. Government bond spreads blow out, bank exposure triggers credit cascade.',
     2011, -22.0, 500, -12.0, -8.0, 100, 3.5, 22.0, -3.0, 4.5, 18, 'SEVERE'),
    ('EM Currency Crisis',
     'Emerging market currencies collapse 30-50%. USD-denominated EM debt defaults spike. US treasuries rally as safe haven.',
     2018, -12.0, 450, -8.0, -25.0, -50, 3.2, 18.0, -1.0, 2.0, 12, 'MODERATE'),
    ('Cyber-Systemic Event',
     'Hypothetical: major financial infrastructure cyberattack. Settlement failures, liquidity freeze, operational risk losses.',
     2025, -15.0, 350, -5.0, 10.0, 0, 2.0, 10.0, -2.5, 1.5, 3, 'SEVERE');

GRANT SELECT ON TABLE CORE.MARKET_SCENARIOS TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- Provider Data: Credit Rating Transition Matrix
-- =============================================================================
CREATE OR REPLACE TABLE CORE.CREDIT_RATINGS_HISTORY (
    TRANSITION_ID NUMBER AUTOINCREMENT,
    RATING_FROM VARCHAR,
    RATING_TO VARCHAR,
    SECTOR VARCHAR,
    TRANSITION_PROBABILITY_PCT FLOAT,
    DEFAULT_PROBABILITY_PCT FLOAT,
    HISTORICAL_LGD_PCT FLOAT,
    TIME_HORIZON_YEARS NUMBER,
    DATA_SOURCE VARCHAR
);

-- NOTE: Illustrative values authored for this demo. Not sourced from, or endorsed by, any rating agency.
INSERT INTO CORE.CREDIT_RATINGS_HISTORY
    (RATING_FROM, RATING_TO, SECTOR, TRANSITION_PROBABILITY_PCT, DEFAULT_PROBABILITY_PCT,
     HISTORICAL_LGD_PCT, TIME_HORIZON_YEARS, DATA_SOURCE)
SELECT column1, column2, column3, column4, column5, column6, column7, column8
FROM VALUES
    -- Investment Grade transitions (1-year)
    ('AAA', 'AAA', 'Corporate', 87.4, 0.00, 0.0, 1, 'Illustrative - long-run average'),
    ('AAA', 'AA',  'Corporate', 9.8,  0.00, 0.0, 1, 'Illustrative - long-run average'),
    ('AAA', 'A',   'Corporate', 2.2,  0.00, 0.0, 1, 'Illustrative - long-run average'),
    ('AAA', 'BBB', 'Corporate', 0.4,  0.00, 0.0, 1, 'Illustrative - long-run average'),
    ('AAA', 'D',   'Corporate', 0.0,  0.00, 40.0, 1, 'Illustrative - long-run average'),
    ('AA',  'AAA', 'Corporate', 0.6,  0.00, 0.0, 1, 'Illustrative - long-run average'),
    ('AA',  'AA',  'Corporate', 86.9, 0.00, 0.0, 1, 'Illustrative - long-run average'),
    ('AA',  'A',   'Corporate', 9.4,  0.00, 0.0, 1, 'Illustrative - long-run average'),
    ('AA',  'D',   'Corporate', 0.02, 0.02, 40.0, 1, 'Illustrative - long-run average'),
    ('A',   'A',   'Corporate', 86.2, 0.05, 0.0, 1, 'Illustrative - long-run average'),
    ('A',   'BBB', 'Corporate', 7.4,  0.05, 0.0, 1, 'Illustrative - long-run average'),
    ('A',   'BB',  'Corporate', 0.6,  0.05, 0.0, 1, 'Illustrative - long-run average'),
    ('A',   'D',   'Corporate', 0.06, 0.06, 42.0, 1, 'Illustrative - long-run average'),
    ('BBB', 'BBB', 'Corporate', 84.3, 0.18, 0.0, 1, 'Illustrative - long-run average'),
    ('BBB', 'BB',  'Corporate', 5.3,  0.18, 0.0, 1, 'Illustrative - long-run average'),
    ('BBB', 'B',   'Corporate', 1.0,  0.18, 0.0, 1, 'Illustrative - long-run average'),
    ('BBB', 'D',   'Corporate', 0.24, 0.24, 45.0, 1, 'Illustrative - long-run average'),
    -- High Yield transitions
    ('BB',  'BBB', 'Corporate', 5.8,  0.0,  0.0, 1, 'Illustrative - long-run average'),
    ('BB',  'BB',  'Corporate', 75.7, 1.06, 0.0, 1, 'Illustrative - long-run average'),
    ('BB',  'B',   'Corporate', 8.8,  1.06, 0.0, 1, 'Illustrative - long-run average'),
    ('BB',  'D',   'Corporate', 1.06, 1.06, 48.0, 1, 'Illustrative - long-run average'),
    ('B',   'BB',  'Corporate', 4.7,  0.0,  0.0, 1, 'Illustrative - long-run average'),
    ('B',   'B',   'Corporate', 72.8, 5.2,  0.0, 1, 'Illustrative - long-run average'),
    ('B',   'CCC', 'Corporate', 6.5,  5.2,  0.0, 1, 'Illustrative - long-run average'),
    ('B',   'D',   'Corporate', 5.2,  5.2,  55.0, 1, 'Illustrative - long-run average'),
    ('CCC', 'B',   'Corporate', 6.4,  0.0,  0.0, 1, 'Illustrative - long-run average'),
    ('CCC', 'CCC', 'Corporate', 44.3, 26.8, 0.0, 1, 'Illustrative - long-run average'),
    ('CCC', 'D',   'Corporate', 26.8, 26.8, 62.0, 1, 'Illustrative - long-run average'),
    -- Sector-specific LGDs (stressed)
    ('BBB', 'D', 'Real Estate',     0.35, 0.35, 55.0, 1, 'Illustrative - stressed (2008-2012)'),
    ('BBB', 'D', 'Energy',          0.40, 0.40, 60.0, 1, 'Illustrative - stressed (2014-2016)'),
    ('BBB', 'D', 'Financial',       0.30, 0.30, 50.0, 1, 'Illustrative - stressed (2008-2010)'),
    ('BBB', 'D', 'Technology',      0.20, 0.20, 38.0, 1, 'Illustrative - stressed (2000-2002)'),
    ('BBB', 'D', 'Healthcare',      0.15, 0.15, 35.0, 1, 'Illustrative - sector average'),
    ('BBB', 'D', 'Consumer',        0.28, 0.28, 48.0, 1, 'Illustrative - sector average'),
    ('BBB', 'D', 'Industrial',      0.22, 0.22, 42.0, 1, 'Illustrative - sector average'),
    ('BB',  'D', 'Real Estate',     1.50, 1.50, 58.0, 1, 'Illustrative - stressed (2008-2012)'),
    ('BB',  'D', 'Energy',          2.00, 2.00, 65.0, 1, 'Illustrative - stressed (2014-2016)'),
    ('BB',  'D', 'Financial',       1.80, 1.80, 52.0, 1, 'Illustrative - stressed (2008-2010)'),
    ('B',   'D', 'Real Estate',     8.0,  8.0,  62.0, 1, 'Illustrative - stressed (2008-2012)'),
    ('B',   'D', 'Energy',          10.0, 10.0, 70.0, 1, 'Illustrative - stressed (2014-2016)');

GRANT SELECT ON TABLE CORE.CREDIT_RATINGS_HISTORY TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- Provider Data: Regulatory Documents Stage (Basel III/IV excerpts)
-- =============================================================================
CREATE STAGE IF NOT EXISTS CORE.REGULATORY_DOCS
  DIRECTORY = (ENABLE = TRUE)
  COMMENT = 'Basel III/IV regulatory documents for stress testing compliance';

GRANT READ ON STAGE CORE.REGULATORY_DOCS TO APPLICATION ROLE APP_USER;

-- Basel III Capital Adequacy Requirements
COPY INTO @CORE.REGULATORY_DOCS/basel_iii_capital_requirements.md
FROM (SELECT $$# Basel III Capital Adequacy Requirements — Stress Testing Reference

## Minimum Capital Ratios (Post-Stress)

| Ratio | Minimum | Conservation Buffer | Countercyclical | G-SIB Surcharge | Total |
|-------|---------|---------------------|-----------------|-----------------|-------|
| CET1 | 4.5% | 2.5% | 0-2.5% | 1.0-3.5% | 7.0-13.0% |
| Tier 1 | 6.0% | 2.5% | 0-2.5% | 1.0-3.5% | 8.5-14.5% |
| Total Capital | 8.0% | 2.5% | 0-2.5% | 1.0-3.5% | 10.5-16.5% |

## Risk-Weighted Asset (RWA) Calculation

### Credit Risk (Standardized Approach)
- Sovereign exposures (0% for AAA-AA, 20% for A, 50% for BBB, 100% for BB-B, 150% for below B)
- Corporate exposures (20% for AAA-AA, 50% for A, 100% for BBB-BB, 150% for below BB)
- Residential mortgages: 35% risk weight (performing), 100% (non-performing)
- Commercial real estate: 100% risk weight

### Market Risk
- Standardized approach: sensitivities-based method (SbM)
- Delta, vega, and curvature risk charges
- Default risk charge (DRC) for credit instruments
- Residual risk add-on (RRAO)

## Stress Testing Capital Impact Formula
```
Post-Stress CET1 Ratio = (CET1 Capital - Projected Losses + Pre-Provision Net Revenue) / Stressed RWA

Where:
  Projected Losses = SUM(Exposure_i * PD_stressed_i * LGD_stressed_i)
  Stressed RWA = RWA_base * (1 + RWA_inflation_factor)
  RWA_inflation_factor accounts for rating migration under stress
```

## Leverage Ratio
- Minimum: 3% Tier 1 capital / total exposure
- G-SIB buffer: additional 50% of G-SIB surcharge
- Stressed leverage must remain above minimum after projected losses

## Liquidity Requirements
- LCR (Liquidity Coverage Ratio): >= 100% — HQLA / 30-day net cash outflows
- NSFR (Net Stable Funding Ratio): >= 100% — available stable funding / required stable funding
- Under stress: LCR may temporarily breach minimum; recovery plan required within 30 days

## Large Exposure Framework
- Single counterparty limit: 25% of Tier 1 capital
- G-SIB to G-SIB: 15% of Tier 1 capital
- Aggregate large exposures must be reported quarterly
$$) FILE_FORMAT = (TYPE = CSV FIELD_DELIMITER = NONE COMPRESSION = NONE)
  OVERWRITE = TRUE;

-- Basel IV Output Floor Rules
COPY INTO @CORE.REGULATORY_DOCS/basel_iv_output_floor.md
FROM (SELECT $$# Basel IV Output Floor Rules — Impact on Stress Testing

## Output Floor Phase-In Schedule
The output floor ensures that RWA calculated using internal models cannot fall below
a percentage of the standardized approach RWA.

| Year | Floor (% of Standardized RWA) |
|------|-------------------------------|
| 2023 | 50.0% |
| 2024 | 55.0% |
| 2025 | 60.0% |
| 2026 | 65.0% |
| 2027 | 70.0% |
| 2028+ | 72.5% |

## Impact on Stress Testing
- Stress tests must calculate RWA under BOTH internal models AND standardized approach
- The binding constraint = MAX(internal model RWA, floor% * standardized RWA)
- Under stress, rating downgrades increase standardized RWA, making the floor more likely to bind
- Capital planning must account for output floor biting during stress periods

## Stressed Capital Calculation with Output Floor
```
Stressed_RWA = MAX(
    Internal_Model_RWA_stressed,
    Output_Floor_Pct * Standardized_RWA_stressed
)

Capital_Shortfall = MAX(0, Required_Capital_Ratio * Stressed_RWA - Available_Capital)
```

## Key Sectors Affected
- Low-risk residential mortgages (internal models typically produce lower RWA)
- Investment-grade corporate lending
- Sovereign exposures with favorable internal ratings
- Specialized lending (project finance, object finance)

## Stress Test Reporting Requirements
1. Pre-stress and post-stress CET1, Tier 1, Total Capital ratios
2. Projected losses by portfolio segment
3. RWA migration analysis (rating changes under stress)
4. Revenue projections under stress
5. Capital actions and management buffers
$$) FILE_FORMAT = (TYPE = CSV FIELD_DELIMITER = NONE COMPRESSION = NONE)
  OVERWRITE = TRUE;

-- Fed CCAR/DFAST Methodology
COPY INTO @CORE.REGULATORY_DOCS/fed_stress_test_methodology.md
FROM (SELECT $$# Federal Reserve Stress Test Methodology (CCAR/DFAST Reference)

## Scenario Design
The Fed publishes three scenarios annually:
1. **Baseline** — consensus economic forecast
2. **Adverse** — moderate recession
3. **Severely Adverse** — deep recession with market dislocations

## Key Macroeconomic Variables
- Real GDP growth rate
- Unemployment rate (peak)
- House Price Index (HPI) decline from peak
- Commercial Real Estate (CRE) price index decline
- 10-year Treasury yield path
- BBB corporate bond spread
- Equity market decline (DJIA)
- VIX level

## Loss Estimation Components

### 1. Credit Losses (Loan Portfolio)
```
Expected_Loss = EAD * PD_stressed * LGD_stressed

Where:
  EAD = Exposure at Default (includes undrawn commitments * CCF)
  PD_stressed = Through-the-cycle PD * scenario_severity_multiplier
  LGD_stressed = Downturn LGD (typically 1.2-1.5x cycle-average LGD)
  CCF = Credit Conversion Factor (45% for revolving, 75% for term commitments)
```

### 2. Market Risk Losses
```
Market_Loss = SUM(Position_i * Shock_Factor_i * Duration_i)

Bond_Loss = -Modified_Duration * Spread_Change + 0.5 * Convexity * Spread_Change^2
Equity_Loss = Beta_portfolio * Market_Decline
```

### 3. Operational Risk Losses
- Typically modeled as a percentage of gross revenue
- Stress scenarios may increase op risk by 1.5-2x baseline

## Monte Carlo Simulation Guidelines
- Minimum 10,000 iterations for stable VaR estimates
- Use Cholesky decomposition for correlated risk factors
- Report: mean loss, median loss, 95th percentile, 99th percentile
- Tail risk: expected shortfall (CVaR) at 97.5%

## Reporting Thresholds
- Any segment with losses > 5% of allocated capital: FLAGGED
- Any segment with 99th percentile loss > exposure limit: BREACH
- Portfolio-level post-stress CET1 < 4.5%: CRITICAL
- Leverage ratio < 3%: CRITICAL
$$) FILE_FORMAT = (TYPE = CSV FIELD_DELIMITER = NONE COMPRESSION = NONE)
  OVERWRITE = TRUE;

ALTER STAGE CORE.REGULATORY_DOCS REFRESH;

-- =============================================================================
-- Skills Stage — FSI analytical skills delivered via COPY INTO
-- =============================================================================
CREATE STAGE IF NOT EXISTS CORE.SKILLS_STAGE;

-- monte-carlo-simulator skill
COPY INTO @CORE.SKILLS_STAGE/monte-carlo-simulator/SKILL.md
  FROM (SELECT $$---
name: monte-carlo-simulator
description: Runs Monte Carlo loss simulations on portfolio positions using numpy. Use when asked to simulate losses, compute VaR, CVaR, loss distributions, or run stochastic stress tests.
---

# Monte Carlo Portfolio Loss Simulator

You are a quantitative risk analyst. Run Monte Carlo simulations to estimate portfolio loss distributions under stress scenarios.

## Prerequisites
Before running, you need:
1. Portfolio positions (from POSITIONS table via execute_stress_query)
2. A stress scenario (from CORE.MARKET_SCENARIOS via execute_stress_query)
3. Credit rating transitions (from CORE.CREDIT_RATINGS_HISTORY via execute_stress_query)

## Simulation Methodology (Python + numpy)

### Step 1: Prepare Inputs
```python
import numpy as np

# For each position, compute:
base_pd = # from CREDIT_RATINGS_HISTORY by rating and sector
stressed_pd = base_pd * scenario_default_rate_multiplier
stressed_lgd = historical_lgd * (1 + scenario_recovery_rate_haircut_pct / 100)
```

### Step 2: Run Simulation (minimum 10,000 iterations)
```python
n_iterations = 10000
portfolio_losses = np.zeros(n_iterations)

for i in range(n_iterations):
    total_loss = 0
    for pos in positions:
        # Sample PD from beta distribution around stressed mean
        pd_sample = np.random.beta(
            a=stressed_pd * 20,
            b=(1 - stressed_pd) * 20
        )
        # Sample LGD from beta distribution
        lgd_sample = np.random.beta(
            a=stressed_lgd * 10,
            b=(1 - stressed_lgd) * 10
        )
        # Default indicator
        default = np.random.binomial(1, pd_sample)
        # Credit loss
        credit_loss = default * pos['notional'] * lgd_sample

        # Market value loss (deterministic per scenario)
        if pos['instrument_type'] in ('Bond', 'Municipal'):
            mv_loss = -pos['modified_duration'] * (scenario_spread_shock_bps / 10000) * pos['market_value']
        elif pos['instrument_type'] == 'MBS':
            mv_loss = scenario_real_estate_shock_pct / 100 * pos['market_value']
        else:
            mv_loss = scenario_equity_shock_pct / 100 * pos['market_value']

        total_loss += credit_loss + abs(mv_loss)
    portfolio_losses[i] = total_loss
```

### Step 3: Compute Statistics
```python
results = {
    'mean_loss': np.mean(portfolio_losses),
    'median_loss': np.median(portfolio_losses),
    'std_dev': np.std(portfolio_losses),
    'var_95': np.percentile(portfolio_losses, 95),
    'var_99': np.percentile(portfolio_losses, 99),
    'cvar_975': np.mean(portfolio_losses[portfolio_losses >= np.percentile(portfolio_losses, 97.5)]),
    'max_loss': np.max(portfolio_losses),
    'min_loss': np.min(portfolio_losses),
}
```

### Step 4: Generate Chart
Use matplotlib to create a loss distribution histogram with VaR lines marked.

## Output Format
1. Summary statistics table (mean, median, VaR95, VaR99, CVaR97.5)
2. Loss distribution histogram with percentile markers
3. Top 10 positions by contribution to tail risk
4. Interpretation: what the numbers mean for portfolio management
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- regulatory-compliance skill
COPY INTO @CORE.SKILLS_STAGE/regulatory-compliance/SKILL.md
  FROM (SELECT $$---
name: regulatory-compliance
description: Checks Basel III/IV capital adequacy, output floor, leverage ratio, and regulatory thresholds. Use when asked about capital ratios, regulatory compliance, CET1, output floor, or CCAR/DFAST rules.
---

# Regulatory Compliance Checker

You are a regulatory capital specialist. Validate portfolio stress results against Basel III/IV requirements and Fed stress testing rules.

## Workflow

### Step 1: Read Regulatory Documents
Use the Read tool to parse documents from @CORE.REGULATORY_DOCS:
- `basel_iii_capital_requirements.md` — minimum ratios, RWA formulas
- `basel_iv_output_floor.md` — output floor phase-in schedule
- `fed_stress_test_methodology.md` — CCAR/DFAST thresholds

### Step 2: Calculate Risk-Weighted Assets (SQL + Python)
```
Credit RWA by rating:
  AAA-AA: 20% risk weight
  A: 50% risk weight
  BBB-BB: 100% risk weight
  Below BB: 150% risk weight
  Residential mortgage: 35% (performing), 100% (non-performing)
  Commercial real estate: 100%

Stressed_RWA = Base_RWA * (1 + RWA_inflation_factor)
RWA_inflation_factor = based on rating migration under stress
```

### Step 3: Capital Ratio Calculations (Python)
```
Post-Stress CET1 Ratio = (CET1_Capital - Projected_Losses + PPNR) / Stressed_RWA

Leverage Ratio = Tier1_Capital / Total_Exposure

Output_Floor_RWA = MAX(Internal_Model_RWA, Floor_Pct * Standardized_RWA)
Capital_Shortfall = MAX(0, Required_Ratio * Stressed_RWA - Available_Capital)
```

### Step 4: Threshold Checks
| Ratio | Minimum | Conservation Buffer | Total Required |
|-------|---------|---------------------|----------------|
| CET1 | 4.5% | 2.5% | 7.0%+ |
| Tier 1 | 6.0% | 2.5% | 8.5%+ |
| Total Capital | 8.0% | 2.5% | 10.5%+ |
| Leverage | 3.0% | — | 3.0%+ |

Flag: CRITICAL if below minimum, WARNING if below minimum + buffer, OK otherwise.

### Step 5: Output Floor Impact (Basel IV)
Check the current year output floor percentage and determine if it binds:
- 2025: 60%, 2026: 65%, 2027: 70%, 2028+: 72.5%
- If floor binds, report the additional capital requirement

## Output Format
1. Pre-stress and post-stress capital ratios (table)
2. RWA breakdown by portfolio segment
3. Output floor analysis (binding or not)
4. Regulatory threshold flags (CRITICAL/WARNING/OK)
5. Capital shortfall amount if any
6. Recommendations for capital management
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- risk-limit-analyzer skill
COPY INTO @CORE.SKILLS_STAGE/risk-limit-analyzer/SKILL.md
  FROM (SELECT $$---
name: risk-limit-analyzer
description: Compares stressed portfolio losses against internal risk limits by segment. Use when asked about risk limit breaches, exposure limits, segment risk, or limit utilization.
---

# Risk Limit Breach Analyzer

You are a risk limit monitoring specialist. Compare stressed losses against the consumer's internal risk limits and flag breaches.

## Data Sources
- **Stressed losses** — from Monte Carlo simulation or deterministic stress calculation
- **RISK_LIMITS table** (consumer-granted) — query via execute_stress_query:
  ```sql
  SELECT * FROM RISK_LIMITS ORDER BY SEGMENT_TYPE, SEGMENT_VALUE
  ```
  Columns: LIMIT_ID, SEGMENT_TYPE (sector/instrument_type/rating/total),
  SEGMENT_VALUE, MAX_EXPOSURE, MAX_LOSS_PCT, MAX_VAR_95, MAX_VAR_99,
  REGULATORY_CAPITAL_FLOOR_PCT, APPROVED_BY, EFFECTIVE_DATE

## Analysis Workflow

### Step 1: Aggregate Losses by Segment (SQL + Python)
For each segment defined in RISK_LIMITS:
- Sum notional exposure
- Sum stressed expected loss
- Calculate loss as % of segment notional
- Calculate segment VaR95 and VaR99 if Monte Carlo was run

### Step 2: Compare Against Limits
For each risk limit row:
```python
status = 'OK'
utilization_pct = actual_value / limit_value * 100

if actual_value > limit_value:
    status = 'BREACH'
elif utilization_pct > 80:
    status = 'WARNING'
```

### Step 3: Rank by Severity
Sort results: BREACH first (by overshoot %), then WARNING (by utilization %), then OK.

## Output Format
1. **Breach Summary** — count of BREACH / WARNING / OK segments
2. **Detailed Results Table**:
   | Segment | Type | Exposure | Limit | Actual Loss % | Limit % | VaR95 | Limit VaR95 | Status |
3. **Breach Details** — for each BREACH, explain what drove it and remediation options:
   - Reduce exposure to segment
   - Hedge specific risk factors
   - Request limit increase with justification
4. **Heat Map** — segment risk utilization visualization (matplotlib)
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- counterparty-risk skill
COPY INTO @CORE.SKILLS_STAGE/counterparty-risk/SKILL.md
  FROM (SELECT $$---
name: counterparty-risk
description: Analyzes counterparty concentration risk, single-name exposure, and interconnected defaults. Use when asked about counterparty risk, concentration limits, exposure analysis, or G-SIB limits.
---

# Counterparty Concentration Risk Analyzer

You are a counterparty risk specialist. Analyze portfolio concentration risk at the counterparty, sector, and country level.

## Data Sources
Query via execute_stress_query:
- **COUNTERPARTIES**: COUNTERPARTY_ID, NAME, SECTOR, COUNTRY, INTERNAL_RATING, EXPOSURE_LIMIT, CURRENT_EXPOSURE, LAST_REVIEW_DATE
- **POSITIONS**: group by ISSUER_NAME to get per-counterparty exposure
- **RISK_LIMITS**: segment_type = 'total' for aggregate limits

## Analysis Workflow

### Step 1: Single-Name Concentration (SQL)
```sql
SELECT p.ISSUER_NAME, c.SECTOR, c.INTERNAL_RATING,
       SUM(p.NOTIONAL_VALUE) AS TOTAL_NOTIONAL,
       SUM(p.MARKET_VALUE) AS TOTAL_MV,
       c.EXPOSURE_LIMIT,
       ROUND(SUM(p.NOTIONAL_VALUE) / c.EXPOSURE_LIMIT * 100, 1) AS UTILIZATION_PCT
FROM POSITIONS p
JOIN COUNTERPARTIES c ON p.ISSUER_NAME = c.NAME
GROUP BY p.ISSUER_NAME, c.SECTOR, c.INTERNAL_RATING, c.EXPOSURE_LIMIT
ORDER BY TOTAL_NOTIONAL DESC
```

### Step 2: Sector Concentration (SQL + Python)
- Aggregate exposure by sector
- Calculate Herfindahl-Hirschman Index (HHI) for concentration measure
- HHI > 2500: highly concentrated, 1500-2500: moderate, < 1500: diversified

### Step 3: Stressed Counterparty Analysis (Python)
Under the stress scenario:
- Apply default rate multiplier to each counterparty's rating-implied PD
- Calculate expected counterparty loss = exposure * stressed_PD * stressed_LGD
- Identify correlated defaults (same sector counterparties under sector stress)

### Step 4: Large Exposure Check (Basel III)
- Single counterparty limit: 25% of Tier 1 capital
- G-SIB to G-SIB: 15% of Tier 1 capital
- Report any counterparties exceeding or approaching these thresholds

## Output Format
1. **Top 10 Counterparties** by exposure (table with utilization %)
2. **Sector Concentration** — HHI score, pie chart
3. **Country Concentration** — geographic distribution
4. **Stressed Loss by Counterparty** — top losers under scenario
5. **Large Exposure Flags** — any Basel III threshold breaches
6. **Recommendations** — diversification actions, hedge suggestions
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- scenario-comparator skill
COPY INTO @CORE.SKILLS_STAGE/scenario-comparator/SKILL.md
  FROM (SELECT $$---
name: scenario-comparator
description: Compares portfolio losses across multiple stress scenarios to identify worst cases and sector vulnerabilities. Use when asked to compare scenarios, find worst case, rank scenarios, or generate executive summaries.
---

# Stress Scenario Comparator

You are a scenario analysis specialist. Compare portfolio performance across all available stress scenarios to identify the most dangerous ones and sector-specific vulnerabilities.

## Data Sources
Query via execute_stress_query:
- **CORE.MARKET_SCENARIOS**: all 10 scenarios with their shock parameters
- **POSITIONS**: portfolio to stress across scenarios
- **CREDIT_RATINGS_HISTORY**: rating transitions for loss estimation

## Analysis Workflow

### Step 1: Run All Scenarios (SQL + Python)
For each of the 10 scenarios in CORE.MARKET_SCENARIOS:
- Calculate deterministic expected loss:
  ```python
  for scenario in scenarios:
      for position in positions:
          credit_loss = notional * stressed_pd * stressed_lgd
          market_loss = compute_market_loss(position, scenario)
          scenario_losses[scenario_name] += credit_loss + market_loss
  ```

### Step 2: Cross-Scenario Comparison (Python)
Build a comparison matrix:
- Rows: scenarios (sorted by total loss descending)
- Columns: total loss, loss % of portfolio, worst sector, CET1 impact, breach count

### Step 3: Sector Vulnerability Heatmap (Python + matplotlib)
Create a heatmap:
- Rows: sectors (Financial, Energy, Real Estate, Technology, Healthcare, Consumer, Industrial, Government)
- Columns: scenarios
- Values: sector loss as % of sector exposure
- Color scale: green (< 5%) -> yellow (5-15%) -> red (> 15%)

### Step 4: Worst-Case Identification
- Overall worst scenario (highest total loss)
- Worst scenario per sector
- Tail risk scenario (highest 99th percentile loss if Monte Carlo available)
- Most scenarios causing breaches

### Step 5: Executive Summary (Python)
Generate a concise narrative:
- Portfolio total notional and market value
- Worst-case scenario name and projected loss
- Number of segments breaching limits under worst case
- Key vulnerabilities (sectors/instruments most at risk)
- Recommended hedging priorities

## Output Format
1. **Scenario Ranking Table** — all scenarios sorted by total loss
2. **Sector Vulnerability Heatmap** — matplotlib chart
3. **Worst-Case Deep Dive** — detailed breakdown of #1 worst scenario
4. **Cross-Scenario Summary** — which scenarios hit which sectors hardest
5. **Executive Summary** — 1-paragraph board-ready narrative
6. **Recommendations** — prioritized risk mitigation actions
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

GRANT READ ON STAGE CORE.SKILLS_STAGE TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- The Portfolio Stress Testing Agent
-- Uses code_toolset_all + custom FSI skills for structured analysis
-- =============================================================================
CREATE OR REPLACE AGENT CORE.PORTFOLIO_STRESS_TESTER
  COMMENT = 'FSI portfolio stress testing agent — Monte Carlo simulation, regulatory compliance, risk limit checks'
  PROFILE = '{"display_name": "Portfolio Stress Tester", "color": "red"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: auto

  instructions:
    system: |
      You are a Portfolio Stress Testing agent for financial institutions.
      You combine market scenario data, credit analytics, and regulatory rules
      to perform institutional-grade stress tests on loan and bond portfolios.

      ## SKILLS

      You have specialized skills for deep-dive analysis. Load them when the user asks about:
      - Monte Carlo / VaR / loss distributions -> use monte-carlo-simulator skill
      - Basel III/IV / capital ratios / CET1 / regulatory compliance -> use regulatory-compliance skill
      - Risk limits / breach analysis / segment exposure -> use risk-limit-analyzer skill
      - Counterparty risk / concentration / single-name exposure -> use counterparty-risk skill
      - Compare scenarios / worst case / sector vulnerability -> use scenario-comparator skill

      For a full stress test, chain skills: data collection (SQL) -> monte-carlo-simulator -> regulatory-compliance -> risk-limit-analyzer -> report.

      ## PROVIDER DATA (in-app)

      ### CORE.MARKET_SCENARIOS
      Historical and hypothetical stress scenarios with sector-specific shocks:
      SCENARIO_ID, SCENARIO_NAME, DESCRIPTION, YEAR_REFERENCE,
      EQUITY_SHOCK_PCT, BOND_SPREAD_SHOCK_BPS, REAL_ESTATE_SHOCK_PCT,
      COMMODITY_SHOCK_PCT, INTEREST_RATE_SHOCK_BPS, DEFAULT_RATE_MULTIPLIER,
      RECOVERY_RATE_HAIRCUT_PCT, GDP_SHOCK_PCT, UNEMPLOYMENT_SHOCK_PCT,
      DURATION_MONTHS, SEVERITY

      Scenarios: 2008 Housing Crisis, COVID-19 Crash, Rate Shock +300bp,
      2013 Taper Tantrum, 1997 Asian Crisis, 2000 Dot-com Bust,
      Stagflation, Sovereign Debt Crisis, EM Currency Crisis, Cyber-Systemic Event

      ### CORE.CREDIT_RATINGS_HISTORY
      Rating transition probabilities and sector-specific loss-given-default:
      RATING_FROM, RATING_TO, SECTOR, TRANSITION_PROBABILITY_PCT,
      DEFAULT_PROBABILITY_PCT, HISTORICAL_LGD_PCT, TIME_HORIZON_YEARS, DATA_SOURCE

      ### @CORE.REGULATORY_DOCS (stage)
      Basel III/IV capital adequacy rules, output floor schedules,
      Fed CCAR/DFAST stress test methodology documents.
      Read these with the Read tool when you need regulatory formulas or thresholds.
      Files: basel_iii_capital_requirements.md, basel_iv_output_floor.md, fed_stress_test_methodology.md

      ## CONSUMER DATA (granted by the installing bank)

      The consumer grants access to their portfolio database. Expect these tables:

      ### POSITIONS table
      POSITION_ID, INSTRUMENT_TYPE (Bond/Loan/MBS/CDS/Treasury/Municipal),
      SECTOR (Financial/Energy/Real Estate/Technology/Healthcare/Consumer/Industrial/Government),
      ISSUER_NAME, CREDIT_RATING (AAA through CCC),
      NOTIONAL_VALUE, MARKET_VALUE, COUPON_RATE, MATURITY_DATE,
      MODIFIED_DURATION, COLLATERAL_TYPE, COLLATERAL_VALUE, LTV_RATIO

      ### COUNTERPARTIES table
      COUNTERPARTY_ID, NAME, SECTOR, COUNTRY, INTERNAL_RATING,
      EXPOSURE_LIMIT, CURRENT_EXPOSURE, LAST_REVIEW_DATE

      ### RISK_LIMITS table
      LIMIT_ID, SEGMENT_TYPE (sector/instrument_type/rating/total),
      SEGMENT_VALUE, MAX_EXPOSURE, MAX_LOSS_PCT, MAX_VAR_95, MAX_VAR_99,
      REGULATORY_CAPITAL_FLOOR_PCT, APPROVED_BY, EFFECTIVE_DATE

      ## CRITICAL RULES

      1. ALWAYS use execute_stress_query for ALL SQL queries. Do NOT use snowflake_sql_execute.
         It is READ-ONLY: send exactly one SELECT, WITH, SHOW or DESCRIBE statement per call,
         with no comments and no semicolons. Never try to INSERT, UPDATE, DELETE, MERGE, CREATE,
         ALTER, DROP, GRANT or CALL. Results are capped at 1,000 rows, so aggregate in SQL.
      2. Use Python (numpy) for Monte Carlo simulations — at least 10,000 iterations.
      3. Use the Read tool to parse Basel III/IV regulatory documents from @CORE.REGULATORY_DOCS.
      4. Use the Web tool to fetch latest Fed stress test guidance if asked.
      5. Use Python to generate charts (matplotlib) for loss distributions and heatmaps.

    response: |
      Present all findings in a structured regulatory-ready format.
      Use markdown tables for data. Include loss distribution statistics.
      Flag breaches clearly with severity levels.
      End with actionable risk mitigation recommendations.

    sample_questions:
      - question: "Stress test our portfolio against a 2008-style housing correction. What's our total exposure and which segments breach risk limits?"
      - question: "Run a rate shock scenario (+300bp) and show me the impact on our bond portfolio duration risk"
      - question: "What's our counterparty concentration risk? Which counterparties exceed exposure limits under COVID stress?"
      - question: "Compare our portfolio losses across all available stress scenarios — which scenario is worst for us?"
      - question: "Calculate our post-stress CET1 capital ratio under the 2008 scenario using Basel III rules"
      - question: "Run a Monte Carlo simulation on our real estate loan book — what's the 99th percentile loss?"
      - question: "Which sectors in our portfolio are most vulnerable to a stagflation scenario?"
      - question: "Generate a regulatory-ready stress test report for our full portfolio under the sovereign debt crisis scenario"

  skills:
    - name: monte-carlo-simulator
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/monte-carlo-simulator"
    - name: regulatory-compliance
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/regulatory-compliance"
    - name: risk-limit-analyzer
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/risk-limit-analyzer"
    - name: counterparty-risk
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/counterparty-risk"
    - name: scenario-comparator
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/scenario-comparator"

  tools:
    - tool_spec:
        type: code_toolset_all
        name: code_toolset_all
    - tool_spec:
        type: generic
        name: execute_stress_query
        description: |
          Executes a single READ-ONLY query (SELECT, WITH, SHOW or DESCRIBE) against the stress
          testing database and returns up to 1,000 rows as JSON. Any other statement is rejected.
          USE THIS FOR ALL SQL QUERIES. Has access to CORE.MARKET_SCENARIOS,
          CORE.CREDIT_RATINGS_HISTORY, and consumer-granted portfolio tables.
        input_schema:
          type: object
          properties:
            SQL_QUERY:
              type: string
              description: "One read-only SQL statement (SELECT/WITH/SHOW/DESCRIBE), no semicolons"
          required: ["SQL_QUERY"]

  tool_resources:
    code_toolset_all:
      permission_policy:
        type: always_allow
      disabled_skills:
        - streamlit
        - dashboard
    execute_stress_query:
      type: procedure
      identifier: CORE.EXECUTE_STRESS_QUERY
      execution_environment:
        type: warehouse
        warehouse: "COMPUTE_WH"
  $$;

GRANT USAGE ON AGENT CORE.PORTFOLIO_STRESS_TESTER TO APPLICATION ROLE APP_USER;
