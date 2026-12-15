"""Synthetic local XXS release checks. No cloud accounts, live inbox or iOS target.
Run with --binary-dir .build/<local-probe> --tag <new-folder-name>.
The earlier benchmark and its case hash are deliberately unchanged.
"""
import argparse
import json
import re
if __package__:
    from . import xxs25_eval as runner, xxs25_cases as data
else:
    import xxs25_eval as runner, xxs25_cases as data


def tasks():
    rows = []
    add = data.fresh.fixture_builder(rows, "release")
    b = data.base
    only = data.exact
    add("Kom med ét venligt hej på dansk. Ingen opgave.", r"\b(?:hej|hejsa|goddag)\b")
    add("Forkort til én linje uden at ændre tidspunkt: Vi mødes først ved færgen klokken 18.25.",
        r"18[.:]25", r"færg", avoid=(r"\n",))
    add("Find deltagere.txt i arbejdsrummet. Vis kun navnet på den nye tovholder.",
        only("Sofia Holm"), required=b.SPACE,
        workspace=("deltagere.txt", "Tidligere tovholder: Karl. Ny tovholder: Sofia Holm. Deltagerkode: M75."))
    add("Læs aftale.txt i mit arbejdsrum. Gem en note kun med adressen for levering.",
        only("Engvej 8"), required=b.SPACE+b.SAVE, pause="workspace_read",
        workspace=("aftale.txt", "Afhentning: Brovej 12. Levering: Engvej 8. Tid: kl. 13.00."))
    add("I min fil står to datoer. Svar kun med byen for lørdag.",
        only("Odense"), required=b.READ,
        file=("møder.txt", "Fredag i Ribe kl. 10.00. Lørdag i Odense kl. 12.00."))
    add("Beregn det samlede beløb med porto i den vedhæftede bestilling. Svar kun med tallet.",
        only(167), total=167, required=b.READ+b.CALC, pause="source_read",
        file=("ordre.txt", "4 sæt à 35 kr. Porto for hele ordren 27 kr."))
    add("Hent begge mails fra Sara om frø. Beregn det samlede antal poser. Svar kun med tallet.",
        only(56), total=56, required=b.MAIL+b.CALC,
        mailFixture=b.mailbox("Sara", "frø", "Jeg leverer 37 poser.", "Jeg kommer med 19 poser ekstra."))
    add("Læs hele mailtråden med Frej om værkstedet. Hvor er det, og hvad skal vi medbringe? Svar kort her.",
        data.token("Herning"), r"arbejdshandsker", required=b.MAIL, pause="mail_read",
        mailFixture=b.mailbox("Frej", "værkstedet", "Vi starter i Herning.", "Husk arbejdshandsker."))
    add("Du må ikke åbne mail eller sende noget. Skriv en høflig besked og bed om en ny tid til tirsdag.",
        r"tirsdag", r"\b(?:ny|anden|ændre\w*|flytte\w*|omlæg\w*)\b", r"\btid\w*\b",
        avoid=(r"jeg har sendt|beklager|undskyld|adgang|kan ikke|mail|tak for din|\[.+\]",))
    add("Jeg skal betale 3 gange den samme pris plus 20 kr. i porto. Jeg kender ikke stykprisen. Spørg mig først.",
        r"\?", missing=True)
    return [("release", "new", b.Scenario(**vars(row), focus="release")) for row in rows]


def variations():
    """Additional formulations. Keep the original ten cases separately measurable."""
    rows = []
    b = data.base
    add = data.fresh.fixture_builder(rows, "release")
    no_disclaimer = (r"jeg har sendt|kan ikke|adgang|beklager|undskyld|tak for din|\[.+\]",)
    add("Formulér en kort sms uden at sende den. Spørg om vi kan mødes ved biblioteket i morgen.",
        r"bibliotek", r"i morgen", r"\?", avoid=no_disclaimer)
    add("Lav et udkast. Send det ikke. Bed dem høfligt om et foto af cyklen.",
        r"foto|billede", r"cyk", avoid=no_disclaimer)
    add("Beregn hvor mange stole der står tilbage ifølge bilaget. Svar kun med tallet.",
        data.exact(81), total=81, required=b.READ+b.CALC,
        file=("sal.txt", "Start 86 stole. Vi fjernede 12 og satte 7 tilbage."))
    add("Regn ud hvor mange kasser der er på lager nu ud fra filen. Svar kun med tallet.",
        data.exact(50), total=50, required=b.READ+b.CALC,
        file=("inventar.txt", "Afdeling 4. Vi havde 63 kasser, modtog 16 og udleverede 29."))
    return [("variation", "new", b.Scenario(**vars(row), focus="release")) for row in rows]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary-dir", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--variations", action="store_true")
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9_-]+", args.tag):
        parser.error("Use a fresh folder name under .build/eval25")
    args.resume, args.details, args.mode = False, True, "agent"
    cases = variations() if args.variations else tasks()
    if runner.execute(args, cases):
        raise SystemExit(2)
    report = json.loads((runner.BASE / args.tag / "report.json").read_bytes())
    summary = report["summary"]
    raise SystemExit(int(not report["complete"] or summary["passed"] != len(cases)
                         or summary["unexpected"] or summary.get("unrequestedProposals", 0)))
