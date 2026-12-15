"""Replay *plain* chat language turns. No synthetic tools, no JSON mode.

python -B tools/phone_agent_checks/xxs_plain_language.py --run --tag my-plain
The Swift code selects only conversation requests and builds the instructions.
Local Ollama and a synthetic preference profile substitute for iOS inference.
"""
import argparse
import json
import re
import subprocess
import sys
import urllib.request

if __package__:
    from . import xxs_stream_eval as stream, xxs_language, xxs_extra, xxs_fresh, eight_unseen
else:
    import xxs_stream_eval as stream, xxs_language, xxs_extra, xxs_fresh, eight_unseen

# Read the same Foundation subsets as check_chat_reply. This harness has no
# app account, contacts, message archive or approval path.
SWIFT = r'''
set -eu
c=/src/Dependencies/PhoneAgentCore/Sources/PhoneAgentCore
{
    cat /src/App/AgentModelContract.swift
    echo
    sed -n '/^public enum AgentContinuation {/,/^    \/\/\/ Resolve common/ p' "$c/AgentContinuation.swift" | sed '/^    public enum Relation:/d;$d'
    echo '}'
    sed -n '/^public enum AgentChatIntent/,/^public enum AgentIntent/ p' "$c/AgentIntent.swift" | sed '$d'
    sed -n '/^public enum AgentResultReview {/,/^    public enum Purpose:/ p' "$c/AgentResultReview.swift" | sed '$d'
    echo '}'
    cat "$c/AgentLanguage.swift"
    cat <<'END'

let profile = """
tone=Naturlig
længde=Kort
sprog=Dansk
kreativitet=Balanceret
spørg ved uklarhed
enkelt sprog
intet unødigt fagsprog
markér usikkerhed
korte kodekommentarer
bevar præcise navne
korte overskrifter
relevante genveje
"""
let base = AgentModelContract.plainConversation + "\n" + profile
while let line = readLine() {
    let text = try JSONDecoder().decode(String.self, from: Data(line.utf8))
    let route = AgentChatIntent.classify(text, hasSharedMaterial: false).rawValue
    let prompt = AgentLanguage.instructions(for: text, base: base, structured: false) ?? base
    print(String(decoding: try JSONEncoder().encode(["route": route, "instructions": prompt]), as: UTF8.self))
}
END
} > /tmp/ChatLanguage.swift
swift /tmp/ChatLanguage.swift
'''


def original_cases():
    cases = list(eight_unseen.extra_cases(stream.bench.Case)) + xxs_extra.cases() + xxs_fresh.cases()
    return [c for c in cases if c.key in {"unseen-01", "fresh-02", "extra-03", "extra-04", "extra-06"}]


def plain_turns(cases):
    rows = subprocess.run(
        ["docker", "run", "--pull=never", "--network", "none", "--rm", "-i", "--mount",
         f"type=bind,source={stream.bench.ROOT},target=/src,readonly", "swift:6.2.1-bookworm", "sh", "-c", SWIFT],
        input="".join(json.dumps(c.fixture["goal"]) + "\n" for c in cases),
        encoding="utf-8", check=True, stdout=subprocess.PIPE, timeout=90)
    return [json.loads(row) for row in rows.stdout.splitlines()]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", action="store_true", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--blind", action="store_true")
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,80}", args.tag):
        parser.error("Invalid run name")
    cases = xxs_language.cases() if args.blind else original_cases()
    turns = plain_turns(cases)
    options = dict(stream.OPTIONS, num_ctx=2048, num_predict=384, seed=args.seed)
    out = stream.bench.ROOT / ".build/eight-reports" / args.tag
    out.mkdir(parents=True, exist_ok=False)
    local = urllib.request.build_opener(urllib.request.ProxyHandler({}), stream.NoRedirect())
    results = []
    for case, turn in zip(cases, turns, strict=True):
        if turn["route"] != "conversation":
            print(case.key, "requires agent path")
            continue
        event = dict(prompt=case.fixture["goal"], instructions=turn["instructions"])
        reply = stream.streamed_call(local, event, plain_options=options)
        answer = reply["answer"]
        passed = bool(answer.strip()) and all(re.search(s, answer, re.I) for s in case.cues) and not any(
            re.search(s, answer, re.I) for s in case.avoid)
        results.append(dict(id=case.key, passed=passed, reply=reply))
        print(case.key, passed, flush=True)
    (out / "plain.json").write_text(json.dumps(dict(model=stream.MODEL, options=options, results=results,
        selected=len(cases), tested=len(results)), ensure_ascii=False, indent=2), encoding="utf-8")
    return int(not results or not all(row["passed"] for row in results)
               or (not args.blind and len(results) != 5))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    raise SystemExit(main())
