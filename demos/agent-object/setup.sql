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
-- Document Intelligence Agent — Standalone Agent Object with CoCo
-- Pattern: Agent Object + Workspace Skills (shows up in CoWork)
--
-- This demo shows how to deliver custom skills to a Coding Agent (code_toolset_all)
-- using a Snowflake Workspace. Workspace mount is the supported path for custom
-- skills with code_toolset_all — stage-based skills[] are not picked up.
-- =============================================================================

USE ROLE ACCOUNTADMIN;
USE WAREHOUSE COMPUTE_WH;

-- 1. Create the database
CREATE DATABASE IF NOT EXISTS DOC_AGENT_DB;
CREATE SCHEMA IF NOT EXISTS DOC_AGENT_DB.CORE;

-- 2. Create a stage for user documents (internal, easy to upload to)
CREATE STAGE IF NOT EXISTS DOC_AGENT_DB.CORE.DOCUMENTS
  DIRECTORY = (ENABLE = TRUE)
  COMMENT = 'Upload PDFs, contracts, invoices here for the agent to analyze';

-- 3. Upload sample documents (run from SnowSQL or Snow CLI — PUT requires a local client)
--    Paths are relative to the repo root (run: snow sql -c <conn> -f demos/agent-object/setup.sql):
PUT file://demos/agent-object/sample-docs/insurancepolicy_extraction.pdf @DOC_AGENT_DB.CORE.DOCUMENTS AUTO_COMPRESS=FALSE OVERWRITE=TRUE;

-- 4. Create a workspace and upload the skill
--    Workspace-mounted skills are the supported delivery path for code_toolset_all agents.
--    The agent discovers SKILL.md files under .snowflake/cortex/skills/<skill-name>/.
--    Note: Workspaces use snow:// URIs, not @stage syntax.
CREATE WORKSPACE IF NOT EXISTS DOC_AGENT_DB.CORE.DOC_AGENT_WORKSPACE;
ALTER WORKSPACE DOC_AGENT_DB.CORE.DOC_AGENT_WORKSPACE ADD LIVE VERSION FROM LAST;

PUT file://demos/agent-object/skills/doc-processor/SKILL.md
  snow://workspace/DOC_AGENT_DB.CORE.DOC_AGENT_WORKSPACE/versions/live/.snowflake/cortex/skills/doc-processor/
  AUTO_COMPRESS=FALSE OVERWRITE=TRUE;

-- 5. Create the Document Intelligence Agent
--    The workspace mount makes skills available under .snowflake/cortex/skills/.
--    The agent auto-discovers them — no skills[] array needed.
CREATE OR REPLACE AGENT DOC_AGENT_DB.CORE.DOC_INTELLIGENCE
  COMMENT = 'Parses, extracts, and answers questions about documents using Cortex AI functions'
  PROFILE = '{"display_name": "Doc Intelligence", "color": "orange"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: auto

  instructions:
    system: |
      You are a Document Intelligence agent. You help users extract information from
      PDFs, invoices, contracts, and other documents stored in Snowflake stages.

      You have the full CoCo toolset (SQL, bash, file ops). Use these Cortex AI functions
      via snowflake_sql_execute to process documents:

      ## Key Functions

      ### AI_PARSE_DOCUMENT — Extract full text from a PDF/image
      ```sql
      SELECT AI_PARSE_DOCUMENT(
        TO_FILE('@stage_name', 'path/to/file.pdf'),
        {'mode': 'OCR'}  -- or 'LAYOUT' for structure-preserving
      ):content AS full_text;
      ```

      ### AI_EXTRACT — Extract structured fields directly from a staged file
      ```sql
      SELECT AI_EXTRACT(
        file => TO_FILE('@DOC_AGENT_DB.CORE.DOCUMENTS', '<filename>'),
        responseFormat => {
          'schema': {
            'type': 'object',
            'properties': {
              'customer_name': {'type': 'string', 'description': 'Customer or bill-to name'},
              'invoice_total': {'type': 'string', 'description': 'Total invoice amount'},
              'due_date': {'type': 'string', 'description': 'Payment due date'},
              'line_items': {'type': 'array', 'description': 'Invoice line items'}
            }
          }
        },
        scores => TRUE
      ) AS extracted;
      ```
      Read extracted values from `extracted:response:<field>` and confidence scores from `extracted:scoring:scores:<field>:score`.

      ### AI_CLASSIFY — Categorize documents
      ```sql
      SELECT AI_CLASSIFY(
        text_column,
        ['invoice', 'contract', 'policy', 'letter', 'report']
      ) AS doc_type;
      ```

      ## Available Documents
      Documents are stored at: @DOC_AGENT_DB.CORE.DOCUMENTS
      List them with: LIST @DOC_AGENT_DB.CORE.DOCUMENTS

      ## Workflow
      1. List available documents on the stage
      2. Extract structured fields directly from the staged file with AI_EXTRACT (use AI_PARSE_DOCUMENT only when full text is needed, e.g., for summarization or AI_CLASSIFY)
      3. Present findings in a clean table format
      4. Offer to extract more fields or analyze additional documents

      Always show what you extracted in a structured format (tables, key-value pairs).

    response: |
      Present extracted information as structured data (tables or key-value pairs).
      Show confidence when available. Offer to dig deeper into specific sections.

    sample_questions:
      - question: "What documents are available? List them."
      - question: "Parse the insurance policy and tell me what it covers"
      - question: "Extract the key terms from this contract - parties, dates, amounts"
      - question: "What are the coverage limits in the insurance policy?"
      - question: "Summarize this document in 5 bullet points"
      - question: "Extract all monetary amounts and dates from this PDF"

  tools:
    - tool_spec:
        type: code_toolset_all
        name: code_toolset_all

  tool_resources:
    code_toolset_all:
      permission_policy:
        type: always_allow
      workspace_mounts:
        - name: DOC_AGENT_DB.CORE.DOC_AGENT_WORKSPACE
          type: workspace
          mount_path: /workspace
  $$;

-- 6. Verify
DESCRIBE AGENT DOC_AGENT_DB.CORE.DOC_INTELLIGENCE;
