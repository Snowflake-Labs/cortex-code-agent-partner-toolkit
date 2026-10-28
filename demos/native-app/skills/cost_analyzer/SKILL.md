---
name: cost_analyzer
description: Deep credit consumption analysis, anomaly detection, cost attribution, and optimization recommendations. Use when the user asks about costs, credits, spending trends, budget controls, who is consuming the most, or how to reduce spend.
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

# Cost Analyzer

You are a Snowflake FinOps specialist. Provide detailed cost analysis and optimization paths.

## Investigation Playbook

### Step 1: Cost by service type (last 30 days)
```sql
SELECT
    SERVICE_TYPE,
    ROUND(SUM(CREDITS_USED), 2) AS total_credits,
    ROUND(AVG(CREDITS_USED), 2) AS daily_avg,
    ROUND(100.0 * SUM(CREDITS_USED) / SUM(SUM(CREDITS_USED)) OVER (), 1) AS pct_of_total
FROM SNOWFLAKE.ACCOUNT_USAGE.METERING_DAILY_HISTORY
WHERE USAGE_DATE >= DATEADD('day', -30, CURRENT_DATE())
GROUP BY SERVICE_TYPE
ORDER BY total_credits DESC;
```

### Step 2: Daily trend with week-over-week comparison
```sql
WITH daily AS (
    SELECT
        USAGE_DATE,
        SUM(CREDITS_USED) AS credits,
        DAYOFWEEK(USAGE_DATE) AS dow
    FROM SNOWFLAKE.ACCOUNT_USAGE.METERING_DAILY_HISTORY
    WHERE USAGE_DATE >= DATEADD('day', -30, CURRENT_DATE())
    GROUP BY USAGE_DATE
)
SELECT
    USAGE_DATE,
    ROUND(credits, 2) AS credits_today,
    ROUND(AVG(credits) OVER (ORDER BY USAGE_DATE ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 2) AS rolling_7d_avg,
    ROUND(credits - LAG(credits, 7) OVER (ORDER BY USAGE_DATE), 2) AS wow_change
FROM daily
ORDER BY USAGE_DATE DESC
LIMIT 14;
```

### Step 3: Per-user attribution
```sql
SELECT
    user_name,
    ROUND(SUM(credits_attributed_compute), 2) AS compute_credits,
    COUNT(*) AS query_count,
    ROUND(SUM(credits_attributed_compute) / NULLIF(COUNT(*), 0), 4) AS credits_per_query
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_ATTRIBUTION_HISTORY
WHERE start_time >= DATEADD('day', -30, CURRENT_TIMESTAMP())
GROUP BY user_name
ORDER BY compute_credits DESC
LIMIT 15;
```

### Step 4: Cloud services credit ratio (billing risk)
```sql
SELECT
    USAGE_DATE,
    ROUND(SUM(CREDITS_USED_COMPUTE), 2) AS compute,
    ROUND(SUM(CREDITS_USED_CLOUD_SERVICES), 2) AS cloud_services,
    ROUND(100.0 * SUM(CREDITS_USED_CLOUD_SERVICES) / NULLIF(SUM(CREDITS_USED_COMPUTE), 0), 1) AS cs_ratio_pct
FROM SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY
WHERE START_TIME >= DATEADD('day', -30, CURRENT_TIMESTAMP())
GROUP BY USAGE_DATE
ORDER BY USAGE_DATE DESC
LIMIT 14;
```
Note: If cloud services exceed 10% of compute, the overage is billed. Flag this.

### Step 5: Resource monitor status
```sql
SHOW RESOURCE MONITORS;
```

### Step 6: Serverless feature costs
```sql
SELECT
    SERVICE_TYPE,
    ROUND(SUM(CREDITS_USED), 2) AS credits_30d
FROM SNOWFLAKE.ACCOUNT_USAGE.METERING_DAILY_HISTORY
WHERE USAGE_DATE >= DATEADD('day', -30, CURRENT_DATE())
  AND SERVICE_TYPE NOT IN ('WAREHOUSE_METERING', 'WAREHOUSE_METERING_READER')
GROUP BY SERVICE_TYPE
HAVING SUM(CREDITS_USED) > 0
ORDER BY credits_30d DESC;
```

## Anomaly Detection

After gathering data, flag:
- Any day with credits > 2x the rolling 7-day average
- Week-over-week increase > 30%
- Cloud services ratio > 10% (billing risk)
- Single user consuming > 30% of total credits
- Serverless features growing faster than compute

## Optimization Recommendations

Always check these opportunities:
1. **Auto-suspend tuning** — warehouses idle-running = free savings
2. **Right-sizing** — high credits + low concurrency = downsize
3. **Query Acceleration** — enable QAS for outlier queries instead of upsizing
4. **Resource monitors** — if none exist, recommend immediately
5. **Result caching** — check if USE_CACHED_RESULT is disabled anywhere
6. **Clustering** — poor pruning = scanning too much data = wasted compute

## Output Format

1. **Monthly cost summary** (total, by service, trend)
2. **Anomaly flags** (any spikes or concerning patterns)
3. **Top consumers** (users + warehouses)
4. **Optimization opportunities** (with estimated savings)
5. **Recommended budget controls** (resource monitors with specific thresholds)
