# Copyright 2026 Snowflake Inc.
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""
Multi-Agent Demo: Supervisor + Specialists via REST API
Pattern: Cortex Agent REST API — language-independent, any HTTP client

The Supervisor receives a user question, decides which specialist to call,
makes parallel REST API calls to agent:run, and synthesizes a final answer.

This uses raw HTTP calls — works from any language (Python, Node, Go, Java, etc.)

Auth: Supports PAT (recommended) or key-pair JWT. Set one of:
  - SNOWFLAKE_PAT: a Programmatic Access Token (simplest)
  - SNOWFLAKE_KEY_PATH: path to an RSA private key file (.p8)

Usage:
    export SNOWFLAKE_ACCOUNT_URL="https://<org>-<account>.snowflakecomputing.com"
    export SNOWFLAKE_PAT="<your-pat-token>"
    python supervisor.py "Give me an overall health check"
"""

import os
import sys
import time
import json
import hashlib
import base64
import requests

# === CONFIG (set via environment variables) ===
ACCOUNT_URL = os.environ.get("SNOWFLAKE_ACCOUNT_URL", "https://<your-org>-<your-account>.snowflakecomputing.com")
PAT = os.environ.get("SNOWFLAKE_PAT", "")
USER = os.environ.get("SNOWFLAKE_USER", "")
ACCOUNT = os.environ.get("SNOWFLAKE_ACCOUNT", "")
KEY_PATH = os.environ.get("SNOWFLAKE_KEY_PATH", "")


def get_auth_headers() -> dict:
    """Return auth headers using PAT (preferred) or key-pair JWT."""
    if PAT:
        return {
            "Content-Type": "application/json",
            "Accept": "text/event-stream",
            "Authorization": f"Bearer {PAT}",
        }

    if not KEY_PATH or not USER or not ACCOUNT:
        print("ERROR: Set SNOWFLAKE_PAT or (SNOWFLAKE_KEY_PATH + SNOWFLAKE_USER + SNOWFLAKE_ACCOUNT)")
        sys.exit(1)

    import jwt
    from cryptography.hazmat.primitives import serialization

    with open(KEY_PATH, 'rb') as f:
        private_key = serialization.load_pem_private_key(f.read(), password=None)

    public_key_der = private_key.public_key().public_bytes(
        serialization.Encoding.DER,
        serialization.PublicFormat.SubjectPublicKeyInfo
    )
    fingerprint = 'SHA256:' + base64.b64encode(
        hashlib.sha256(public_key_der).digest()
    ).decode('utf-8')

    qualified_user = f'{ACCOUNT}.{USER}'
    now = int(time.time())

    token = jwt.encode(
        {'iss': f'{qualified_user}.{fingerprint}', 'sub': qualified_user, 'iat': now, 'exp': now + 3600},
        private_key, algorithm='RS256'
    )
    return {
        "Content-Type": "application/json",
        "Accept": "text/event-stream",
        "Authorization": f"Bearer {token}",
        "X-Snowflake-Authorization-Token-Type": "KEYPAIR_JWT",
    }


def call_agent(prompt: str, tools: list = None, system_instruction: str = None) -> str:
    """Call the Cortex Agent REST API and return the text response."""
    headers = get_auth_headers()

    payload = {
        "messages": [
            {"role": "user", "content": [{"type": "text", "text": prompt}]}
        ],
        "models": {"orchestration": "auto"},
        "tools": tools or [{"tool_spec": {"type": "code_toolset_all", "name": "code_toolset_all"}}],
        "tool_resources": {
            "code_toolset_all": {"permission_policy": {"type": "always_allow"}}
        },
    }

    if system_instruction:
        payload["instructions"] = {"system": system_instruction}

    resp = requests.post(
        f"{ACCOUNT_URL}/api/v2/cortex/agent:run",
        headers=headers,
        json=payload,
        timeout=180
    )

    if resp.status_code != 200:
        return f"ERROR: {resp.status_code} - {resp.text[:200]}"

    # Parse SSE stream
    text_parts = []
    for line in resp.text.split('\n'):
        if line.startswith('data:'):
            try:
                event = json.loads(line[5:].strip())
                if 'text' in event and isinstance(event['text'], str):
                    text_parts.append(event['text'])
            except json.JSONDecodeError:
                pass

    return ''.join(text_parts)


# === SPECIALIST DEFINITIONS ===

SPECIALISTS = {
    "DBA": {
        "instruction": "You are a DBA specialist. Query SNOWFLAKE.ACCOUNT_USAGE to check warehouse utilization, spilling, and auto-suspend efficiency. Return a 5-line summary with top 3 findings.",
        "keywords": ["warehouse", "performance", "slow", "query", "spill", "sizing"],
    },
    "Cost": {
        "instruction": "You are a Cost specialist. Query SNOWFLAKE.ACCOUNT_USAGE to check credit trends, top consumers, and anomalies. Return a 5-line summary with savings opportunities.",
        "keywords": ["cost", "credit", "spend", "budget", "expensive", "money"],
    },
    "Security": {
        "instruction": "You are a Security specialist. Query SNOWFLAKE.ACCOUNT_USAGE to check failed logins, ACCOUNTADMIN sprawl, and MFA gaps. Return a 5-line summary with risk findings.",
        "keywords": ["security", "login", "access", "rbac", "mfa", "privilege", "role"],
    },
}


def route_question(question: str) -> list:
    """Supervisor logic: decide which specialists to call."""
    q_lower = question.lower()
    selected = []

    for name, config in SPECIALISTS.items():
        if any(kw in q_lower for kw in config["keywords"]):
            selected.append(name)

    # General questions → call all
    if not selected or any(w in q_lower for w in ["overall", "health", "check", "everything"]):
        selected = list(SPECIALISTS.keys())

    return selected


def run_specialist(name: str, question: str) -> str:
    """Run a single specialist via the REST API."""
    config = SPECIALISTS[name]
    prompt = f"{question}\n\nFocus on your specialty area. Be concise (5-10 lines max)."
    return call_agent(prompt, system_instruction=config["instruction"])


def synthesize(question: str, results: dict) -> str:
    """Supervisor synthesizes specialist reports into a final answer."""
    reports = "\n\n".join(f"--- {name} Report ---\n{report}" for name, report in results.items())

    synthesis_prompt = f"""Synthesize these specialist reports into an executive summary:

