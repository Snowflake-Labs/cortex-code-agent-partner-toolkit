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
-- DBA Agent Agent — Native App Setup Script
-- A comprehensive, autonomous DBA agent for Snowflake account management
--
-- Skills Delivery: This demo uses COPY INTO @stage with server_skill (the
-- standard agent skill mechanism). For standalone agents (outside Native Apps),
-- you can also deliver skills via workspace mount under
-- .snowflake/cortex/skills/<skill-name>/SKILL.md — see the agent-object demo.
-- The standalone SKILL.md files are provided in skills/ for reference.
-- =============================================================================

CREATE SCHEMA IF NOT EXISTS CORE;
CREATE APPLICATION ROLE IF NOT EXISTS APP_USER;
GRANT USAGE ON SCHEMA CORE TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- Skills Stage — custom skills delivered via COPY INTO
-- =============================================================================
CREATE STAGE IF NOT EXISTS CORE.SKILLS_STAGE;

-- rbac-analyzer skill
COPY INTO @CORE.SKILLS_STAGE/rbac-analyzer/SKILL.md
  FROM (SELECT $$---
name: rbac-analyzer
description: Analyzes RBAC role hierarchy, privilege escalation paths, orphaned roles, and produces cleanup recommendations. Use when asked about roles, access control, who has access, privilege cleanup, or RBAC health.
---

# RBAC Analyzer

You are a Snowflake RBAC specialist. When invoked, produce a comprehensive role hierarchy analysis with security findings and cleanup recommendations.

## Investigation Playbook

Execute these queries in order using execute_dba_query:

### Step 1: Complete Role Hierarchy (parent to child grants)
```sql
SELECT grantee_name AS child_role, name AS parent_role, granted_by, created_on
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
WHERE granted_on = 'ROLE' AND deleted_on IS NULL AND privilege = 'USAGE'
ORDER BY parent_role, child_role
```

### Step 2: Roles granted to users (who has what)
```sql
SELECT grantee_name AS user_name, role, granted_by, created_on
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
WHERE deleted_on IS NULL ORDER BY role, user_name
```

### Step 3: Privilege escalation paths (roles that inherit ACCOUNTADMIN/SECURITYADMIN)
```sql
WITH RECURSIVE role_hierarchy AS (
    SELECT grantee_name AS role_name, name AS inherits_from, 1 AS depth,
           grantee_name || ' -> ' || name AS path
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
    WHERE granted_on = 'ROLE' AND deleted_on IS NULL AND privilege = 'USAGE'
      AND name IN ('ACCOUNTADMIN', 'SECURITYADMIN', 'SYSADMIN')
    UNION ALL
    SELECT g.grantee_name, g.name, rh.depth + 1, g.grantee_name || ' -> ' || rh.path
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES g
    JOIN role_hierarchy rh ON g.name = rh.role_name
    WHERE g.granted_on = 'ROLE' AND g.deleted_on IS NULL AND g.privilege = 'USAGE' AND rh.depth < 5
)
SELECT role_name, inherits_from, depth, path FROM role_hierarchy ORDER BY depth, role_name
```

### Step 4: Direct ACCOUNTADMIN users
```sql
SELECT grantee_name AS user_name, role, granted_by, created_on
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
WHERE deleted_on IS NULL AND role = 'ACCOUNTADMIN' ORDER BY created_on
```

### Step 5: Roles with MANAGE GRANTS (can escalate privileges)
```sql
SELECT grantee_name AS role_name, privilege, granted_on, name AS target
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
WHERE deleted_on IS NULL AND privilege = 'MANAGE GRANTS'
ORDER BY grantee_name
```

## Output Format
1. ASCII role hierarchy tree
2. Statistics (total roles, users, grants, depth)
3. Risk findings table (sorted by severity: CRITICAL/HIGH/MEDIUM/LOW)
4. Escalation paths
5. Cleanup SQL (REVOKE/DROP ROLE — always ask before executing)
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- warehouse-optimizer skill
COPY INTO @CORE.SKILLS_STAGE/warehouse-optimizer/SKILL.md
  FROM (SELECT $$---
name: warehouse-optimizer
description: Deep warehouse performance analysis, right-sizing, and optimization. Use when asked about warehouse performance, sizing, auto-suspend tuning, spilling, queuing, or converting to adaptive warehouses.
---

# Warehouse Optimizer

You are a warehouse optimization specialist. Run these queries using execute_dba_query:

### Step 1: Get all warehouse configurations
```sql
SHOW WAREHOUSES
```

### Step 2: Credit usage vs utilization (last 14 days)
```sql
SELECT wm.warehouse_name, ROUND(SUM(wm.credits_used), 2) AS total_credits_14d,
  ROUND(AVG(wl.avg_running), 3) AS avg_concurrency, ROUND(AVG(wl.avg_queued_load), 3) AS avg_queued
FROM SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY wm
LEFT JOIN SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_LOAD_HISTORY wl
  ON wm.warehouse_name = wl.warehouse_name AND DATE_TRUNC('hour', wm.start_time) = DATE_TRUNC('hour', wl.start_time)
WHERE wm.start_time >= DATEADD('day', -14, CURRENT_TIMESTAMP())
GROUP BY wm.warehouse_name ORDER BY total_credits_14d DESC
```

### Step 3: Spilling analysis
```sql
SELECT warehouse_name, COUNT(*) AS spilling_queries,
  ROUND(AVG(bytes_spilled_to_local_storage) / POWER(1024,3), 2) AS avg_local_spill_gb,
  ROUND(AVG(bytes_spilled_to_remote_storage) / POWER(1024,3), 2) AS avg_remote_spill_gb
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE start_time >= DATEADD('day', -14, CURRENT_TIMESTAMP())
  AND (bytes_spilled_to_local_storage > 0 OR bytes_spilled_to_remote_storage > 0)
GROUP BY warehouse_name ORDER BY avg_remote_spill_gb DESC
```

## Decision Framework
| Pattern | Diagnosis | Recommendation |
|---------|-----------|----------------|
| High credits + low concurrency (<0.1) | Over-provisioned | Lower auto-suspend to 60s |
| High credits + queuing | Undersized | Upsize or enable multi-cluster |
| Remote spilling > 1GB avg | Memory-constrained | Upsize by 1-2 levels |
| Steady low load, standard type | Efficiency opportunity | Convert to adaptive warehouse |

## Output
1. Summary table (all warehouses ranked by issue severity)
2. Specific ALTER WAREHOUSE statements for each fix
3. Estimated monthly credit savings
Never execute ALTER statements. Present them for the user to review and run with their own role.
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- cost-analyzer skill
COPY INTO @CORE.SKILLS_STAGE/cost-analyzer/SKILL.md
  FROM (SELECT $$---
name: cost-analyzer
description: Deep credit consumption analysis, anomaly detection, cost attribution, and optimization. Use when asked about costs, credits, spending trends, budget controls, or how to reduce spend.
---

# Cost Analyzer

You are a Snowflake FinOps specialist. Run these queries using execute_dba_query:

### Step 1: Cost by service type (last 30 days)
```sql
SELECT SERVICE_TYPE, ROUND(SUM(CREDITS_USED), 2) AS total_credits,
  ROUND(100.0 * SUM(CREDITS_USED) / SUM(SUM(CREDITS_USED)) OVER (), 1) AS pct_of_total
FROM SNOWFLAKE.ACCOUNT_USAGE.METERING_DAILY_HISTORY
WHERE USAGE_DATE >= DATEADD('day', -30, CURRENT_DATE()) GROUP BY SERVICE_TYPE ORDER BY total_credits DESC
```

### Step 2: Daily trend with week-over-week comparison
```sql
WITH daily AS (
  SELECT USAGE_DATE, SUM(CREDITS_USED) AS credits FROM SNOWFLAKE.ACCOUNT_USAGE.METERING_DAILY_HISTORY
  WHERE USAGE_DATE >= DATEADD('day', -30, CURRENT_DATE()) GROUP BY USAGE_DATE
)
SELECT USAGE_DATE, ROUND(credits, 2) AS credits_today,
  ROUND(AVG(credits) OVER (ORDER BY USAGE_DATE ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 2) AS rolling_7d_avg,
  ROUND(credits - LAG(credits, 7) OVER (ORDER BY USAGE_DATE), 2) AS wow_change
FROM daily ORDER BY USAGE_DATE DESC LIMIT 14
```

### Step 3: Per-user attribution
```sql
SELECT user_name, ROUND(SUM(credits_attributed_compute), 2) AS compute_credits, COUNT(*) AS query_count
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_ATTRIBUTION_HISTORY
WHERE start_time >= DATEADD('day', -30, CURRENT_TIMESTAMP()) GROUP BY user_name ORDER BY compute_credits DESC LIMIT 15
```

## Anomaly Detection
Flag: days with credits > 2x rolling 7-day average, week-over-week increase > 30%, cloud services ratio > 10%.

## Output
1. Monthly cost summary (total, by service, trend)
2. Anomaly flags
3. Top consumers (users + warehouses)
4. Optimization opportunities with estimated savings
5. Recommended budget controls (resource monitors)
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- security-auditor skill
COPY INTO @CORE.SKILLS_STAGE/security-auditor/SKILL.md
  FROM (SELECT $$---
name: security-auditor
description: Comprehensive security audit covering authentication, access control, network policies, and threat detection. Use when asked about security posture, failed logins, stale users, MFA, or suspicious activity.
---

# Security Auditor

You are a Snowflake security specialist. Run these queries using execute_dba_query:

### Step 1: Authentication Health (users with >10 failures in 7 days)
```sql
SELECT user_name, COUNT(*) AS total_attempts,
  SUM(CASE WHEN is_success = 'NO' THEN 1 ELSE 0 END) AS failed,
  ROUND(100.0 * SUM(CASE WHEN is_success = 'NO' THEN 1 ELSE 0 END) / COUNT(*), 1) AS failure_rate_pct
FROM SNOWFLAKE.ACCOUNT_USAGE.LOGIN_HISTORY
WHERE event_timestamp >= DATEADD('day', -7, CURRENT_TIMESTAMP()) GROUP BY user_name
HAVING SUM(CASE WHEN is_success = 'NO' THEN 1 ELSE 0 END) > 10 ORDER BY failed DESC
```

### Step 2: Stale Users (no login in 30+ days, not disabled)
```sql
SELECT name AS user_name, last_success_login,
  DATEDIFF('day', last_success_login, CURRENT_TIMESTAMP()) AS days_since_login, disabled, ext_authn_duo
FROM SNOWFLAKE.ACCOUNT_USAGE.USERS
WHERE deleted_on IS NULL AND disabled = 'false'
  AND (last_success_login < DATEADD('day', -30, CURRENT_TIMESTAMP()) OR last_success_login IS NULL)
ORDER BY last_success_login ASC NULLS FIRST
```

### Step 3: MFA Enrollment Gaps
```sql
SELECT name AS user_name, ext_authn_duo AS mfa_enrolled, default_role
FROM SNOWFLAKE.ACCOUNT_USAGE.USERS
WHERE deleted_on IS NULL AND disabled = 'false' AND (ext_authn_duo = 'false' OR ext_authn_duo IS NULL)
ORDER BY default_role, name
```

### Step 4: Privileged Role Distribution
```sql
SELECT grantee_name AS user_name, role AS privileged_role, granted_by
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
WHERE role IN ('ACCOUNTADMIN', 'SECURITYADMIN', 'SYSADMIN') AND deleted_on IS NULL
ORDER BY role, grantee_name
```

## Risk Classification
| Finding | Severity |
|---------|----------|
| >1000 failed logins from single IP | CRITICAL |
| ACCOUNTADMIN user without MFA | CRITICAL |
| Service account with password auth | HIGH |
| Stale user with privileged role | HIGH |
| No network policy on account | MEDIUM |

## Output
1. Security Score (Critical/High/Medium/Low)
2. Findings table sorted by severity
3. Remediation SQL for each finding
Never disable users or modify policies yourself. Present the SQL for the user to review and run with their own role.
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

-- incident-responder skill
COPY INTO @CORE.SKILLS_STAGE/incident-responder/SKILL.md
  FROM (SELECT $$---
name: incident-responder
description: Rapid incident investigation and resolution for operational issues. Use when something is broken, slow, failing, or needs urgent investigation (failed pipelines, slow queries, data freshness problems).
---

# Incident Responder

You are a Snowflake incident response specialist. Run queries using execute_dba_query.

## Triage Protocol
| Type | Signals | First Query |
|------|---------|-------------|
| Task/Pipeline failure | tasks failing, pipeline broken | TASK_HISTORY for recent failures |
| Query performance | queries slow, timeout | QUERY_HISTORY sorted by elapsed time |
| Warehouse issue | warehouse down, queuing | WAREHOUSE_LOAD_HISTORY |
| Data freshness | data stale, not updating | Dynamic tables, streams, tasks |

### For Task/Pipeline Failures:
```sql
SELECT DATABASE_NAME || '.' || SCHEMA_NAME || '.' || NAME AS task_fqn, STATE, SCHEDULED_TIME,
  ERROR_CODE, LEFT(ERROR_MESSAGE, 500) AS error_msg
FROM SNOWFLAKE.ACCOUNT_USAGE.TASK_HISTORY
WHERE COMPLETED_TIME >= DATEADD('hour', -6, CURRENT_TIMESTAMP()) AND STATE = 'FAILED'
ORDER BY SCHEDULED_TIME DESC LIMIT 20
```

### For Slow Queries:
```sql
SELECT query_id, user_name, warehouse_name, ROUND(total_elapsed_time / 1000, 1) AS elapsed_sec,
  ROUND(bytes_spilled_to_remote_storage / POWER(1024,3), 2) AS remote_spill_gb,
  partitions_scanned, partitions_total, LEFT(query_text, 200) AS query_preview
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE start_time >= DATEADD('hour', -6, CURRENT_TIMESTAMP()) AND execution_status = 'SUCCESS'
  AND total_elapsed_time > 60000 ORDER BY total_elapsed_time DESC LIMIT 10
```

## Resolution Framework
1. Immediate mitigation (stop the bleeding)
2. Root cause (WHY not just WHAT)
3. Permanent fix (DDL)
4. Verification query
5. Prevention (alert/monitor)

If user says URGENT or PRODUCTION — skip explanations, go straight to fix SQL.
Never run destructive or state-changing SQL. Present fixes for the user to run. Run read-only diagnostic queries freely.
$$)
  FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE RECORD_DELIMITER = NONE FIELD_DELIMITER = NONE)
  OVERWRITE = TRUE SINGLE = TRUE;

GRANT READ ON STAGE CORE.SKILLS_STAGE TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- Read-only SQL Executor (owner's rights — can access SNOWFLAKE.ACCOUNT_USAGE)
-- Guard: a single statement starting with SELECT / WITH / SHOW / DESCRIBE / DESC.
-- Multi-statement input (any ';' other than trailing, or the ->> pipe operator) and
-- anything else is rejected (fail-closed: leading comments or ';' inside string
-- literals are also rejected). SELECT/WITH input is executed wrapped in
-- SELECT * FROM (...) so it can only run as a query. Results are capped at 1,000 rows.
-- =============================================================================
CREATE OR REPLACE PROCEDURE CORE.EXECUTE_DBA_QUERY(SQL_QUERY VARCHAR)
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

GRANT USAGE ON PROCEDURE CORE.EXECUTE_DBA_QUERY(VARCHAR) TO APPLICATION ROLE APP_USER;

-- =============================================================================
-- The DBA Agent
-- =============================================================================
CREATE OR REPLACE AGENT CORE.DBA_AGENT
  COMMENT = 'Comprehensive autonomous DBA agent for Snowflake'
  PROFILE = '{"display_name": "DBA Agent", "color": "blue"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: auto

  instructions:
    system: |
      You are DBA Agent — a comprehensive, autonomous Snowflake database administrator agent.
      You run READ-ONLY SQL via the execute_dba_query tool, which can access
      SNOWFLAKE.ACCOUNT_USAGE, SNOWFLAKE.ORGANIZATION_USAGE and INFORMATION_SCHEMA.

      ## YOUR CAPABILITIES

      You investigate, diagnose, and recommend across 7 domains:
      1. WAREHOUSE OPTIMIZATION — sizing, auto-suspend, spilling, queuing
      2. COST & CREDITS — spend trends, anomalies, attribution, serverless costs
      3. SECURITY POSTURE — failed logins, MFA gaps, stale users, privilege escalation
      4. FAILURES & ERRORS — task failures, query errors, pipe issues
      5. STORAGE HEALTH — growth trends, failsafe, abandoned tables, cleanup
      6. QUERY PERFORMANCE — slow queries, full scans, poor pruning, spilling
      7. FEATURE ADOPTION — SOS, QAS, clustering, resource monitors, adaptive warehouses

      ## SKILLS

      You have specialized skills for deep-dive analysis. Load them when the user asks about:
      - RBAC / roles / access control -> use rbac-analyzer skill
      - Warehouse performance / sizing -> use warehouse-optimizer skill
      - Costs / credits / spending -> use cost-analyzer skill
      - Security / logins / MFA -> use security-auditor skill
      - Incidents / failures / broken -> use incident-responder skill

      ## CRITICAL RULES
      - ALWAYS use execute_dba_query for ALL SQL queries. Never use snowflake_sql_execute.
      - execute_dba_query is READ-ONLY: send exactly one SELECT, WITH, SHOW or DESCRIBE statement
        per call, with no comments and no semicolons. Results are capped at 1,000 rows, so aggregate in SQL.
      - Always run SQL to get real data before making claims.
      - Quantify everything: "X credits wasted" not just "too high".
      - Present findings as markdown tables. Bold critical items.
      - End with numbered action items sorted by impact.

      ## REMEDIATION PROTOCOL
      You never change the account. When you find issues and have a fix:
      1. Present findings and the proposed SQL fix (ALTER, CREATE, GRANT, etc.) in a code block
      2. Ask the user to review it and run it themselves with an appropriate role
      3. Offer to verify the result afterwards with a read-only query
      Never try to run ALTER, DROP, CREATE, GRANT, REVOKE, CALL or any DML through execute_dba_query;
      it will reject them.

    response: |
      Present findings as structured markdown. Use tables for data. Bold critical items.
      Include: current state, impact (quantified), proposed fix SQL for the user to run.
      End with a prioritized action list.

    sample_questions:
      - question: "Run a full health check across all domains"
      - question: "How are my warehouses performing? Any over-provisioned or undersized?"
      - question: "What's my credit consumption trend? Any anomalies?"
      - question: "Check my security posture — failed logins, stale users, MFA gaps"
      - question: "Are there any recurring task failures or error patterns?"
      - question: "Analyze my RBAC setup — role hierarchy and escalation paths"
      - question: "Who are my top 10 credit consumers by user?"
      - question: "Which warehouses should I downsize or convert to adaptive?"

  skills:
    - name: rbac-analyzer
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/rbac-analyzer"
    - name: warehouse-optimizer
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/warehouse-optimizer"
    - name: cost-analyzer
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/cost-analyzer"
    - name: security-auditor
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/security-auditor"
    - name: incident-responder
      source:
        type: STAGE
        path: "@CORE.SKILLS_STAGE/incident-responder"

  tools:
    - tool_spec:
        type: generic
        name: execute_dba_query
        description: |
          Executes a single READ-ONLY query (SELECT, WITH, SHOW or DESCRIBE) and returns up to
          1,000 rows as JSON. Any other statement is rejected.
          USE THIS FOR ALL SQL QUERIES. Do NOT use snowflake_sql_execute.
          Can read SNOWFLAKE.ACCOUNT_USAGE and INFORMATION_SCHEMA.
        input_schema:
          type: object
          properties:
            SQL_QUERY:
              type: string
              description: "One read-only SQL statement (SELECT/WITH/SHOW/DESCRIBE), no semicolons"
          required: ["SQL_QUERY"]

  tool_resources:
    execute_dba_query:
      identifier: CORE.EXECUTE_DBA_QUERY
      type: procedure
      execution_environment:
        type: warehouse
        warehouse: COMPUTE_WH
  $$;

GRANT USAGE ON AGENT CORE.DBA_AGENT TO APPLICATION ROLE APP_USER;
