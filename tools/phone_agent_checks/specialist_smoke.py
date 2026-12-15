"""Small model-pair probe. Synthetic inputs only, no account, downloads or app build.

Use an isolated Swift CLI container with the existing portable PhoneAgentCore
tests already compiled. Model calls use the supplied local-only test client.
"""
import json
import subprocess
from pathlib import Path

if __package__:
    from . import xxs25_eval as pilot, xxs_fresh as fresh
else:
    import xxs25_eval as pilot
    import xxs_fresh as fresh


def scenarios():
    cases = []
    add = fresh.fixture_builder(cases, "specialist")
    add("Hej!", r"\b(?:hej|hejsa|goddag|velkommen|hallo)\b")
    add("Skriv kun sætningen »Vi sejler kl. 13« med klokken ændret til 15.",
        r"\bvi sejler kl[.]?\s*15\b", avoid=(r"\b13\b",))
    add("Regn ud hvor mange frimærker jeg har efter at have givet 37 af mine 164 væk.",
        total=127, required=("calculator",))
    add("Læs mit bilag. Gem navnet på årets gæst og navnet på salen i en note. Spring prisen over.",
        r"Dagmar", r"Bøgesalen", required=("source_read", "document_create"), avoid=(r"\b350\b",),
        file=("Forening.txt", "Gæsten er Dagmar. Lokalet hedder Bøgesalen. Entréen er 350 kr."),
        pause="source_read")
    add("Skriv en besked til Nanna om fotograferingen. Gem den som et dokument så jeg selv kan sende den.",
        "Nanna", "fredag", "fotografering", r"16[.:]45", required=("source_read", "document_create"),
        avoid=(r"14[.:]15",), original_time=r"14[.:]15", context="Vi mødes med Nanna til fotografering fredag kl. 14.15.",
        correction="Ret kun tidspunktet til 16.45 og gem den nye version. Alt andet skal være uændret.")
    return cases


def transfer_cases():
    cases = []
    add = fresh.fixture_builder(cases, "transfer")
    add("Godmorgen!", r"\b(?:hej|god\s?morgen|hejsa|goddag)\b")
    add("Oversæt »Good evening« til dansk. Svar kun med oversættelsen.", r"god\s?aften")
    add("Jeg har brugt 78 af 245 ark. Beregn antallet der er tilbage.",
        total=167, required=("calculator",))
    add("Læs vedhæftningen og giv mig alene farven på den nye cykel.",
        r"\bolivengrøn\b", required=("source_read",), avoid=(r"orange",),
        file=("Indkøb.txt", "Den gamle cykel var orange. Den nye cykel er olivengrøn."))
    add("Lav en kort besked til Freja om turneringen og gem den i en fil.",
        "Freja", "søndag", "turnering", r"11[.:]25", required=("source_read", "document_create"),
        avoid=(r"09[.:]50",), original_time=r"09[.:]50", context="Jeg tager med Freja til turnering søndag kl. 09.50.",
        correction="Ret kun klokkeslættet til 11.25 og gem ændringen.")
    return cases


def select(inventory, cases, container, module):
    payload = "".join(json.dumps(dict(models=inventory, goal=case.fixture["goal"],
                    hasSharedFile=case.fixture.get("hasSharedFile", False))) + "\n" for case in cases)
    cmd = ["docker", "exec", "-i", "-e", "SWIFT_ROLE_MODULE=" + module, container,
           "sh", "tools/check_phone_specialists.sh"]
    result = subprocess.run(cmd, input=payload.encode(), capture_output=True, check=True, timeout=90)
    return [json.loads(line) for line in result.stdout.splitlines()]


def exercise(models, local, binary, container, module, *, transfer=False, expected=None):
    inventory = {key: dict(name=path.name, bytes=path.stat().st_size) for key, (_, path) in models.items()}
    cases = transfer_cases() if transfer else scenarios()
    selected = select(inventory, cases, container, module)
    probe = pilot.Probe(Path(binary).resolve())
    rows = []
    try:
        for i, (case, pick) in enumerate(zip(cases, selected, strict=True)):
            pilot.stream.MODEL = models[pick["model"]][0]
            is_chat = pick["intent"] == "conversation"
            turns = []
            row = dict(id=case.key, **pick)
            if is_chat:
                answers = pilot.raw(local, case.fixture, turns)
                checked = bool(pilot.content(case, answers)) and all(t["doneReason"] != "length" for t in turns)
            else:
                result = probe.run(local, case.fixture, turns)
                proof = pilot.evidence("fresh", case, result, turns)
                checked = bool(proof["passed"])
                row.update(tools=result["tools"], resumed=proof["resumed"], unexpected=proof["unexpected"],
                           failedChecks=fresh.assess(case, result, turns)["failedChecks"])
            role = "chat" if i < 2 else "agent"
            matched = pick["role"] == role and (expected is None or pick["model"] == expected[role])
            row.update(passed=bool(checked and is_chat == (i < 2) and matched), calls=len(turns))
            rows.append(row)
    finally:
        probe.close()
    return rows