{reports}

Original question: "{question}"

Provide:
1. One-line overall assessment
2. Top 3 findings across all domains
3. Prioritized action list
4. End with: "Specialists consulted: {', '.join(results.keys())}"

Keep it to 15-20 lines."""

    return call_agent(synthesis_prompt, system_instruction="You are a Supervisor agent. Synthesize reports concisely.")


def main():
    question = " ".join(sys.argv[1:]) if len(sys.argv) > 1 else "Give me an overall health check"

    print(f"\n{'#'*60}")
    print(f"  SUPERVISOR — Multi-Agent System (REST API)")
    print(f"{'#'*60}")
    print(f"\n  Question: {question}")

    # Step 1: Route
    specialists = route_question(question)
    print(f"  Routing to: {specialists}\n")

    # Step 2: Call specialists
    results = {}
    for name in specialists:
        print(f"{'='*60}")
        print(f"  CALLING: {name} Specialist (POST /api/v2/cortex/agent:run)")
        print(f"{'='*60}")

        result = run_specialist(name, question)
        results[name] = result
        print(f"\n{result}")
        print(f"\n  [{name} complete]\n")

    # Step 3: Synthesize
    print(f"{'#'*60}")
    print(f"  SUPERVISOR — Synthesizing")
    print(f"{'#'*60}\n")

    final = synthesize(question, results)
    print(final)
    print(f"\n\n  [Done]")


if __name__ == "__main__":
    main()
