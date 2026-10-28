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

# Multi-Agent Demo: Supervisor + Specialists (REST API)

## What this demonstrates

The Cortex Agent **REST API** lets you orchestrate multiple agents from any
language. This demo shows the **Supervisor pattern** using raw HTTP calls:

```
User Question
    ↓
Supervisor (Python — routes the question)
    ↓               ↓               ↓
POST agent:run   POST agent:run   POST agent:run
(DBA specialist) (Cost specialist) (Security specialist)
    ↓               ↓               ↓
    └───────────────┴───────────────┘
                    ↓
         Supervisor Synthesizes (POST agent:run)
                    ↓
           Final Executive Summary
```

Each specialist call is a standalone `POST /api/v2/cortex/agent:run` with
`code_toolset_all` — the agent writes its own SQL autonomously.

## Prerequisites

```bash
pip install requests pyjwt cryptography
```

Requires:
- Snowflake key-pair auth configured (rsa_key.p8)
- ACCOUNTADMIN role (for ACCOUNT_USAGE access)

## Run

```bash
# General health check (calls all 3 specialists)
python supervisor.py "Give me an overall health check"

# Targeted (routes to specific specialists)
python supervisor.py "What are my security risks?"
python supervisor.py "Why are my costs high?"
python supervisor.py "Which warehouses need attention?"
```

## Why REST API for multi-agent?

- **Language-independent** — works from Python, TypeScript, Go, Java, anything with HTTP
- **No SDK dependency** — just `requests` (or `fetch`, or `curl`)
- **Each specialist is a full Coding Agent** — writes its own SQL, self-corrects
- **You control the orchestration** — routing, parallel execution, retry logic
- **Same API as single-agent** — just called multiple times with different instructions

## License

Copyright (c) Snowflake Inc. All rights reserved.

Licensed under the Apache 2.0 license.
