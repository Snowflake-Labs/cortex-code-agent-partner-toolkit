---
name: scenario-comparator
description: Compares portfolio losses across multiple stress scenarios to identify worst cases and sector vulnerabilities. Use when asked to compare scenarios, find worst case, rank scenarios, or generate executive summaries.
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
