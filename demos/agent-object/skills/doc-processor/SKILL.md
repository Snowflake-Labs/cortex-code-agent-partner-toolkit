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

Use AI_EXTRACT directly on the staged file with fields appropriate to the document type (read values from `extracted:response:<field>` and confidence scores from `extracted:scoring:scores:<field>:score`):

### Insurance Policy
```sql
SELECT AI_EXTRACT(
  file => TO_FILE('@DOC_AGENT_DB.CORE.DOCUMENTS', '<filename>'),
  responseFormat => {
    'schema': {
      'type': 'object',
      'properties': {
        'policy_number': {'type': 'string', 'description': 'Insurance policy number'},
        'policyholder_name': {'type': 'string', 'description': 'Name of the policyholder'},
        'effective_date': {'type': 'string', 'description': 'Policy effective start date'},
        'expiration_date': {'type': 'string', 'description': 'Policy expiration date'},
        'premium_amount': {'type': 'string', 'description': 'Policy premium amount'},
        'coverage_types': {'type': 'array', 'description': 'Types of coverage included'},
        'coverage_limits': {'type': 'array', 'description': 'Coverage limit amounts'},
        'deductibles': {'type': 'array', 'description': 'Deductible amounts'},
        'exclusions': {'type': 'array', 'description': 'Policy exclusions'},
        'beneficiaries': {'type': 'array', 'description': 'Named beneficiaries or loss payees'}
      }
    }
  },
  scores => TRUE
) AS extracted;
```

### Invoice
```sql
SELECT AI_EXTRACT(
  file => TO_FILE('@DOC_AGENT_DB.CORE.DOCUMENTS', '<filename>'),
  responseFormat => {
    'schema': {
      'type': 'object',
      'properties': {
        'invoice_number': {'type': 'string', 'description': 'Invoice number'},
        'vendor_name': {'type': 'string', 'description': 'Vendor or seller name'},
        'invoice_date': {'type': 'string', 'description': 'Invoice issue date'},
        'due_date': {'type': 'string', 'description': 'Payment due date'},
        'line_items': {'type': 'array', 'description': 'Invoice line items'},
        'subtotal': {'type': 'string', 'description': 'Subtotal before tax'},
        'tax': {'type': 'string', 'description': 'Tax amount'},
        'total_amount': {'type': 'string', 'description': 'Total amount due'},
        'payment_terms': {'type': 'string', 'description': 'Payment terms'}
      }
    }
  },
  scores => TRUE
) AS extracted;
```

### Contract
```sql
SELECT AI_EXTRACT(
  file => TO_FILE('@DOC_AGENT_DB.CORE.DOCUMENTS', '<filename>'),
  responseFormat => {
    'schema': {
      'type': 'object',
      'properties': {
        'parties': {'type': 'array', 'description': 'Contracting parties'},
        'effective_date': {'type': 'string', 'description': 'Contract effective date'},
        'termination_date': {'type': 'string', 'description': 'Contract end or termination date'},
        'contract_value': {'type': 'string', 'description': 'Total contract value'},
        'key_obligations': {'type': 'array', 'description': 'Key contractual obligations'},
        'termination_clauses': {'type': 'array', 'description': 'Termination conditions or clauses'},
        'governing_law': {'type': 'string', 'description': 'Governing law jurisdiction'},
        'signatures': {'type': 'array', 'description': 'Signatories on the contract'}
      }
    }
  },
  scores => TRUE
) AS extracted;
```

## Step 5: Present Results

Always format output as:
1. **Document Summary** — one paragraph overview
2. **Classification** — document type with confidence
3. **Extracted Fields** — markdown table with field name, value (`extracted:response:<field>`), confidence score (`extracted:scoring:scores:<field>:score`), and notes
4. **Key Findings** — notable items (high amounts, upcoming dates, unusual clauses)

| Field | Value | Confidence | Notes |
|-------|-------|------------|-------|
| Policy Number | POL-12345 | 0.97 | Found on page 1 |
| Premium | $2,400/year | 0.89 | Due annually |
| Coverage Limit | $500,000 | 0.92 | Per occurrence |

## Step 6: Follow-up

After presenting results, offer:
- "Want me to extract additional fields?"
- "Should I compare this with another document?"
- "Want me to save these extracted fields to a Snowflake table?"
