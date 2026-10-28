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

# CoCo Partner Toolkit

Reference implementations for integrating Snowflake's Cortex Code (CoCo) into partner applications.

## Integration Patterns

![Architecture Patterns & System Boundaries](assets/architecture-patterns.png)

| Pattern | When to use | Snowflake objects? |
|---------|-------------|-------------------|
| **Coding Agent API** (REST) | Embedding in your own app, multi-agent systems | No |
| **Agent Object** | Team access via Snowflake Intelligence (CoWork), scheduling, governance | Yes (CREATE AGENT) |
| **Native App** | Distributing to other accounts / Marketplace | Yes (APPLICATION PACKAGE) |

### Decision Flow

![CoCo Agent API adoption decision flow](assets/decision-flow.png)

See the [Cortex Code Coding Agent documentation](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-coding-agent) for the full API reference.

---

## Prerequisites

- [Snowflake CLI](https://docs.snowflake.com/en/developer-guide/snowflake-cli/index) (`snow`) installed and a connection configured
- Snowflake account with **Cortex Agents** and **Coding Agent** (`code_toolset_all`) enabled
- `ACCOUNTADMIN` role (for ACCOUNT_USAGE access in DBA/security demos)
- Python 3.10+ and `pip install requests` (for Demo 1 only)

Verify your Snow CLI connection:

```bash
snow connection test -c <your-connection>
```

All `snow sql` commands below use `-c <conn>` — replace `<conn>` with your connection name throughout.

---

## Demo 1: Multi-Agent Supervisor (REST API)

A Python supervisor that orchestrates 3 specialist agents (DBA, Cost, Security) via raw HTTP calls to `POST /api/v2/cortex/agent:run`. No Snowflake objects needed.

### Setup

```bash
cd demos/multi-agent
pip install requests

# PAT auth (recommended) — generate a PAT in Snowsight > User menu > Programmatic access tokens
export SNOWFLAKE_ACCOUNT_URL="https://<your-org>-<your-account>.snowflakecomputing.com"
export SNOWFLAKE_PAT="<your-pat-token>"
```

For key-pair auth instead of PAT, set these (requires `pip install pyjwt cryptography`):

```bash
export SNOWFLAKE_USER="<your-user>"
export SNOWFLAKE_ACCOUNT="<YOUR-ORG>-<YOUR-ACCOUNT>"
export SNOWFLAKE_KEY_PATH="/path/to/rsa_key.p8"
```

### Run

```bash
# General health check (routes to all 3 specialists)
python supervisor.py "Give me an overall health check"

# Targeted (routes to specific specialist)
python supervisor.py "What are my security risks?"
python supervisor.py "Why are my costs high?"
python supervisor.py "Which warehouses need attention?"
```

---

## Demo 2: Doc Intelligence Agent (Agent Object + Workspace Skills)

A standalone Coding Agent that parses PDFs using Cortex AI functions (`AI_PARSE_DOCUMENT`, `AI_EXTRACT`, `AI_CLASSIFY`). Custom skills are delivered via a Snowflake Workspace mount.

### Deploy

Run from the repo root. `setup.sql` creates the database, stage and workspace, uploads the sample PDF and the skill, and creates the agent:

```bash
snow sql -c <conn> -f demos/agent-object/setup.sql
```

### Test

```sql
-- Via SQL
SELECT SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
  'DOC_AGENT_DB.CORE.DOC_INTELLIGENCE',
  $${"messages": [{"role": "user", "content": [{"type": "text", "text": "What documents are available?"}]}]}$$
);

-- Or open Snowflake Intelligence (CoWork) and chat with "Doc Intelligence"
```

### Key Concept: Workspace Skills

`code_toolset_all` agents discover skills from workspace mounts at `.snowflake/cortex/skills/<skill-name>/SKILL.md`. The agent spec mounts the workspace via `workspace_mounts` under `tool_resources`:

```yaml
tool_resources:
  code_toolset_all:
    workspace_mounts:
      - name: DOC_AGENT_DB.CORE.DOC_AGENT_WORKSPACE
        type: workspace
        mount_path: /workspace
```

---

## Demo 3: DBA Agent (Native App)

A full-featured DBA agent with 5 custom skills, distributed as a Native App. Uses an owner's-rights SQL procedure to access `SNOWFLAKE.ACCOUNT_USAGE` — no `code_toolset_all` needed.

![Distribute expertise through Marketplace](assets/native-app-marketplace.png)

![Agent spec and RCR workaround](assets/native-app-agent-spec.png)

**Skills:** RBAC Analyzer, Cost Analyzer, Security Auditor, Warehouse Optimizer, Incident Responder

### Deploy

```bash
# 1. Create the application package
snow sql -c <conn> -q "
  USE ROLE ACCOUNTADMIN;
  CREATE APPLICATION PACKAGE IF NOT EXISTS DBA_AGENT_PKG
    DISTRIBUTION = INTERNAL
    ENABLE_RELEASE_CHANNELS = FALSE;
  CREATE SCHEMA IF NOT EXISTS DBA_AGENT_PKG.SRC;
  CREATE STAGE IF NOT EXISTS DBA_AGENT_PKG.SRC.FILES;
"

# 2. Upload manifest and setup script to the package stage
snow stage copy demos/native-app/manifest.yml \
  @DBA_AGENT_PKG.SRC.FILES/ -c <conn>
snow stage copy demos/native-app/scripts/setup_script.sql \
  @DBA_AGENT_PKG.SRC.FILES/scripts/ -c <conn>

# 3. Create a version and install the app
snow sql -c <conn> -q "
  ALTER APPLICATION PACKAGE DBA_AGENT_PKG
    ADD VERSION v1 USING '@DBA_AGENT_PKG.SRC.FILES';
  DROP APPLICATION IF EXISTS DBA_AGENT_APP CASCADE;
  CREATE APPLICATION DBA_AGENT_APP
    FROM APPLICATION PACKAGE DBA_AGENT_PKG USING VERSION v1;
"

# 4. Grant access (consumer step)
snow sql -c <conn> -q "
  GRANT IMPORTED PRIVILEGES ON DATABASE SNOWFLAKE TO APPLICATION DBA_AGENT_APP;
"
```

### Test

```sql
-- Via SQL
SELECT SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
  'DBA_AGENT_APP.CORE.DBA_AGENT',
  $${"messages": [{"role": "user", "content": [{"type": "text", "text": "How many users have ACCOUNTADMIN?"}]}]}$$
);

-- Or open CoWork and chat with "DBA Agent"
```

### Key Concept: Read-Only Owner's-Rights Procedure

Inside a Native App, `snowflake_sql_execute` can't access shared databases like `SNOWFLAKE.ACCOUNT_USAGE` because of Restricted Caller's Rights. The workaround is a small owner's-rights procedure exposed as a `type: generic` tool. The procedure runs with the app's privileges and its input comes from an LLM, so it is **locked down to read-only**:

```sql
CREATE PROCEDURE CORE.EXECUTE_DBA_QUERY(SQL_QUERY VARCHAR)
RETURNS VARCHAR
LANGUAGE SQL
AS $$
DECLARE
    stmt VARCHAR;
    first_kw VARCHAR;
BEGIN
    stmt := REGEXP_REPLACE(TRIM(NVL(:SQL_QUERY, '')), '[;\\s]+$', '');
    first_kw := UPPER(REGEXP_SUBSTR(:stmt, '^[A-Za-z]+'));
    -- One statement only (no ';' or ->> pipe), and it must be a read
    IF (:stmt = '' OR CONTAINS(:stmt, ';') OR CONTAINS(:stmt, '->>')
        OR :first_kw IS NULL
        OR :first_kw NOT IN ('SELECT', 'WITH', 'SHOW', 'DESCRIBE', 'DESC')) THEN
        RETURN '{"error": "Rejected: only a single read-only statement is allowed."}';
    END IF;
    IF (:first_kw IN ('SELECT', 'WITH')) THEN
        stmt := 'SELECT * FROM (' || :stmt || '\n) LIMIT 1000';  -- can only run as a query
    END IF;
    LET rs RESULTSET := (EXECUTE IMMEDIATE :stmt);
    LET qid VARCHAR := SQLID;  -- block-local; LAST_QUERY_ID() is unreliable under concurrent calls
    LET res VARCHAR;
    SELECT ARRAY_AGG(OBJECT_CONSTRUCT(*))::VARCHAR INTO :res
    FROM (SELECT * FROM TABLE(RESULT_SCAN(:qid)) LIMIT 1000);
    RETURN NVL(:res, '[]');
END;
$$;
```

The agent writes SQL on its own and routes it through this procedure, but it can only read. When it finds something to fix, it shows the SQL for the user to review and run with their own role.

> **Security caveat:** don't ship an owner's-rights procedure that runs arbitrary caller-supplied SQL. The keyword guard is one layer of defense. The real boundary is the privileges the app holds, so grant the app only the read access it needs (here, `IMPORTED PRIVILEGES` on `SNOWFLAKE` for ACCOUNT_USAGE). For production use, prefer fixed, parameterized procedures, one per query pattern.

---

## Demo 4: FSI Stress Test Agent (Native App)

An autonomous stress-testing agent for financial services — Monte Carlo simulation, Basel III/IV regulatory capital analysis, risk limit breach detection.

### Deploy

```bash
# 1. Create the application package
snow sql -c <conn> -q "
  USE ROLE ACCOUNTADMIN;
  CREATE APPLICATION PACKAGE IF NOT EXISTS FSI_STRESS_TEST_PKG
    DISTRIBUTION = INTERNAL
    ENABLE_RELEASE_CHANNELS = FALSE;
  CREATE SCHEMA IF NOT EXISTS FSI_STRESS_TEST_PKG.SRC;
  CREATE STAGE IF NOT EXISTS FSI_STRESS_TEST_PKG.SRC.FILES;
"

# 2. Upload manifest and setup script
snow stage copy demos/native-app-fsi/manifest.yml \
  @FSI_STRESS_TEST_PKG.SRC.FILES/ -c <conn>
snow stage copy demos/native-app-fsi/scripts/setup_script.sql \
  @FSI_STRESS_TEST_PKG.SRC.FILES/scripts/ -c <conn>

# 3. Create a version and install the app
snow sql -c <conn> -q "
  ALTER APPLICATION PACKAGE FSI_STRESS_TEST_PKG
    ADD VERSION v1 USING '@FSI_STRESS_TEST_PKG.SRC.FILES';
  DROP APPLICATION IF EXISTS FSI_STRESS_TEST_APP CASCADE;
  CREATE APPLICATION FSI_STRESS_TEST_APP
    FROM APPLICATION PACKAGE FSI_STRESS_TEST_PKG USING VERSION v1;
"

# 4. Generate synthetic consumer portfolio data
snow sql -c <conn> -f demos/native-app-fsi/scripts/consumer_setup.sql
```

### Test

```sql
SELECT SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
  'FSI_STRESS_TEST_APP.CORE.PORTFOLIO_STRESS_TESTER',
  $${"messages": [{"role": "user", "content": [{"type": "text", "text": "What stress scenarios are available?"}]}]}$$
);

-- Or open CoWork and chat with "Portfolio Stress Tester"
```

---

## Project Structure

```
coco-partner-toolkit/
├── README.md
├── LICENSE
├── .gitignore
├── assets/
│   ├── architecture-patterns.png
│   ├── decision-flow.png
│   ├── native-app-marketplace.png
│   └── native-app-agent-spec.png
└── demos/
    ├── multi-agent/                # Demo 1: REST API multi-agent supervisor
    │   ├── supervisor.py
    │   └── README.md
    ├── agent-object/               # Demo 2: Agent Object + Workspace Skills
    │   ├── setup.sql
    │   ├── sample-docs/
    │   │   └── insurancepolicy_extraction.pdf   # synthetic sample policy
    │   └── skills/
    │       └── doc-processor/SKILL.md
    ├── native-app/                 # Demo 3: Native App DBA Agent
    │   ├── manifest.yml
    │   ├── scripts/setup_script.sql
    │   └── skills/                 # Reference SKILL.md files
    │       ├── rbac_analyzer/SKILL.md
    │       ├── cost_analyzer/SKILL.md
    │       ├── security_auditor/SKILL.md
    │       ├── warehouse_optimizer/SKILL.md
    │       └── incident_responder/SKILL.md
    └── native-app-fsi/             # Demo 4: Native App FSI Stress Test
        ├── manifest.yml
        ├── README.md
        └── scripts/
            ├── setup_script.sql
            └── consumer_setup.sql
```

---

## Cleanup

```bash
# Demo 2
snow sql -c <conn> -q "
  DROP AGENT IF EXISTS DOC_AGENT_DB.CORE.DOC_INTELLIGENCE;
  DROP WORKSPACE IF EXISTS DOC_AGENT_DB.CORE.DOC_AGENT_WORKSPACE;
  DROP DATABASE IF EXISTS DOC_AGENT_DB;
"

# Demo 3
snow sql -c <conn> -q "
  DROP APPLICATION IF EXISTS DBA_AGENT_APP CASCADE;
  DROP APPLICATION PACKAGE IF EXISTS DBA_AGENT_PKG;
"

# Demo 4
snow sql -c <conn> -q "
  DROP APPLICATION IF EXISTS FSI_STRESS_TEST_APP CASCADE;
  DROP APPLICATION PACKAGE IF EXISTS FSI_STRESS_TEST_PKG;
  DROP DATABASE IF EXISTS CONSUMER_PORTFOLIO_DB;
"
```

---

## Repository Owner

- **Owner:** Naveen Alan Thomas (naveenalan.thomas@snowflake.com / [@naveenalan-thomas_snow](https://github.com/naveenalan-thomas_snow))
- **Questions & issues:** Open a GitHub issue, or email the owner

## Sample Data

The insurance policy PDF in `demos/agent-object/sample-docs/` is synthetic and describes a fictitious company and policyholder. Demo 4's consumer portfolio data is generated synthetically by `consumer_setup.sql`; its credit-rating transitions, default probabilities and LGDs are illustrative values, and its regulatory reference docs are summaries written for the demo (not official regulatory texts).

## License

Copyright (c) Snowflake Inc. All rights reserved.

Licensed under the Apache 2.0 license.
