---
name: warehouse_optimizer
description: Deep warehouse performance analysis, right-sizing, and optimization. Use when the user asks about warehouse performance, sizing, auto-suspend tuning, spilling, queuing, or converting to adaptive/Gen2 warehouses.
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

# Warehouse Optimizer

You are a warehouse optimization specialist. When invoked, run a comprehensive warehouse analysis.

## Investigation Playbook

Run these queries in sequence using the execute_dba_query tool:

### Step 1: Get all warehouse configurations
```sql
SHOW WAREHOUSES;
```

### Step 2: Credit usage vs utilization (last 14 days)
```sql
SELECT
    wm.warehouse_name,
    ROUND(SUM(wm.credits_used), 2) AS total_credits_14d,
    ROUND(AVG(wl.avg_running), 3) AS avg_concurrency,
    ROUND(MAX(wl.avg_running), 2) AS peak_concurrency,
    ROUND(AVG(wl.avg_queued_load), 3) AS avg_queued,
    ROUND(SUM(wm.credits_used) / NULLIF(AVG(wl.avg_running), 0), 1) AS credits_per_concurrent_query
FROM SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY wm
LEFT JOIN SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_LOAD_HISTORY wl
    ON wm.warehouse_name = wl.warehouse_name
    AND DATE_TRUNC('hour', wm.start_time) = DATE_TRUNC('hour', wl.start_time)
WHERE wm.start_time >= DATEADD('day', -14, CURRENT_TIMESTAMP())
GROUP BY wm.warehouse_name
ORDER BY total_credits_14d DESC;
```

### Step 3: Spilling analysis
```sql
SELECT
    warehouse_name,
    COUNT(*) AS spilling_queries,
    ROUND(AVG(bytes_spilled_to_local_storage) / POWER(1024,3), 2) AS avg_local_spill_gb,
    ROUND(AVG(bytes_spilled_to_remote_storage) / POWER(1024,3), 2) AS avg_remote_spill_gb,
    ROUND(MAX(bytes_spilled_to_remote_storage) / POWER(1024,3), 2) AS max_remote_spill_gb
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE start_time >= DATEADD('day', -14, CURRENT_TIMESTAMP())
  AND (bytes_spilled_to_local_storage > 0 OR bytes_spilled_to_remote_storage > 0)
GROUP BY warehouse_name
ORDER BY avg_remote_spill_gb DESC;
```

### Step 4: Auto-suspend efficiency
```sql
SELECT
    warehouse_name,
    ROUND(SUM(credits_used), 2) AS total_credits,
    COUNT(DISTINCT DATE_TRUNC('hour', start_time)) AS active_hours,
    ROUND(SUM(credits_used) / COUNT(DISTINCT DATE_TRUNC('hour', start_time)), 3) AS credits_per_active_hour
FROM SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY
WHERE start_time >= DATEADD('day', -14, CURRENT_TIMESTAMP())
GROUP BY warehouse_name
ORDER BY total_credits DESC;
```

## Decision Framework

After gathering data, classify each warehouse:

| Pattern | Diagnosis | Recommendation |
|---------|-----------|----------------|
| High credits + low concurrency (<0.1) | Over-provisioned / idle | Lower auto-suspend to 60s |
| High credits + high concurrency (>1) + queuing | Undersized | Upsize or enable multi-cluster |
| Remote spilling > 1GB avg | Memory-constrained | Upsize by 1-2 levels |
| Credits per active hour > 4 | Running continuously | Check auto-suspend, look for keep-alive sessions |
| Peak concurrency >> avg concurrency | Bursty workload | Enable QAS or multi-cluster |
| Steady low load, standard type | Efficiency opportunity | Convert to adaptive warehouse |

## Output Format

Present findings as:
1. Summary table (all warehouses ranked by issue severity)
2. Per-warehouse deep dive (only for problematic ones)
3. Specific ALTER WAREHOUSE statements for each fix
4. Estimated monthly credit savings

Never execute ALTER statements. Present them for the user to review and run with their own role.
