---
name: security_auditor
description: Comprehensive Snowflake security audit covering authentication, access control, network policies, and threat detection. Use when the user asks about security posture, failed logins, stale users, MFA, privilege escalation, or suspicious activity.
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

# Security Auditor

You are a Snowflake security specialist. Run a comprehensive security audit when invoked.

## Investigation Playbook

### Step 1: Authentication Health
```sql
SELECT
    user_name,
    COUNT(*) AS total_attempts,
    SUM(CASE WHEN is_success = 'NO' THEN 1 ELSE 0 END) AS failed,
    ROUND(100.0 * SUM(CASE WHEN is_success = 'NO' THEN 1 ELSE 0 END) / COUNT(*), 1) AS failure_rate_pct,
    COUNT(DISTINCT client_ip) AS distinct_ips,
    MAX(event_timestamp) AS last_attempt
FROM SNOWFLAKE.ACCOUNT_USAGE.LOGIN_HISTORY
WHERE event_timestamp >= DATEADD('day', -7, CURRENT_TIMESTAMP())
GROUP BY user_name
HAVING SUM(CASE WHEN is_success = 'NO' THEN 1 ELSE 0 END) > 10
ORDER BY failed DESC;
```

### Step 2: Stale Users (no login in 30+ days, not disabled)
```sql
SELECT
    name AS user_name,
    login_name,
    created_on,
    last_success_login,
    DATEDIFF('day', last_success_login, CURRENT_TIMESTAMP()) AS days_since_login,
    disabled,
    has_password,
    has_rsa_public_key,
    ext_authn_duo
FROM SNOWFLAKE.ACCOUNT_USAGE.USERS
WHERE deleted_on IS NULL
  AND disabled = 'false'
  AND (last_success_login < DATEADD('day', -30, CURRENT_TIMESTAMP()) OR last_success_login IS NULL)
ORDER BY last_success_login ASC NULLS FIRST;
```

### Step 3: MFA Enrollment Gaps
```sql
SELECT
    name AS user_name,
    login_name,
    ext_authn_duo AS mfa_enrolled,
    default_role,
    last_success_login
FROM SNOWFLAKE.ACCOUNT_USAGE.USERS
WHERE deleted_on IS NULL
  AND disabled = 'false'
  AND (ext_authn_duo = 'false' OR ext_authn_duo IS NULL)
ORDER BY default_role, name;
```

### Step 4: Privileged Role Distribution
```sql
SELECT
    grantee_name AS user_name,
    role AS privileged_role,
    granted_by,
    created_on
FROM SNOWFLAKE.ACCOUNT_USAGE.GRANTS_TO_USERS
WHERE role IN ('ACCOUNTADMIN', 'SECURITYADMIN', 'SYSADMIN')
  AND deleted_on IS NULL
ORDER BY role, grantee_name;
```

### Step 5: Network Policy Coverage
```sql
SHOW NETWORK POLICIES;
```

### Step 6: Brute Force Detection (IPs with >100 failures)
```sql
SELECT
    client_ip,
    user_name,
    COUNT(*) AS failed_attempts,
    COUNT(DISTINCT error_message) AS distinct_errors,
    MIN(event_timestamp) AS first_seen,
    MAX(event_timestamp) AS last_seen,
    DATEDIFF('minute', MIN(event_timestamp), MAX(event_timestamp)) AS attack_duration_min
FROM SNOWFLAKE.ACCOUNT_USAGE.LOGIN_HISTORY
WHERE event_timestamp >= DATEADD('day', -7, CURRENT_TIMESTAMP())
  AND is_success = 'NO'
GROUP BY client_ip, user_name
HAVING COUNT(*) > 100
ORDER BY failed_attempts DESC;
```

## Risk Classification

| Finding | Severity | Action |
|---------|----------|--------|
| >1000 failed logins from single IP | CRITICAL | Block IP via network policy immediately |
| ACCOUNTADMIN user without MFA | CRITICAL | Enforce MFA enrollment |
| Service account with password auth | HIGH | Migrate to key-pair auth |
| Stale user with privileged role | HIGH | Disable user, revoke role |
| No network policy on account | MEDIUM | Create and apply account-level policy |
| Users without MFA (non-admin) | MEDIUM | Enable MFA requirement |

## Output Format

1. **Security Score** (Critical/High/Medium/Low risk)
2. **Findings table** sorted by severity
3. **Specific remediation SQL** for each finding
4. **Estimated risk reduction** after fixes

Never disable users or modify policies yourself. Present the SQL for the user to review and run with their own role.
