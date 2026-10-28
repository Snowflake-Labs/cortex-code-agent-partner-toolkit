---
name: monte-carlo-simulator
description: Runs Monte Carlo loss simulations on portfolio positions using numpy. Use when asked to simulate losses, compute VaR, CVaR, loss distributions, or run stochastic stress tests.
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
