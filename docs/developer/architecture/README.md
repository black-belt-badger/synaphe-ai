# Synaphe AI architecture

This library will express model and tool interactions as workflows. The scaffold exports no agent operations yet.

## Agent boundary

An agent is a workflow whose model can propose the next action. The agent layer prepares messages and tool descriptions, interprets replies and decides when to stop. The application registers tools and decides which effects are allowed. The engine schedules steps and controls suspension.

The first planned adapter uses [ollama-client](https://github.com/black-belt-badger/ollama-client). Preserve provider-specific events and options where a shared interface would lose information. An in-memory tool loop should work without any storage driver.

Agent memory supplies context across turns. The workflow engine owns execution checkpoints, and the application owns approved business records. These lifetimes can differ.

## Related repositories

| Repository | Responsibility |
| --- | --- |
| [synaphe](https://github.com/black-belt-badger/synaphe) | Workflow decisions, scheduling, suspension, recovery, checkpoint contract and Quint models |
| [synaphe-ai](https://github.com/black-belt-badger/synaphe-ai) | Agent behaviour, model and memory interfaces, tool requests and provider adapters |
| [synaphe-persistence](https://github.com/black-belt-badger/synaphe-persistence) | Checkpoint storage implementations and adapter conformance tests |
| [synaphe-demo](https://github.com/black-belt-badger/synaphe-demo) | Executables, application policy, business records and integration examples |

See the [engine architecture](https://github.com/black-belt-badger/synaphe/blob/main/docs/developer/architecture/README.md) for the dependency diagrams. The libraries have no cross-repository build dependencies at this stage.
