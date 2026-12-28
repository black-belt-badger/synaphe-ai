# Decision history

- 2026-12-25 — [Synaphe #6](https://github.com/black-belt-badger/synaphe/issues/6) assigns this repository responsibility for agent behaviour and provider integrations so workflows can run without AI. [Issue #1](https://github.com/black-belt-badger/synaphe-ai/issues/1) establishes the Stack scaffold.

## First AI workflow

Issue #3 introduces a shared invocation budget for model and tool requests. The scripted downstream caller establishes the contract for the first provider adapter.

## Local Ollama qualification

Issue #4 verified the first native Ollama adapter using the existing Haskell client. The synthetic review completed with one read-only tool and two model calls. The [adapter guide](../ollama/README.md) records the model digest, versions and command.

## Interruptions inside model calls

[Issue #9](https://github.com/black-belt-badger/synaphe-ai/issues/9) compared three model positions across seven interruption boundaries. An unsent intent and a lost opaque answer left identical client records. A matching provider receipt recovered six more schedules without repeating any invocation. Keep the public loop lightweight while real adapter guarantees remain unknown. [Evidence and limits](../research/interrupted/README.md)

## Retrieving a model answer

[Issue #11](https://github.com/black-belt-badger/synaphe-ai/issues/11) found that Ollama 0.40.17 issued compatibility IDs but both immediate result lookups returned 404. OpenAI documents retrieval for stored results. Offline checks showed that the original ID, the matching request and a supported terminal answer can continue both callers without repeating attempts. Keep this policy experimental until a real OpenAI project has been qualified. [Sources and controls](../research/receipts/README.md)

## Live OpenAI background retrieval

[Issue #13](../research/qualification/README.md) recovered the original inputs and status for all three interrupted requests. Each remained in progress beyond ten minutes. Keep recovery by ID conditional on a validated terminal result.
