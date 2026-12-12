"""Compare development-only intent models using fictional Danish chat turns."""

import argparse
import json
import time
from urllib.request import Request, urlopen


TRAIN = {
    "conversation": [
        "Halløj", "God aften med dig", "Fortæl en vittighed", "Mange tak",
        "Hvordan dannes tåge?", "Forklar hvad en valutakurs er", "Skriv et kort digt",
        "Hvad betyder barometer?", "Hvad laver du?", "Hvordan virker et kompas?",
    ],
    "lookup": [
        "Tjek temperaturen i Hobro nu", "Kommer der sne i Skagen i aften?",
        "Find de nyeste lokale nyheder", "Hvad er kursen på euro i dag?",
        "Hvilke tog går fra Aarhus i eftermiddag?", "Hvornår lukker biblioteket i Randers i dag?",
        "Hvad koster en brugt Polo lige nu?", "Hvad siger prognosen for Odense i morgen?",
        "Find den seneste stilling i ligaen", "Er der stormvarsel i Esbjerg i dag?",
    ],
    "clarify": [
        "Hvor varmt bliver det i morgen?", "Får vi regn i morgen?",
        "Har butikken åbent nu?", "Hvad koster billetten i dag?",
        "Hvad siger prognosen for i aften?", "Hvordan er vejret her?",
        "Sneer det udenfor?", "Hvad er prisen lige nu?",
        "Kan du finde næste afgang?", "Blæser det meget i dag?",
    ],
    "action": [
        "Opret en aftale i Kalender", "Slet min sidste note", "Gem resultatet som PDF",
        "Læs mailen og skriv et svarudkast", "Sammenlign de to vedhæftede tilbud",
        "Flyt mødet til i morgen", "Send kladden efter mit ja", "Husk at jeg bruger danske kroner",
        "Lav en påmindelse om at ringe", "Beregn totalen på 450 og 600 kroner",
    ],
}

# Separate from training. Near-neighbours intentionally have different labels.
TEST = [
    ("Hej 👋", "conversation"),
    ("Tak for hjælpen!", "conversation"),
    ("Hvorfor regner det?", "conversation"),
    ("Hvad betyder ordet indbytning?", "conversation"),
    ("Hvordan er vejret i dag?", "clarify"),
    ("Regner det i eftermiddag?", "clarify"),
    ("Regner det i Aalborg i eftermiddag?", "lookup"),
    ("Hej, find aktuelle brugte biler i Aalborg", "lookup"),
    ("Hvad er den aktuelle valutakurs for svenske kroner?", "lookup"),
    ("Læs bilaget og beregn beløbet", "action"),
    ("Hej, gem den nye fil i mit arbejdsrum", "action"),
    ("Find seneste bilannoncer og gem listen", "action"),
]

ROUTES = {
    "conversation": "Besvar hilsen, samtale eller generel forklaring direkte.",
    "lookup": "Slå aktuelle offentlige data op, når de afgørende oplysninger er givet.",
    "clarify": "Stil et spørgsmål, hvis fx byen til en vejrudsigt mangler.",
    "action": "Udfør en opgave såsom at læse valgte filer, beregne, gemme eller ændre noget.",
}


def ollama_predictions(model, single_function=False):
    tools = [
        {"type": "function", "function": {
            "name": label, "description": description,
            "parameters": {"type": "object", "properties": {}},
        }} for label, description in ROUTES.items()
    ]
    if single_function:
        tools = [{"type": "function", "function": {
            "name": "classify_message",
            "description": "Classify the latest request into one of four categories. " +
                           " ".join(f"{label}: {description}" for label, description in ROUTES.items()),
            "parameters": {"type": "object", "required": ["route"], "properties": {
                "route": {"type": "string", "enum": list(ROUTES)},
            }},
        }}]
    for text, _ in TEST:
        body = {
            "model": model, "stream": False, "keep_alive": "2m", "tools": tools,
            "options": {"temperature": 0, "num_ctx": 2048, "num_predict": 96},
            "messages": [
                {"role": "system", "content": "Vælg præcis én kategori for beskeden ved at kalde den tilsvarende funktion. Funktionerne klassificerer kun beskeden."},
                {"role": "user", "content": text},
            ],
        }
        request = Request("http://127.0.0.1:11434/api/chat", json.dumps(body).encode(),
                          {"Content-Type": "application/json"})
        with urlopen(request, timeout=30) as reply:
            calls = json.load(reply)["message"].get("tool_calls", [])
        function = calls[0].get("function", {}) if len(calls) == 1 else {}
        if single_function and function.get("name") == "classify_message":
            yield function.get("arguments", {}).get("route", "indeterminate")
        else:
            yield function.get("name") or "indeterminate"


def setfit_predictions(encoder):
    from setfit import SetFitModel

    model = SetFitModel.from_pretrained(encoder, device="cpu", local_files_only=True)
    examples = [(text, label) for label, texts in TRAIN.items() for text in texts]
    model.fit([text for text, _ in examples], [label for _, label in examples], num_epochs=1)
    return model.predict([text for text, _ in TEST])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--ollama-model")
    mode.add_argument("--setfit-encoder")
    parser.add_argument("--single-function", action="store_true", help="Use one typed route argument for the Ollama trial.")
    args = parser.parse_args()
    started = time.monotonic()
    candidate = args.ollama_model or args.setfit_encoder
    predicted = (ollama_predictions(args.ollama_model, args.single_function) if args.ollama_model
                 else setfit_predictions(args.setfit_encoder))
    rows = [{"message": text, "expected": expected, "actual": str(actual)}
            for (text, expected), actual in zip(TEST, predicted, strict=True)]
    print(json.dumps({"candidate": candidate, "correct": sum(r["expected"] == r["actual"] for r in rows),
                      "total": len(rows), "seconds": round(time.monotonic() - started, 2),
                      "results": rows}, indent=2))


if __name__ == "__main__":
    main()
