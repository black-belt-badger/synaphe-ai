# Current state

Synaphe AI provides a bounded in-memory model and tool workflow against the public Synaphe v0.8.18 engine. Application code supplies context, allowed tool decoding, the read-only interpreter and proposal validation. The separate scripted caller exercises model and tool failures, reviewable results, budget limits and deterministic replay. See the [user guide](../docs/user/README.md).

The optional local Ollama package maps native chat turns onto this loop through the existing Haskell client. The [adapter guide](../ollama/README.md) includes offline and live verification.

The [interrupted-call tests](../research/interrupted/README.md) compare a scripted provider with and without recoverable final answers. The SQLite journal and receipt lookup exist only in the research suite.

The [provider research](../research/receipts/README.md) includes a loopback Ollama probe and offline OpenAI receipt checks. The public library and Ollama adapter do not recover lost model answers by ID.

[Issue #13](../research/qualification/README.md) exercises stored OpenAI background Responses across process restarts with a separate research probe.
