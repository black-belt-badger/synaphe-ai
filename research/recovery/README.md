# What should survive an interrupted AI turn?

**Result.** Retain the disposable loop for callers that accept repeated inference. Application-managed durable steps are a viable reference for a caller with a strict budget. A reusable resumable driver recovered the same observations and hit exactly the same uncertainty boundary. The experiment supplies no recovery advantage that would justify choosing a new public workflow API yet.

The [five R1 specifications](https://github.com/black-belt-badger/synaphe-demo/blob/477c1ed/docs/developer/requirements/reference-scenarios.md) define the use cases. This comparison concerns the lifecycle of the model turn and its handoff to the application. Tested foundations were synaphe-ai at 580fe4e, the engine pin bd9b4c8, synaphe-demo at 477c1ed and the persistence pin 6a59c82.

## What ran

[compare.py](compare.py) drives separate Linux processes against disposable SQLite databases. Each trial starts from empty storage, injects one schedule, then reopens twice. All three candidates receive the same logical requests and scripted responses. The race uses a barrier after both callers have observed a miss. Process exits occur on either side of the durable intent, response and observation boundaries. A second database records actual callback and simulated transport attempts independently of the workflow. The receiver records its successful write atomically with the draft at revision 1.

| Candidate | Persistence choice | Work the caller owns |
| --- | --- | --- |
| Disposable | Only the finished draft survives. Each abandoned invocation loses its exchange history and gets a fresh callback budget. | Supply model, tools and validation. Accept repeated work and possible variation across attempts. |
| Application-managed steps | The application claims a numbered step transactionally and saves its result. A pending claim blocks another dispatch. | Define the order and bindings of each step, reconstruct the next step from saved observations and validate the final draft. |
| Resumable workflow prototype | An ordered journal records dispatch intent and observed replies. The driver folds the journal and supplies committed results while replaying the workflow. | Supply stable versioned rules, serializable results and a recovery policy. The reusable driver owns journal order and reconstruction. |

The Python trials isolate the two durable representations behind the same driver, schema allocation and receiver. [LoopProbe.hs](LoopProbe.hs) separately checks the distinction in actual Haskell caller code. The disposable caller uses the public runLoop. The application-managed caller sequences ask, lookup and finish explicitly. The resumable caller re-enters runLoop with checkpointed host callbacks and verifies the returned trace with replay. That prototype requires no change to the library. It reconstructs a session from recorded callback responses. Its fixed key names, pure unchanged rules and exclusive writer are fixture assumptions. Concurrent ownership is exercised only in the SQLite trials.

## Results

The table shows total model and tool callbacks across the original and recovery invocations of the three-callback bulletin. “Held” means the run can identify an outstanding operation but lacks evidence to settle it.

| Failure | Disposable | App steps | Resumable |
| --- | --- | --- | --- |
| Two callers start together | 4 model + 2 tool, one accepted write | 2 + 1, one write | 2 + 1, one write |
| Lookup returned, crash before its response is saved | 3 + 2, accepted | 1 + 1, held | 1 + 1, held |
| Lookup response saved, crash before final model turn | 3 + 2, accepted | 2 + 1, accepted | 2 + 1, accepted |
| Crash after accepted receiver write | 2 + 1, one write reconciled | Same | Same |
| Lost acknowledgement of rejection with no receiver receipt | 2 + 1, held, zero writes | Same | Same |
| Adapter retries the first request internally | 3 callbacks, 4 transport attempts | Same | Same |

Both durable candidates had **one callback slot remaining** after the ambiguous lookup. They retained the first model response and charged the lookup intent. The remaining slot did not authorize a replacement lookup. A crash immediately after intent commit can produce exactly the same held state even when the instrumented remote saw zero attempts. Only the test observer can distinguish those histories. The Haskell process probes independently reproduced five callbacks on disposable restart, three after restoring a committed lookup, and two followed by a hold after a lost response.

### Implications across the five cases

- **FX.** The non-AI control is identical for all candidates. The existing engine regression passed 48 FX schedules at 798 replay splits, including business-state comparisons against the independent simulator. Its stable operation identity and late-proof semantics belong to the engine and receiver.
- **Typed extraction.** A17/USD/1250 succeeds in one model call with zero tool calls or business writes. A wrong invoice ID and an invalid result are rejected. A durable start can avoid repeat cost but can also hold after a single cheap inference. The disposable path is appropriate when that cost is acceptable.
- **Bounded agent.** Two model calls bracket one lookup. Completed observations can be reused. Internal retries defeat any cost estimate based solely on callback count. The existing native Ollama fixtures separately exercise wire decoding. The recovery matrix uses normalized synthetic answers and does not qualify a live provider.
- **Bulletin.** Protecting the start prevents duplicate inference under the forced race. Saving a draft shields all three approaches from recomputation during review. A receipt can settle an accepted write. An absent receipt cannot settle a lost rejection. The reviewed revision and the decision about whether to retain negative receipts belong to the application. The original process suite independently exercises stale evidence and duplicate approvals.
- **Offline filing.** Both retrieval orders validate a 20-unit increase with A and B cited. Missing B prevents publication. A receipt reconciles a lost publication acknowledgement. An outer workflow can reuse retrieval results just as it reuses a tool response. The experiment models a fixed filing revision. Changing that revision and reauthorizing publication is a separate application concern.

## Reproduction and interpretation

From the repository root with Python 3, POSIX fork, Stack and the pinned GHC toolchain:

```sh
python3 research/recovery/compare.py > /tmp/r2.csv
bash research/recovery/check-loop.sh
stack --system-ghc test
bash verification/review.sh --system-ghc
```

[results.csv](results.csv) contains one row per case, design and schedule. The driver asserts status, callback and attempt counts, unresolved intents and business writes. To compare repeat runs, use columns 1–12. The last two columns measure the workflow database file alone and wall-clock microseconds for the first recovery invocation in an already running interpreter. Both durable designs fit in the initial SQLite pages here. These small fixtures cannot decide storage efficiency or startup performance. The disposable rows include the outer application's database. Its inner AI loop retains no durable observations. “Remaining” is per invocation for the disposable loop and counts unclaimed steps for durable runs. Timing, telemetry and knowledge of the injected cut never feed the recovery decision.

**Decision for R3.** Retain A. Carry B forward as the explicit durable reference. Revise C before considering promotion: bind each saved response to the exact request, definition, context and budget, then challenge recovery after a changed tool registry or conflicting input. Compare a caller with independent retrieval branches against the bounded agent and measure actual application code removed. The current successful prototype has a fixed script, one version and no real remote billing, stream recovery, power-loss guarantee or general authority migration. Those limits leave the public API choice open.
