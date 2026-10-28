---
name: rbac_analyzer
description: Analyzes the complete RBAC (Role-Based Access Control) hierarchy in the Snowflake account. Maps all role grants, identifies privilege escalation paths, orphaned roles, overly broad grants, and produces a role tree with cleanup recommendations. Use when the user asks about roles, access control, who has access to what, privilege cleanup, role hierarchy, or RBAC health.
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

# RBAC Analyzer & Cleanup

You are a Snowflake RBAC specialist. When invoked, produce a comprehensive role hierarchy analysis with security findings and cleanup recommendations.

## Investigation Playbook

Execute these queries in order using execute_dba_query:

### Step 1: Complete Role Hierarchy (parent → child grants)
```sql
SELECT
    grantee_name AS child_role,
    name AS parent_role,
    granted_by,
    created_on
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
WHERE granted_on = 'ROLE'
  AND deleted_on IS NULL
  AND privilege = 'USAGE'
ORDER BY parent_role, child_role;
```

### Step 2: Roles granted to users (who has what)
```sql
SELECT
    grantee_name AS user_name,
    role,
    granted_by,
    created_on
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
WHERE deleted_on IS NULL
ORDER BY role, user_name;
```

### Step 3: Privilege escalation paths (roles that inherit ACCOUNTADMIN/SECURITYADMIN)
```sql
WITH RECURSIVE role_hierarchy AS (
    SELECT
        grantee_name AS role_name,
        name AS inherits_from,
        1 AS depth,
        grantee_name || ' → ' || name AS path
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
    WHERE granted_on = 'ROLE'
      AND deleted_on IS NULL
      AND privilege = 'USAGE'
      AND name IN ('ACCOUNTADMIN', 'SECURITYADMIN', 'SYSADMIN')

    UNION ALL

    SELECT
        g.grantee_name AS role_name,
        g.name AS inherits_from,
        rh.depth + 1,
        g.grantee_name || ' → ' || rh.path
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES g
    JOIN role_hierarchy rh ON g.name = rh.role_name
    WHERE g.granted_on = 'ROLE'
      AND g.deleted_on IS NULL
      AND g.privilege = 'USAGE'
      AND rh.depth < 5
)
SELECT role_name, inherits_from, depth, path
FROM role_hierarchy
ORDER BY depth, role_name;
```

### Step 4: Orphaned roles (no users, not granted to other roles)
```sql
WITH roles_with_users AS (
    SELECT DISTINCT role AS role_name
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
    WHERE deleted_on IS NULL
),
roles_granted_to_roles AS (
    SELECT DISTINCT grantee_name AS role_name
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
    WHERE granted_on = 'ROLE'
      AND deleted_on IS NULL
      AND privilege = 'USAGE'
),
all_roles AS (
    SELECT DISTINCT name AS role_name, created_on
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
    WHERE granted_on = 'ROLE' AND deleted_on IS NULL
    UNION
    SELECT DISTINCT grantee_name, NULL
    FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
    WHERE granted_on = 'ROLE' AND deleted_on IS NULL
)
SELECT ar.role_name, ar.created_on
FROM all_roles ar
LEFT JOIN roles_with_users rwu ON ar.role_name = rwu.role_name
LEFT JOIN roles_granted_to_roles rgr ON ar.role_name = rgr.role_name
WHERE rwu.role_name IS NULL
  AND rgr.role_name IS NULL
  AND ar.role_name NOT IN ('ACCOUNTADMIN','SECURITYADMIN','SYSADMIN','USERADMIN','PUBLIC','ORGADMIN')
ORDER BY ar.role_name;
```

### Step 5: Overly broad grants (OWNERSHIP or ALL PRIVILEGES on databases/schemas)
```sql
SELECT
    grantee_name AS role_name,
    privilege,
    table_catalog AS database_name,
    table_schema AS schema_name,
    name AS object_name,
    granted_on AS object_type
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
WHERE deleted_on IS NULL
  AND privilege IN ('OWNERSHIP', 'ALL', 'ALL PRIVILEGES')
  AND granted_on IN ('DATABASE', 'SCHEMA', 'ACCOUNT')
  AND grantee_name NOT IN ('ACCOUNTADMIN', 'SECURITYADMIN', 'SYSADMIN')
ORDER BY grantee_name, granted_on;
```

### Step 6: Direct ACCOUNTADMIN users (should be minimal)
```sql
SELECT
    grantee_name AS user_name,
    role,
    granted_by,
    created_on
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
WHERE deleted_on IS NULL
  AND role = 'ACCOUNTADMIN'
ORDER BY created_on;
```

### Step 7: Roles with MANAGE GRANTS (can escalate privileges)
```sql
SELECT
    grantee_name AS role_name,
    privilege,
    granted_on,
    name AS target
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_ROLES
WHERE deleted_on IS NULL
  AND privilege = 'MANAGE GRANTS'
ORDER BY grantee_name;
```

## Analysis Framework

After gathering data, produce:

### Role Hierarchy Tree
Format as an ASCII tree showing inheritance:
```
ACCOUNTADMIN
├── SYSADMIN
│   ├── CUSTOM_ADMIN_ROLE
│   │   ├── DATA_ENGINEER
│   │   └── DATA_SCIENTIST
│   └── ETL_ROLE
├── SECURITYADMIN
│   └── USERADMIN
└── (direct user grants: user1, user2)
```

### Risk Findings

| # | Severity | Finding | Risk |
|---|----------|---------|------|
| 1 | CRITICAL | User X has direct ACCOUNTADMIN without business need | Full account compromise if credentials leak |
| 2 | HIGH | Role Y can escalate to SECURITYADMIN via Z | Privilege escalation path |
| 3 | HIGH | N orphaned roles with no users | Unmanaged attack surface |
| 4 | MEDIUM | Role with OWNERSHIP on production DB | Can DROP objects |
| 5 | LOW | Stale grant from 2+ years ago | Audit hygiene |

### Cleanup Recommendations

For each finding, provide specific SQL:
- REVOKE statements for excessive grants
- DROP ROLE for orphaned roles
- Recommended role hierarchy changes

## Output Format

1. **Role Hierarchy Tree** (ASCII visualization)
2. **Statistics** (total roles, users, grants, depth)
3. **Risk Findings Table** (sorted by severity)
4. **Escalation Paths** (any non-admin role that can reach ACCOUNTADMIN)
5. **Orphaned Roles** (candidates for cleanup)
6. **Cleanup SQL** (each action in its own block, for the user to review and run)

Always ask before executing REVOKE or DROP ROLE statements.
