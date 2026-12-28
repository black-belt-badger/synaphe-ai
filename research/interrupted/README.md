# What can survive an interrupted model call?

A caller can reuse a saved observation or fetch the **final answer for the exact request** from a provider that retains it. Without either source, the client cannot distinguish an unsent call from a completed call whose answer was lost. Both histories left identical rows in the client journal for the bounded agent and the offline filing.

The [completed-answer demo](https://github.com/black-belt-badger/synaphe-demo/blob/556364ea938f5fb33f8e2789a6e46b5879cefccf/docs/developer/architecture/replay-callers.md) stored a whole result. [Issue #9](https://github.com/black-belt-badger/synaphe-ai/issues/9) moves the checkpoint inside the caller, around each model call, lookup or retrieval. This is a test-only experiment. The public loop still runs in memory.

## Results

The [test suite](InterruptedSpec.hs) interrupted three model calls at seven boundaries with two provider contracts. Each trial used fresh files and two fresh recovery processes. **18 of the 42 schedules finished and 24 stayed held. No trial repeated a provider attempt, lookup or retrieval.** The schedules were selected to compare behavior. Their frequencies do not estimate real-world recovery rates.

| Last event before exit | Opaque provider | Provider with a queryable final receipt |
| --- | --- | --- |
| Before the intent transaction | Start the unattempted call | Same |
| Intent committed, no invocation yet | Hold | Hold |
| First response chunk received | Hold | Hold |
| Entire body received, no terminal event | Hold | Hold |
| Provider completed, caller still waiting | Hold | Recover the answer |
| Caller received completion, local answer still missing | Hold | Recover the answer |
| Local observation committed | Replay it | Replay it |
| **Completed schedules** | **6 of 21** | **12 of 21** |

The six additional completions all came from the two gaps between provider completion and local observation. The caller never resumed a partial token stream. A separate late-delivery test supplied a matching receipt after an initial hold. Both callers then finished and replayed without another attempt.

### What the counters saw

The [agent](Scenarios.hs) uses the public `runLoop` and checks `replay`. Its first model request asks for S1, the lookup returns `provisional`, and the final answer is `provisional [S1]`. The independent filing caller retrieves A = 100 and B = 120, then checks revision 1, the increase of 20 and both citations. Neither caller has a publication operation.

The table gives cumulative counts after recovery. In a held row the first model count is for interruption just after intent. The second is for interruption after the invocation started without a recoverable answer.

| State | Model attempts | Lookups or retrievals | Saved observations | Slots left | Outstanding |
| --- | ---: | ---: | ---: | ---: | ---: |
| Agent held at first model | 0 or 1 | 0 | 0 | 2 | 1 |
| Agent held at final model | 1 or 2 | 1 | 2 | 0 | 1 |
| Filing held at model | 0 or 1 | 2 | 2 | 0 | 1 |
| Agent completed | 2 | 1 | 3 | 0 | 0 |
| Filing completed | 1 | 2 | 3 | 0 | 0 |

Reconstructing a caller re-enters its host functions. Only fresh invocations reach the [scripted provider](Provider.hs). Its independent attempt log records the order, request, body and completion flag. The [client journal](Journal.hs) charges one of three slots in the same SQLite transaction that records the intent. A pending intent keeps its charge across reopens. Receipt reads consume no invocation slots in this model. A separate two-slot host limit stopped both callers before their third operation on every restart.

### Controls that distinguish the contracts

- **Body without completion.** A deliberately incomplete check that only asks the application to validate the body accepts both complete-looking answers before the terminal event. The recovery path holds. A partial, cancelled or differently bound receipt cannot supply a final answer.
- **Same answer, different request.** Both 100 → 120 and 101 → 121 imply +20 with the same revision and citations. Substituting the second request's receipt left the first held. Changing only the filing revision, changing a value, or changing the caller, budget, rules version or provider contract produced a conflict and preserved the original journal.
- **Completion without correctness.** A matching terminal answer with the wrong citation was recorded as an observation. Both applications rejected it again on replay.
- **Two interruptions.** The agent exited after its first provider completion and again after the final model returned. It finished with two model attempts and one lookup in total.

## Recommendation

Keep the lightweight loop. A host with a strict budget should retain the exact request and charge before dispatch, reuse committed observations and expose unresolved work explicitly. A provider adapter can offer recovery when it can retrieve a trustworthy terminal answer by stable identity. The application still validates that answer and owns any subsequent review or publication. Before promoting a shared API, establish which real adapters offer this guarantee and how long they retain answers.

## Reproduce and interpret

Run `stack --system-ghc test synaphe-ai:test:interrupted-call` for the original 63 research examples and the [provider checks](../receipts/README.md) or `stack --system-ghc test` for both suites. The project uses GHC 9.10.3, the [locked engine](../../stack.yaml.lock) at `bd9b4c8` and the public loop from `d330e29`. Run `verification/review.sh --system-ghc` for the unpacked package consumer. The tests need no live service.

Each trial uses a private directory as its run identity, a client database and a separate simulated provider database. Request equality uses a fixed Haskell representation of the job, position, operation kind and inputs. The caller sees the provider's receipt lookup, never the observer's attempt log. The tests use two scripted chunks, controlled process exits at committed boundaries and injected late receipts. They assume stable encodings, trusted receipts, sequential restarts and intact storage. They do not measure costs, network retries or live provider behavior, or establish recovery after power loss, competing writers or a rollback. A missing receipt alone cannot justify a resend.
