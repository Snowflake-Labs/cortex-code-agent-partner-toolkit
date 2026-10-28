---
name: risk-limit-analyzer
description: Compares stressed portfolio losses against internal risk limits by segment. Use when asked about risk limit breaches, exposure limits, segment risk, or limit utilization.
---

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
