"""Optional local measurement. Run separately from CI. Sends three synthetic prompts."""

from contextlib import closing
from http.client import HTTPConnection
import json
import re

VERSION = "0.40.17"
MODEL = "qwen3.5:4b-q4_K_M"
DIGEST = "d8b0f5e9760cd1682034f292d7ef72ec46f432149be0df7574bf2d6e92e38c04"
PROMPT = "Synthetic source S1 says provisional. Reply with only the status word."


def request(path, payload=None):
    # Direct loopback connection, no proxy, redirect following or retry.
    with closing(HTTPConnection("127.0.0.1", 11434, timeout=180)) as connection:
        if payload is None:
            connection.request("GET", path)
        else:
            connection.request("POST", path, json.dumps(payload), {"Content-Type": "application/json"})
        response = connection.getresponse()
        if response.status == 404 and payload is None and path.startswith("/v1/"):
            return 404, None
        if response.status != 200:
            raise SystemExit(f"{path} returned HTTP {response.status}")
        return response.status, json.loads(response.read())


def retrieve(path, result):
    ident = result["id"]
    if not isinstance(ident, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", ident):
        raise SystemExit(f"{path} returned an invalid ID")
    status, saved = request(f"{path}/{ident}")
    print(f"  GET by returned ID: HTTP {status}")
    if saved is not None:
        field = "output" if path == "/v1/responses" else "choices"
        print(f"  same ID and output: {saved['id'] == ident and saved[field] == result[field]}")


def main():
    _, server = request("/api/version")
    if server["version"] != VERSION:
        raise SystemExit(f"Expected Ollama {VERSION}, got {server['version']}")
    _, tags = request("/api/tags")
    matches = [item for item in tags["models"] if item["name"] == MODEL]
    if (len(matches) != 1 or matches[0]["digest"] != DIGEST
            or matches[0].get("remote_host") or matches[0].get("remote_model")):
        raise SystemExit("Pinned local model unavailable or changed")
    print(f"Ollama {VERSION}  {MODEL}  {DIGEST}")

    messages = [{"role": "user", "content": PROMPT}]
    turns = [
        ("/api/chat", dict(messages=messages, think=False,
                           options=dict(temperature=0, num_predict=64, num_ctx=4096))),
        ("/v1/responses", dict(input=PROMPT, store=True, temperature=0,
                               think=False, max_output_tokens=64)),
        ("/v1/chat/completions", dict(messages=messages, store=True, temperature=0,
                                      reasoning_effort="none", max_completion_tokens=64)),
    ]
    posts = 0
    for path, fields in turns:
        posts += 1
        status, result = request(path, dict(model=MODEL, stream=False, **fields))
        print(f"POST {path}: HTTP {status}")
        if path == "/api/chat":
            print(f"  role={result['message']['role']} done={result['done']} "
                  f"done_reason={result.get('done_reason')} id_present={bool(result.get('id'))}")
            continue
        if path == "/v1/responses":
            roles = [item["role"] for item in result["output"] if item["type"] == "message"]
            print(f"  roles={roles} status={result['status']}")
        else:
            choice = result["choices"][0]
            print(f"  role={choice['message']['role']} finish_reason={choice['finish_reason']}")
        print(f"  requested store=True, returned store={result.get('store', 'absent')}")
        retrieve(path, result)
    print(f"Inference POSTs: {posts}")


if __name__ == "__main__":
    main()
