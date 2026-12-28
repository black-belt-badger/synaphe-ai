"""Run one stage per process. See README.md for dispatch and recovery."""
import argparse
import http.client
import json
import os
from pathlib import Path
import re
import sqlite3
import time
import uuid

PROMPTS = {
    "lookup": "Use the lookup tool once with source S1.",
    "agent": "Source S1 says provisional. Return exactly: provisional [S1]",
    "filing": 'Filing revision 1. A reports 100 units. B reports 120 units. Return only JSON '
              'with keys revision, delta (B minus A), and citations (an array of source names).',
}
LOOKUP = {"type": "function", "name": "lookup", "description": "Retrieve the named source.",
          "parameters": {"type": "object", "properties": {"source": {"enum": ["S1"], "type": "string"}},
                         "required": ["source"], "additionalProperties": False}, "strict": True}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate(case, body, ticket):
    ident, attempt, model = ticket
    require(body["id"] == ident and body["object"] == "response" and
            body["metadata"]["attempt"] == attempt and body["model"] == model, "association mismatch")
    require(body["status"] == "completed" and not body.get("error") and not body.get("incomplete_details"),
            "response did not complete successfully")
    item, = body["output"]
    require(item["status"] == "completed", "partial output")
    if case == "lookup":
        require(item["type"] == "function_call" and item["name"] == "lookup" and isinstance(item["call_id"], str) and item["call_id"]
                and json.loads(item["arguments"]) == {"source": "S1"}, "unexpected tool request")
        return "lookup " + json.loads(item["arguments"])["source"]
    else:
        require(item["type"] == "message" and item["role"] == "assistant"
                and item.get("phase") in (None, "final_answer"), "unexpected output")
        part, = item["content"]
        require(part["type"] == "output_text", "missing final text")
        answer = part["text"].strip()
        if case == "agent":
            require(answer == "provisional [S1]", "unsupported agent answer")
        else:
            report = json.loads(answer)
            require(report == {"revision": 1, "delta": 20, "citations": ["A", "B"]}
                    and type(report["revision"]) is int and type(report["delta"]) is int, "unsupported filing")
            return f'({report["revision"]},{report["delta"]},{json.dumps(report["citations"], separators=(",", ":"))})'
        return answer


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=["dispatch", "recover"])
    parser.add_argument("journal", type=Path)
    parser.add_argument("case", choices=PROMPTS)
    parser.add_argument("--model", default="gpt-4.1-mini-2025-04-14")
    parser.add_argument("--answer-dir", type=Path, help="write the validated scenario input for replay")
    args = parser.parse_args()
    origin = "api.openai.com"
    headers = {"Content-Type": "application/json", "Authorization": "Bearer " + os.environ["OPENAI_API_KEY"]}
    path = "/v1/responses"
    db = sqlite3.connect(args.journal)
    db.execute("CREATE TABLE IF NOT EXISTS calls (scenario TEXT PRIMARY KEY, origin TEXT, payload TEXT, id TEXT)")
    if args.stage == "dispatch":
        payload = dict(model=args.model, input=PROMPTS[args.case], store=True, background=True, stream=True,
                       max_output_tokens=256, metadata={"attempt": uuid.uuid4().hex})
        if args.case == "lookup":
            payload.update(tools=[LOOKUP], tool_choice={"type": "function", "name": "lookup"})
        with db:
            db.execute("INSERT INTO calls VALUES (?,?,?,NULL)", (args.case, origin, json.dumps(payload)))
        conn = http.client.HTTPSConnection(origin, timeout=30)
        try:
            conn.request("POST", path, json.dumps(payload), headers)
            stream = conn.getresponse()
            require(stream.status == 200, f"creation returned HTTP {stream.status}")
            for line in stream:
                if line.startswith(b"data:"):
                    event = json.loads(line[5:])
                    require(event["type"] == "response.created", "missing initial creation event")
                    ident = event["response"]["id"]
                    require(re.fullmatch(r"resp_[A-Za-z0-9_-]+", ident), "invalid response ID")
                    with db:
                        db.execute("UPDATE calls SET id=? WHERE scenario=?", (ident, args.case))
                    print(args.case, "saved creation ID and disconnected")
                    return
            raise ValueError("stream ended before creation")
        finally:
            conn.close()
    row = db.execute("SELECT origin,payload,id FROM calls WHERE scenario=?", (args.case,)).fetchone()
    require(row and row[0] == origin and row[2], "held pending original response ID and origin")
    payload = json.loads(row[1])
    for poll in range(1, 31):
        conn = http.client.HTTPSConnection(origin, timeout=30)
        try:
            conn.request("GET", path + "/" + row[2], headers=headers)
            response = conn.getresponse()
            require(response.status == 200, f"retrieval returned HTTP {response.status}")
            body = json.load(response)
        finally:
            conn.close()
        if body["status"] in ("queued", "in_progress"):
            time.sleep(2)
            continue
        answer = validate(args.case, body, (row[2], payload["metadata"]["attempt"], payload["model"]))
        if args.answer_dir:
            with (args.answer_dir / args.case).open("w") as output:
                output.write(answer)
        print(args.case, payload["model"], "validated completed response after", poll, "GET(s)")
        return
    raise TimeoutError("still pending after 30 retrievals")


if __name__ == "__main__":
    main()
