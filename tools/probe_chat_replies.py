"""Probe the existing paired PC chat endpoint with exported Swift prompts.

No download, installation, provider fallback or external tool execution. Inputs
are synthetic/public; pairing credentials stay inside the existing local client.
Run check_chat_reply.sh with FADED_CHAT_PROMPTS first. Results need human review.
"""
import argparse
import json
from pathlib import Path
import sys
import time
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))
from sweatcaster.desktop_runtime import Backend, checkpoint


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--prompts", type=Path, default=ROOT / ".build/chat-reply-check/prompts.json")
    parser.add_argument("--output", type=Path, default=ROOT / ".build/chat-reply-check/paired-model.json")
    parser.add_argument("--cpu", action="store_true", help="Explicit local CPU probe when the GPU is busy; not an app setting or automatic fallback")
    args = parser.parse_args()
    backend = Backend(checkpoint())
    entries = backend.request("/api/v2/models")["models"]
    model = next(row["id"] for row in entries if row.get("available") and
                 "qwen" in row["id"].lower() and "7b" in row["id"].lower() and "coder" not in row["id"].lower())
    fixtures = json.loads(args.prompts.read_text(encoding="utf-8"))
    records = []
    for case in fixtures:
        start = time.monotonic()
        if args.cpu:
            payload = {"model": "qwen2.5:7b", "stream": False,
                "messages": [{"role": "system", "content": case["instructions"]}, {"role": "user", "content": case["question"]}],
                "options": {"num_gpu": 0, "num_ctx": 4096, "num_predict": 400, "temperature": 0.5, "seed": 42}, "keep_alive": 0}
            request = Request("http://127.0.0.1:11434/api/chat", json.dumps(payload).encode(), {"Content-Type": "application/json"})
            with urlopen(request, timeout=160) as response:
                reply = json.load(response)["message"]["content"]
        else:
            reply = backend.request("/api/modules/v1/agent-conversation", method="PUT", timeout=160,
                body={"modelID": model, "prompt": case["question"], "instructions": case["instructions"], "history": []})["text"]
        record = {"question": case["question"], "answer": reply, "seconds": round(time.monotonic() - start, 2)}
        records.append(record)
        print(json.dumps(record, ensure_ascii=True), flush=True)
    # A new greeting after the old failure must work in the existing conversation.
    # The Swift history test proves that failed protocol turns are excluded.
    record = {"model": model, "endpoint": "local Ollama CPU (explicit test only)" if args.cpu else "paired agent-conversation", "records": records,
              "iphoneVerified": False, "externalToolsExecuted": False}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(record, ensure_ascii=False, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
