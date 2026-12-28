# Bounded review with local Ollama

From this directory, run `stack run ollama-review -- --fixtures` for the offline checks. Run `stack run ollama-review -- MODEL` with a locally installed, tool-capable model served on the client's default loopback origin. The example sends only the synthetic bulletin prompt and the result of its in-memory lookup.

The budget is three invocations. On the first turn the native chat request advertises one tool, `lookup`. The app decodes its JSON argument into a source ID and calls the same registry used in the scripted example. The second model call includes the assistant's tool request and the corresponding tool-role response, and asks for a JSON proposal. The application validates revision, citation and statement against its own source. The check requires two model calls, one tool call, a validated proposal and deterministic replay.

The adapter uses the pinned Haskell client to execute a complete native chat request. It returns typed client failures with phase and remote outcome, and reports malformed final content, truncation, unexpected roles or multiple simultaneous calls. The bounded host records a diagnostic in its existing provider-failure outcome. A native call ID is preserved on the wire. For responses without IDs the loop uses a turn-local identifier and the subsequent native tool message correlates by name. One outstanding tool per turn keeps that correlation unambiguous.

The core loop and scripted app build with the repository's root Stack plan. The optional adapter uses the Stack plan in this directory.

## Local verification on 28 December 2026

Ollama server `0.40.17` served `qwen3.5:4b-q4_K_M`, digest `d8b0f5e9760cd1682034f292d7ef72ec46f432149be0df7574bf2d6e92e38c04`. The client was `ollama-client-0.1.0.0` with `ollama-api-0.1.3.0`. The sample used temperature 0, disabled thinking and requested 4,096 context tokens.

```sh
cd ollama
stack run ollama-review -- qwen3.5:4b-q4_K_M
```

The live run returned `(Proposed (Proposal 4 "S1" "provisional"),(2,1))`. The counts are model calls followed by tool calls. The executable checked the typed revision, evidence ID, source value, callback counts and replay. This records one successful local run. The offline checks cover disallowed and repeated tools, malformed and truncated answers, timeout, transport failure, unsupported citation and a successful correlated lookup.
