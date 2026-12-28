# Which provider can return an interrupted model call?

**Use OpenAI Responses as the first candidate for recovery by ID.** Stored Chat Completions also support retrieval. Both require a trustworthy link between a particular dispatch and the result. For the Ollama server tested here, keep a lost answer unresolved unless the host already recorded it. The public Synaphe AI loop remains unchanged.

[Issue #9](../interrupted/README.md) assumed that a provider could return an exact terminal answer. [Issue #11](https://github.com/black-belt-badger/synaphe-ai/issues/11) checks that assumption. The evidence below combines a local Ollama measurement, public API documentation reviewed on 28 December 2026 and offline Haskell tests. **No live OpenAI request was made.**

| Interface | What can survive a disconnect? | If the caller lost the ID |
| --- | --- | --- |
| Ollama native chat and generate | The host's own committed observation. No documented result lookup. | Hold. A new generation is another attempt. |
| Ollama OpenAI compatibility | Both tested APIs issued IDs. Neither returned the result by ID. | Hold, even if the request asked for storage. |
| OpenAI Responses | A retrievable response, including a background result while retained. Save the ID at creation. | A verified background webhook can provide a candidate ID. Require independent evidence linking it to this attempt. |
| OpenAI Chat Completions | A stored completion. Save its ID from the original response or stream. | Search stored completions by attempt metadata for investigation. A metadata match alone cannot settle the call. |

## Local measurement on Ollama

The [optional probe](probe-ollama.py) ran against loopback with Ollama `0.40.17` and `qwen3.5:4b-q4_K_M`, digest `d8b0f5e9760cd1682034f292d7ef72ec46f432149be0df7574bf2d6e92e38c04`. It sent three non-streaming synthetic S1 requests. Each returned HTTP 200 and an assistant message. The two compatibility requests explicitly set `store=true`. Each GET used the ID just returned by its own POST.

| POST | Observed completion | Immediate GET by returned ID |
| --- | --- | --- |
| `/api/chat` | `done=true`, `done_reason=stop`, no result ID | No locator |
| `/v1/responses` | `status=completed`, `store=false` | `/v1/responses/{id}` returned 404 |
| `/v1/chat/completions` | `finish_reason=stop`, storage field absent | `/v1/chat/completions/{id}` returned 404 |

A 404 alone cannot establish the storage policy. The [versioned routes](https://github.com/ollama/ollama/blob/v0.40.17/server/routes.go#L2285-L2307) expose generation endpoints without corresponding result GETs. The [Responses conversion](https://github.com/ollama/ollama/blob/v0.40.17/openai/responses.go#L1381-L1419) disables storage, consistent with the [stateless interface](https://docs.ollama.com/api/openai-responses). The probe did not exercise a cloud server or native generate.

For [chat](https://docs.ollama.com/api/chat) and [generate](https://docs.ollama.com/api/generate), wait for the final native event. [HTTP 200 and EOF can still leave an incomplete stream](https://docs.ollama.com/api/errors#streaming-errors). The [existing adapter](../../ollama/src/Synaphe/AI/Ollama.hs) consumes a typed final turn and rejects a present stop reason other than `stop`. A tool call ID correlates a tool reply. It cannot retrieve the model answer.

## OpenAI contracts

### Responses

1. Save the intent before dispatch. Capture the response ID from the initial background response or [`response.created`](https://developers.openai.com/api/reference/resources/responses/streaming-events/) as soon as possible. A crash before this write leaves a gap.
2. Use [GET /v1/responses/{response_id}](https://developers.openai.com/api/reference/resources/responses/methods/retrieve/) in the same project. For a [background stream](https://developers.openai.com/api/docs/guides/background) created with streaming enabled, a saved event sequence number also allows `starting_after`. A keepalive counter is unsuitable. Retrieval of a complete result is sufficient for these callers.
3. Wait on `queued` or `in_progress`. Record `failed`, `cancelled` and `incomplete` as non-success outcomes when established. Only `completed` can supply a successful answer. Check the output items for completion, refusals, supported types, call correlation and valid arguments. Then apply the caller's evidence rules.
4. A [verified background webhook](https://developers.openai.com/api/docs/guides/webhooks) can supply `event.data.id`. Deduplicate deliveries by `webhook-id`, fetch promptly and reconcile against independent dispatch records. Compare [input items](https://developers.openai.com/api/reference/resources/responses/subresources/input_items/methods/list/) where needed. A signature identifies the sender. Linking a response to this exact intent is a separate check. This fixture leaves an unknown ID held.

### Chat Completions

Retain the ID from the response or [a stream chunk](https://developers.openai.com/api/reference/resources/chat/subresources/completions/streaming-events/). [GET /v1/chat/completions/{completion_id}](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/retrieve/) requires a stored completion. Inspect the choice, assistant role, refusal, content and finish reason. For these fixtures a draft requires `stop` and a tool request requires `tool_calls`. Truncation and filtering cannot supply the expected answer.

With a lost ID, [list stored completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/list/) using an opaque per-attempt metadata value. Inspect every page and the [stored messages](https://developers.openai.com/api/reference/resources/chat/subresources/completions/subresources/messages/methods/list/). [Metadata is editable](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/update/). Even one apparent match cannot independently prove identity. An empty search also leaves the original dispatch uncertain. The [request tracing headers](https://developers.openai.com/api/reference/overview#supplying-your-own-request-id-with-x-client-request-id) `x-request-id` and `X-Client-Request-Id` help with troubleshooting. The documented endpoints offer no result lookup by either header or guarantee against duplicate execution.

### Storage and availability

Check the project's [data controls](https://developers.openai.com/api/docs/guides/your-data) before relying on retrieval or retaining user data. Standard stored Responses have a 30-day application-state policy with exceptions. Default-window background processing uses roughly ten minutes of temporary storage. Explicit storage and project policy affect longer retention. Zero Data Retention forces `store` off, and some background modes still use temporary state. Webhook delivery retries can outlast availability. Persist validated answers promptly.

Chat storage depends on the request and project logging settings. Disabled logging can override `store=true`. Abuse-monitoring retention does not establish a retrieval period. Keep application inputs and private data out of correlation tags. An unavailable or expired record, a timeout and an ambiguous search all leave the slot charged. Never infer permission to resend from missing evidence alone.

## What Synaphe checked

The [test policy](Receipt.hs) models a direct GET from a trusted provider and project. The [fixtures](ReceiptSpec.hs) use synthetic JSON objects and the original [interrupted-call journal](../interrupted/Journal.hs). The dispatching process saves the early ID with its request before exiting after the body but before terminal confirmation. The test reopens the journal and supplies a simulated GET. This checks local acceptance rules. It does not test OpenAI transport, credentials, actual retention, webhooks or availability after disconnect.

| Recovered turn | First usable result | Total model attempts | Total lookups or retrievals |
| --- | --- | ---: | ---: |
| Agent's first model turn | One correlated lookup of S1, then `provisional [S1]` | 2 | 1 |
| Agent's final turn | `provisional [S1]` | 2 | 1 |
| Filing's final turn | Revision 1, +20 units, citations A and B | 1 | 2 |

Both OpenAI formats run all three schedules. Losing the ID, presenting two candidates or returning 404 preserves the journal and its charge. A matching answer finishes the run. A second reopen succeeds without a provider result. Changing the filing conflicts, and a completed +30 answer for the original 100 and 120 inputs fails application validation. Plain text reading `lookup S1` cannot invoke the tool. A tool request never authorizes publication.

The tests require exact fixture model and attempt metadata, one supported item or choice, and a saved association. They deliberately exclude multi-item reasoning, multiple tools and alias resolution. The fixed IDs, isolated directories and ticket file model one controlled restart per trial. A real host needs unique dispatch identities and durable association writes. No universal receipt type or automatic retry policy follows from these examples.

## Adapter decision and reproduction

The current sibling [Haskell Responses client](https://github.com/black-belt-badger/openai-responses-client/blob/9c0018dd666379dc94be373384e207f3182e8ad4/src/OpenAI/Responses/Client.hs#L30-L79) exposes create and stream. Its [event parser](https://github.com/black-belt-badger/openai-responses-client/blob/9c0018dd666379dc94be373384e207f3182e8ad4/src/OpenAI/Responses/Stream.hs#L14-L60) discards the early ID on `response.created`. Qualify ID capture and retrieval together in an adapter before relying on this path. Keep authoritative inputs, charge accounting, validation and publication decisions in the host.

- Run `stack --system-ghc test` from the repository root for offline coverage. CI never needs provider credentials or a model server.
- Run `python3 -B -u research/receipts/probe-ollama.py` separately to repeat the local measurement. It checks the version and model digest before sending requests. It uses no cloud endpoint or model download.
- A live OpenAI qualification would need a project that permits storage and a bounded inference budget. For each endpoint capture the early ID, disconnect, retrieve by ID from a new process and compare the final output to the intended request. Record model, settings, counts and elapsed time. Keep this separate from CI.

[Issue #13's live qualification](../qualification/README.md) follows the saved creation IDs across a process restart.
