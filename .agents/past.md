# Decision history

- 2026-12-25 — [Synaphe #6](https://github.com/black-belt-badger/synaphe/issues/6) assigns this repository responsibility for agent behaviour and provider integrations so workflows can run without AI. [Issue #1](https://github.com/black-belt-badger/synaphe-ai/issues/1) establishes the Stack scaffold.

## First AI workflow

Issue #3 introduces a shared invocation budget for model and tool requests. The scripted downstream caller establishes the contract for the first provider adapter.

## Local Ollama qualification

Issue #4 verified the first native Ollama adapter using the existing Haskell client. The synthetic review completed with one read-only tool and two model calls. The [adapter guide](../ollama/README.md) records the model digest, versions and command.
