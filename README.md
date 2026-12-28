# Synaphe AI

Run a bounded model and tool workflow in memory against the v0.8.18 Synaphe engine. The Haskell application supplies model context, explicitly registered tools and a validator for its proposal type.

Run `stack test` for the library tests and `verification/review.sh` to build the [scripted review app](examples/review/Main.hs) against the root source distribution. Once dependencies are installed both run offline. See the [user guide](docs/user/README.md) for the call sequence and budget rules.

The [optional Ollama adapter](ollama/README.md) uses the existing Haskell client. Its local example checks a cited proposal against a synthetic source with a three-invocation budget.

The [interrupted-call experiment](research/interrupted/README.md) runs offline with `stack test`. It shows when a bounded agent and a filing analysis can finish after a model call is interrupted.

The [provider comparison](research/receipts/README.md) records a local Ollama retrieval probe and checks OpenAI Responses and Chat Completions against the same recovery scenarios offline.
