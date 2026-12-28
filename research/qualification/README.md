# OpenAI Responses after a disconnect

This experiment uses three synthetic model turns from the [bounded agent and offline filing scenarios](../interrupted/Scenarios.hs). It tests the interruption immediately after the creation event. Each generation uses a pinned model, background execution, streaming and explicit storage. The SQLite journal commits the intent before the POST and the response ID before the caller closes its connection. Each scenario occupies one row. Repeating dispatch against that journal fails before another POST.

The recovery process uses the saved ID to GET the response. It checks the ID, model and opaque attempt metadata against the original journal, requires terminal success, then checks the expected tool arguments or cited content. The qualification is scoped to one authenticated project. The tool result is translated to the bounded agent's local lookup format. Filing JSON is translated to the existing Haskell scenario's revision, delta and citations tuple. These fixtures qualify three individual interruption positions. The local scenario replay runs their validated results through the existing callers.

## Reproduction

Run from the repository root with a project API key in `OPENAI_API_KEY`. Use a project that permits stored background Responses. Each dispatch incurs a model call. Retain the directory displayed by the first command across process restarts.

```bash
run_dir=$(mktemp -d)
echo "$run_dir"
for turn in lookup agent filing; do
  python3 research/qualification/qualify.py dispatch "$run_dir/calls.db" "$turn" || break
done
```

Recover using the same project and journal. On a polling timeout, repeat the recovery command with the existing directory. A missing creation ID leaves the attempt unresolved.

```bash
for turn in lookup agent filing; do
  python3 research/qualification/qualify.py recover "$run_dir/calls.db" "$turn" --answer-dir "$run_dir" || break
done
stack --system-ghc exec -- runghc -isrc -iresearch/interrupted research/qualification/ReplayQualified.hs "$run_dir"
```

For offline checks run `python3 -B -m unittest discover -s research/qualification` and `stack --system-ghc test`. The latter covers the interrupted process, charge accounting, ambiguous answers and both callers. [OpenAI background mode](https://developers.openai.com/api/docs/guides/background) and [response retrieval](https://developers.openai.com/api/reference/resources/responses/methods/retrieve/) describe the provider operations used here.

## Live observation

On 28 December 2026 three generation requests used `gpt-4.1-mini-2025-04-14` with 256 maximum output tokens each. Each caller committed its creation ID and immediately disconnected. Fresh-process GETs for all three returned HTTP 200. A separate input-items GET for each ID returned the exact original user prompt.

| Interrupted model turn | Last observation at or beyond ten minutes |
| --- | --- |
| Agent source lookup | In progress at 725 seconds, awaiting tool arguments |
| Agent cited answer | In progress at 642 seconds, awaiting output text |
| Filing analysis | In progress at 640 seconds, awaiting revision, delta and citations |

Retrieval and request association passed. Successful terminal recovery remains unqualified for this model and interruption point. Reopening the event streams also yielded no terminal event during this interval. All three original attempts retain their budget charge. The offline validations passed for all three local scenario inputs. The Haskell replay with live output requires terminal evidence. A subsequent observation can reuse the saved IDs without generating again.
