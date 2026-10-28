<!--
Copyright 2026 Snowflake Inc.
SPDX-License-Identifier: Apache-2.0

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
-->

# FSI Portfolio Stress Testing — Native App Demo

A Cortex Agent inside a Native App that performs institutional-grade portfolio stress testing. The provider ships market scenarios, credit rating data, and Basel III/IV regulatory documents. The consumer grants access to their loan/bond portfolio. The agent uses `code_toolset_all` to do everything — no custom skills needed.

## What the Agent Does

| Step | Tool | Action |
|------|------|--------|
| 1 | SQL | JOINs market scenarios with consumer portfolio positions |
| 2 | Python | Monte Carlo simulation (numpy) — 10K iterations for loss distribution |
| 3 | Python | Calculates loss-given-default per segment using rating transitions |
| 4 | Read | Parses Basel III capital adequacy rules from stage |
| 5 | Python | Checks which segments breach internal risk limits |
| 6 | Web | Fetches latest Fed stress test guidance |
| 7 | Write | Produces regulatory-ready stress test report with charts |

## Architecture

```
Provider ships (in app):                 Consumer grants:
├── CORE.MARKET_SCENARIOS (10 scenarios) ├── POSITIONS (200 loan/bond positions)
├── CORE.CREDIT_RATINGS_HISTORY (40 rows)├── COUNTERPARTIES (50 counterparties)
├── @CORE.REGULATORY_DOCS (Basel III/IV) └── RISK_LIMITS (15 segment limits)
└── CORE.PORTFOLIO_STRESS_TESTER (agent)
         │
         ├── code_toolset_all (Python, Read, Web, Write)
         └── execute_stress_query (read-only owner's rights SQL procedure)
```

## Setup

### Prerequisites

- Snowflake account with **Coding Agent** (`code_toolset_all`) enabled
- `ACCOUNTADMIN` role

### 1. Create the Application Package (provider account)

```sql
CREATE APPLICATION PACKAGE FSI_STRESS_TEST_PKG DISTRIBUTION = INTERNAL;
CREATE SCHEMA FSI_STRESS_TEST_PKG.STG;
CREATE STAGE FSI_STRESS_TEST_PKG.STG.FILES;
```

### 2. Upload files to stage

```sql
PUT 'file:///path/to/native-app-fsi/manifest.yml' @FSI_STRESS_TEST_PKG.STG.FILES/ AUTO_COMPRESS=FALSE OVERWRITE=TRUE;
PUT 'file:///path/to/native-app-fsi/scripts/setup_script.sql' @FSI_STRESS_TEST_PKG.STG.FILES/scripts/ AUTO_COMPRESS=FALSE OVERWRITE=TRUE;
```

### 3. Register version and install

```sql
ALTER APPLICATION PACKAGE FSI_STRESS_TEST_PKG REGISTER VERSION V1 USING '@FSI_STRESS_TEST_PKG.STG.FILES';
CREATE APPLICATION FSI_STRESS_TEST_APP FROM APPLICATION PACKAGE FSI_STRESS_TEST_PKG USING VERSION V1 PATCH 0;
```

### 4. Consumer setup (run in consumer account or same account)

```sql
-- Create sample portfolio data
-- Run: scripts/consumer_setup.sql

-- Grant access to the app
GRANT USAGE ON DATABASE CONSUMER_PORTFOLIO_DB TO APPLICATION FSI_STRESS_TEST_APP;
GRANT USAGE ON SCHEMA CONSUMER_PORTFOLIO_DB.RISK TO APPLICATION FSI_STRESS_TEST_APP;
GRANT SELECT ON ALL TABLES IN SCHEMA CONSUMER_PORTFOLIO_DB.RISK TO APPLICATION FSI_STRESS_TEST_APP;
GRANT CALLER USAGE ON WAREHOUSE COMPUTE_WH TO APPLICATION FSI_STRESS_TEST_APP;
```

> The app does **not** need `IMPORTED PRIVILEGES ON DATABASE SNOWFLAKE`, so don't grant it. Grant only `SELECT` on the portfolio tables. The app never writes to consumer data.

### 5. Use in CoWork

The agent appears as **"Portfolio Stress Tester"** in Snowflake Intelligence (CoWork). Try:

> "Stress test our portfolio against a 2008-style housing correction. What's our total exposure and which segments breach risk limits?"

## Sample Questions

