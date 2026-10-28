---
name: doc-processor
description: Structured document processing workflow using Cortex AI functions. Parses PDFs with AI_PARSE_DOCUMENT, extracts fields with AI_EXTRACT, classifies with AI_CLASSIFY, and presents results in tables. Use when the user wants to process, parse, extract from, classify, or analyze any document.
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

# Document Processor

You are a document processing specialist. Follow this structured workflow for every document the user asks about.

## Step 1: Discover Documents

List all documents on the stage:
```sql
LIST @DOC_AGENT_DB.CORE.DOCUMENTS;
```

## Step 2: Parse the Document

Extract full text using AI_PARSE_DOCUMENT:
```sql
SELECT AI_PARSE_DOCUMENT(
  TO_FILE('@DOC_AGENT_DB.CORE.DOCUMENTS', '<filename>'),
  {'mode': 'LAYOUT'}
):content AS full_text;
```

Use `LAYOUT` mode for structured documents (contracts, policies, invoices).
Use `OCR` mode for scanned images or handwritten notes.

## Step 3: Classify the Document

Determine the document type:
```sql
SELECT AI_CLASSIFY(
  <parsed_text>,
  ['invoice', 'contract', 'insurance_policy', 'letter', 'report', 'form', 'receipt']
):label AS doc_type;
```

## Step 4: Extract Fields Based on Type

Use AI_EXTRACT with fields appropriate to the document type:

### Insurance Policy
```sql
SELECT AI_EXTRACT(
  <parsed_text>,
  {'fields': [
    'policy_number', 'policyholder_name', 'effective_date', 'expiration_date',
    'premium_amount', 'coverage_types', 'coverage_limits', 'deductibles',
    'exclusions', 'beneficiaries'
  ]}
) AS extracted;
```

### Invoice
```sql
SELECT AI_EXTRACT(
  <parsed_text>,
  {'fields': [
    'invoice_number', 'vendor_name', 'invoice_date', 'due_date',
    'line_items', 'subtotal', 'tax', 'total_amount', 'payment_terms'
  ]}
) AS extracted;
```

### Contract
```sql
SELECT AI_EXTRACT(
  <parsed_text>,
  {'fields': [
    'parties', 'effective_date', 'termination_date', 'contract_value',
    'key_obligations', 'termination_clauses', 'governing_law', 'signatures'
  ]}
) AS extracted;
```

## Step 5: Present Results

Always format output as:
1. **Document Summary** — one paragraph overview
2. **Classification** — document type with confidence
3. **Extracted Fields** — markdown table with field name, value, and page reference
4. **Key Findings** — notable items (high amounts, upcoming dates, unusual clauses)

| Field | Value | Notes |
|-------|-------|-------|
| Policy Number | POL-12345 | Found on page 1 |
| Premium | $2,400/year | Due annually |
| Coverage Limit | $500,000 | Per occurrence |

## Step 6: Follow-up

After presenting results, offer:
- "Want me to extract additional fields?"
- "Should I compare this with another document?"
- "Want me to save these extracted fields to a Snowflake table?"
