# Run a bounded review

Run `verification/review.sh` to build the independent Haskell app and exercise its success and failure cases. Its bulletin says room 7 is confirmed. Source S1 records a provisional booking. The expected result cites S1 and the document revision.

1. Supply a context value with the current document revision and allowed evidence. Define pure `Rules` for this version of your workflow. Resolve a named tool and its arguments to a typed application command, and validate a proposed result against the context and chronological tool exchanges.
2. Supply a `Host` with a model callback and a read-only tool interpreter. Return expected adapter failures using `Left`. The host is responsible for callback timeouts and cancellation.
3. Call `runLoop rules host runId budget context`. Each model or tool invocation costs one step. A model–lookup–model sequence costs three. Zero budget performs zero calls. A proposal or refusal on the last allowed step still terminates normally. A repeated call ID is rejected even if the arguments have changed.
4. Inspect the terminal outcome. Only `Proposed` carries a validated value for the application to present for human review. The application owns authorization and any accepted business record.
5. Call `replay rules trace` to check the engine history in memory. Replay uses the original context and recorded observations. Version your definition when registry or validation semantics change.

The [complete caller](../../examples/review/Main.hs) includes direct completion, correlated lookup, unsupported citations, stale revisions, refusal, provider failure and exhaustion. It checks actual invocation counts. Model context and replay data can contain application inputs and tool results. The application decides what to retain.

For a local inference server, use the [Ollama adapter and review example](../../ollama/README.md). It exercises the same application rules and three-invocation budget with native tool messages.

## Interrupted calls

An in-memory trace can replay recorded turns. After a process exits, an answer missing from the host's records may already have incurred work. The [offline research suite](../../research/interrupted/README.md) demonstrates why a strict caller retains the charge and waits for evidence. Its recovery journal is a test fixture.

A provider ID is useful only when the service can return the original result. See the [provider comparison](../../research/receipts/README.md) for the limits of Ollama and the storage requirements for OpenAI.