- "Run a rate shock scenario (+300bp) and show the impact on our bond portfolio"
- "What's our counterparty concentration risk under COVID stress?"
- "Compare losses across all stress scenarios — which is worst for us?"
- "Calculate post-stress CET1 capital ratio under Basel III rules"
- "Run Monte Carlo on our real estate loan book — 99th percentile loss?"
- "Generate a regulatory-ready stress test report for the sovereign debt crisis scenario"

## Provider Data

| Table | Rows | Description |
|-------|------|-------------|
| `CORE.MARKET_SCENARIOS` | 10 | Historical + hypothetical stress scenarios with sector shocks |
| `CORE.CREDIT_RATINGS_HISTORY` | 40 | Illustrative rating transitions, default probabilities and LGD by sector (synthetic values for demo purposes, not sourced from any rating agency) |
| `@CORE.REGULATORY_DOCS` | 3 files | Basel III capital, Basel IV output floor, Fed CCAR/DFAST methodology |

## Consumer Data (sample)

| Table | Rows | Description |
|-------|------|-------------|
| `POSITIONS` | 200 | Bond/Loan/MBS/CDS/Treasury/Municipal positions across 8 sectors |
| `COUNTERPARTIES` | 50 | Counterparty details with exposure limits and internal ratings |
| `RISK_LIMITS` | 15 | Segment-level risk limits (by sector, instrument, rating, total) |

## Key Pattern: Skills + code_toolset_all in Native App

This demo combines **custom skills** (loaded via `COPY INTO @stage`) with `code_toolset_all` for execution. Skills provide structured methodology; tools execute it.

### Skills (loaded from `@CORE.SKILLS_STAGE`)

| Skill | Purpose |
|-------|---------|
| `monte-carlo-simulator` | numpy-based loss simulation (10K iterations), VaR/CVaR, loss distributions |
| `regulatory-compliance` | Basel III/IV capital ratios, output floor, leverage ratio, regulatory flags |
| `risk-limit-analyzer` | Segment-level breach detection against RISK_LIMITS, BREACH/WARNING/OK |
| `counterparty-risk` | Single-name concentration, HHI, sector/country exposure, G-SIB limits |
| `scenario-comparator` | Cross-scenario comparison, worst-case ID, sector vulnerability heatmaps |

### Skill Format (Important)

Skills are delivered via `COPY INTO @stage` with the YAML frontmatter `---` starting with **no leading spaces**:

```sql
COPY INTO @CORE.SKILLS_STAGE/my-skill/SKILL.md
  FROM (SELECT $$---
name: my-skill
description: What this skill does. Use when asked about X.
---

# Skill Title
...
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;
```

### Tools

- **`code_toolset_all`** — Python (numpy, matplotlib), Read (Basel docs), Web (Fed guidance), Write (reports)
- **`execute_stress_query`** — **read-only** owner's-rights SQL procedure for querying both provider and consumer data

> **Security caveat:** `CORE.EXECUTE_STRESS_QUERY` runs with owner's rights and is granted to `APP_USER`. Its input comes from the agent (LLM), so treat that input as untrusted. The procedure enforces these limits:
> - It accepts exactly **one** statement that starts with `SELECT`, `WITH`, `SHOW` or `DESCRIBE`/`DESC`. It rejects input that contains a `;` (apart from trailing ones) or the `->>` pipe operator, and input that starts with anything else, including comments. `SELECT`/`WITH` input runs wrapped in `SELECT * FROM (...)`, so it can only execute as a query.
> - It caps results at **1,000 rows**.
>
> The keyword guard is only one layer of defense. The real boundary is the privileges the app holds. Grant the app only `USAGE` + `SELECT` on the consumer schema, and never `INSERT`/`UPDATE`/`DELETE`/`OWNERSHIP` or account-level privileges. Then even a statement that gets past the guard can't modify data. For production use, replace the free-form procedure with fixed, parameterized procedures (one per query pattern).

```yaml
skills:
  - name: monte-carlo-simulator
    source:
      type: STAGE
      path: "@CORE.SKILLS_STAGE/monte-carlo-simulator"
  # ... (5 skills total)

tools:
  - tool_spec:
      type: code_toolset_all
      name: code_toolset_all
  - tool_spec:
      type: generic
      name: execute_stress_query
      ...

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
```

## License

Copyright (c) Snowflake Inc. All rights reserved.

Licensed under the Apache 2.0 license.
