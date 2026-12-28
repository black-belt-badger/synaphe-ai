# Synaphe AI architecture

The public loop runs as a versioned Synaphe workflow in memory. Each transition issues one model or typed tool request, or completes with a terminal outcome. The engine records claims, dispatch starts and replies for replay.

## Agent boundary

An agent is a workflow whose model can propose the next action. The agent layer prepares messages and tool descriptions, interprets replies and decides when to stop. The application registers tools and decides which effects are allowed. The engine schedules steps and controls suspension.

The optional [native chat adapter](../../../ollama) uses [ollama-client](https://github.com/black-belt-badger/ollama-client). Preserve provider-specific events and options where a shared interface would lose information. The scripted loop uses the deterministic engine session.

Agent memory supplies context across turns. The workflow engine owns execution checkpoints, and the application owns approved business records. These lifetimes can differ.

## Related repositories

| Repository | Responsibility |
| --- | --- |
| [synaphe](https://github.com/black-belt-badger/synaphe) | Workflow decisions, scheduling, suspension, recovery, checkpoint contract and Quint models |
| [synaphe-ai](https://github.com/black-belt-badger/synaphe-ai) | Agent behaviour, model and memory interfaces, tool requests and provider adapters |
| [synaphe-persistence](https://github.com/black-belt-badger/synaphe-persistence) | Checkpoint storage implementations and adapter conformance tests |
| [synaphe-demo](https://github.com/black-belt-badger/synaphe-demo) | Executables, application policy, business records and integration examples |

See the [engine architecture](https://github.com/black-belt-badger/synaphe/blob/main/docs/developer/architecture/README.md) for the dependency diagrams. The Stack project pins the promoted engine source revision.

The [R2 recovery experiment](../../../research/recovery/README.md) compares disposable calls, application-managed steps and resumable replay using identical failure schedules.

## Per-call recovery experiment

The [interrupted-call suite](../../../research/interrupted/README.md) puts a durable journal around the caller's model and tool operations. The public AI loop stays in memory. The application supplies evidence and validation. Only the scripted adapter knows whether a terminal answer can be retrieved after interruption.

```mermaid
flowchart TD
    Start[Reconstruct the exact request] --> Match{Journal entry}
    Match -->|Changed binding| Conflict[Stop with conflict]
    Match -->|Saved answer| Validate[Apply caller rules]
    Match -->|Pending| Receipt{Matching final receipt}
    Receipt -->|Absent or inconclusive| Hold[Keep charge and hold]
    Receipt -->|Present| Save[Record observation]
    Match -->|New and out of budget| Stop[Stop before dispatch]
    Match -->|New and within budget| Intent[Commit intent and charge]
    Intent --> Call[Invoke once]
    Call -->|Terminal answer| Save
    Save --> Validate
```

## Provider evidence

[The provider comparison](../../../research/receipts/README.md) specializes the pending model call above. The host retains the exact request, budget charge and provider association. The adapter checks the origin, project, returned ID, terminal state and expected output type. The application validates a claim or lookup against the original evidence. A model receipt cannot settle a tool invocation or authorize a publication.

```mermaid
flowchart TD
    Pending[Pending model call] --> Locate{Saved result ID and supported lookup}
    Locate -->|No| Held[Retain charge and seek evidence]
    Locate -->|Yes| Get[Retrieve in original project]
    Get --> Bound{One final result for this intent}
    Bound -->|Missing or ambiguous| Held
    Bound -->|Confirmed non-success| Stop[Record provider outcome]
    Bound -->|Success| Check[Check output type and application evidence]
```
