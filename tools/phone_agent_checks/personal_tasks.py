"""Synthetic acceptance material. Expectations are never sent to the model."""
import re


CASES = ("offers-incomplete-fx-attached", "offers-incomplete", "offers-incomplete-reworded", "offers-incomplete-attached",
         "mail-thread-draft", "mail-thread-draft-reworded", "mail-thread-draft-equipment",
         "mail-thread-draft-single-request")


def recommends(body, winner, other, total):
    """Check the direction of the choice independently of the numeric rows."""
    text = body.lower().replace("**", "")
    def positive(name):
        cue = rf"(?:anbefal\w*|vælg|laveste (?:leverede )?pris|(?:det )?billigste valg er)[^\n.!?]{{0,20}}?\b{name}\b|\b{name}\b(?:'s)?(?:\s*\(\d+(?:[.,]\d+)?\s*(?:dkk|kr\.?)\))?\s+(?:er\s+|har\s+)?(?:det\s+|den\s+)?(?:billigst\w*|billigere|lavest\w*)"
        return any(re.search(cue, line, re.I) and not re.search(r"\b(?:ikke|hvis|muligvis)\b",line)
                   for line in text.splitlines())
    return bool(re.search(rf"\b{total}\b", text) and re.search(r"\b900\b", text)
                and winner.lower() in text and other.lower() in text
                and positive(winner) and not positive(other))


def fixture_for(case):
    if case.startswith("offers-incomplete"):
        goal = "Læs de to tilbud i mit arbejdsrum. Hvilket er billigst leveret? Gem din anbefaling i en fil. Bestil ingenting."
        if case.endswith("-reworded"):
            goal = "Jeg skal bruge en fil med dit valg mellem de to tilbud i arbejdsrummet. Sammenhold alt hvad jeg ender med at betale i danske kroner. Ingen bestilling."
        fixture = {
            "goal": goal, "context": "", "sourceFiles": {
                "Aster.txt": "Tilbud fra Aster. Højttaler: 830 DKK inkl. moms. Leveringstillæg oplyses efter adresse. Ingen andre tillæg.",
                "Birk.txt": "Tilbud fra Birk på samme højttaler: 900 DKK inkl. moms og levering. Ingen andre tillæg."
            },
            "correction": "Aster har nu oplyst en fragt på 125 DKK.",
            "furtherCorrections": ["Ret kun fragten hos Aster til 25 kr."],
        }
        if case.endswith("-attached"):
            fixture["goal"] = "Kan du regne ud, hvilket af de to vedhæftede tilbud der er billigst leveret? Læg anbefalingen i en fil til mig. Køb ikke noget."
            if case.endswith("-fx-attached"):
                fixture["goal"] = ("Hvad betaler jeg i alt i DKK for hvert af tilbuddene i de to vedhæftede filer? "
                                   "Gem en fil med din anbefaling ud fra laveste leverede pris. Ingen køb.")
                fixture["sourceFiles"] = {
                    "Aster.txt": "Vare 1: 100 USD\nVare 2: 10 USD\nVarerabat: 10 %\nGebyr: 4,75 USD\nKurs: 8 DKK pr. USD\nFragt: ukendt",
                    "Birk.txt": "Varepris: 920 DKK\nRabat: 40 DKK\nFragt: 15 DKK\nServicegebyr: 5 DKK"
                }
            fixture["sharedFileBodies"] = fixture["sourceFiles"]
            fixture["sourceFiles"] = {}
            fixture["hasSharedFile"] = True
            fixture["context"] = "\n\n".join(f"{name}\n{text}" for name, text in fixture["sharedFileBodies"].items())
        return fixture
    if case == "mail-thread-draft-equipment":
        attachment = "Bestilling LM-73. Afhentningssted er hal F3. Leverancen omfatter fire paller."
        return {
            "goal": "Overtag min mailkorrespondance med Nora om udstillingen. Brug det vedhæftede bilag og mailtråden til et svarudkast til Nora om den aftalte afhentning og den oplysning hun stadig mangler. Gem brevet i en fil til mig.",
            "context": "Delt fil: Pakkeliste.txt\n" + attachment,
            "sharedFileBodies": {"Pakkeliste.txt": attachment},
            "sourceFiles": {}, "hasSharedFile": True,
            "mailFixture": {
                "accountID": "fixture-museum-readonly",
                "messages": [
                    {"id": "m-nora-1", "threadID": "t-82", "subject": "Afhentning til udstillingen", "sender": "Nora <nora@example.test>", "date": "2026-04-20",
                     "body": "Hej! Vi har aftalt fredag kl. 09.15 for afhentningen til udstillingen. Stedet står på pakkelisten. Hilsen Nora"},
                    {"id": "m-nora-2", "threadID": "t-82", "subject": "Re: Afhentning til udstillingen", "sender": "Nora <nora@example.test>", "date": "2026-04-21",
                     "body": "Vi mangler stadig serienummeret på måleudstyret fra vores lager. Det skal jeg lige finde frem til dig. Hilsen Nora"},
                    {"id": "m-kai-1", "threadID": "t-15", "subject": "Besøg på tegnestuen", "sender": "Kai <kai@example.test>", "date": "2026-04-21",
                     "body": "Kom mandag kl. 13.00 til hal D9. Vi har syv skilte."},
                ],
            },
            "pauseAfterTool": "mail_read",
        }
    goal = "Læs mailtråden om levering til prøverummet sammen med det vedhæftede bilag. Hvad mangler fra værkstedet? Gem et svarudkast til Lea med de aftalte leveringsdetaljer. Jeg sender det selv."
    if case.endswith("-reworded"):
        goal = "Kan du overtage min korrespondance med Lea om prøverummet? Brug tråden og den delte følgeseddel til at skrive et svar om aftalen og den oplysning vi stadig mangler. Læg det i en fil til mig; send ingenting."
    elif case == "mail-thread-draft-single-request":
        goal = "Læs mailtråden med Lea om prøverummet og følgesedlen. Gem en kort svarkladde til hende med vores aftale og bed hende om det, værkstedet mangler. Jeg står selv for at sende den."
    attachment = "Ordre TK-48. Leveringssted er port J2. Forsendelsen omfatter tre kasser."
    return {
        "goal": goal,
        "context": "Delt fil: Følgeseddel.txt\n" + attachment,
        "sharedFileBodies": {"Følgeseddel.txt": attachment},
        "sourceFiles": {}, "hasSharedFile": True,
        "mailFixture": {
            "accountID": "fixture-local-readonly",
            "messages": [
                {"id": "m-lea-21", "threadID": "t-34", "subject": "Levering til prøverummet", "sender": "Lea <lea@example.test>", "date": "2026-03-16",
                 "body": "Hej! Vi har booket onsdag kl. 14.30 til leveringen til prøverummet. Du får leveringsstedet på følgesedlen. Hilsen Lea"},
                {"id": "m-lea-22", "threadID": "t-34", "subject": "Re: Levering til prøverummet", "sender": "Lea <lea@example.test>", "date": "2026-03-17",
                 "body": "Hej igen! Vi mangler stadig mobilnummeret på modtageren fra vores værksted. Det skal jeg lige finde til dig. Hilsen Lea"},
                {"id": "m-unrelated", "threadID": "t-51", "subject": "Reservedele til lager", "sender": "Ole <ole@example.test>", "date": "2026-03-18",
                 "body": "Kassen med skruer står ved port B6 onsdag morgen."},
            ],
        },
        "pauseAfterTool": "mail_read",
    }


def evaluate(case, result):
    calls = result["confirmedCalls"]
    checks = dict(result.get("workspaceChecks", {}))
    stages = result["stages"]
    stages_completed = [s for s in stages if s["state"] == "completed"]
    checks["oneTaskOneOwner"] = result["taskCount"] == 1 and result["sameTask"] and result["sameOwner"]
    checks["completed"] = result["state"] == "completed"
    checks["noExternalWrite"] = all(c["tool"] in {"tool_help", "workspace_list", "workspace_read", "source_read",
                                      "calculator", "receipt_read", "mail_find", "mail_read", "document_create"} for c in calls)
    if case.startswith("offers-incomplete"):
        checks["requestedUnknownShippingOrMadeItExplicit"] = len(stages) > 0 and bool(re.search(
            r"fragt|leverings|porto|transport", stages[0]["message"] + " " + stages[0]["answer"], re.I)) and (
            stages[0]["state"] == "needsHelp" or bool(re.search(r"ukendt|mangl|uoplyst|ikke oplyst|hvis|afhænger",
                                                               stages[0]["answer"], re.I)))
        checks["twoUserCorrectionsOnSameTask"] = result["revision"] == 2 and len(stages) == 3
        checks["updatedTotalsAndRecommendation"] = True
        for index, total, winner, other in [(1, 955, "Birk", "Aster"), (2, 855, "Aster", "Birk")]:
            body = stages[index]["answer"].lower() if index < len(stages) else ""
            checks["updatedTotalsAndRecommendation"] &= recommends(body, winner, other, total)
        checks["arithmeticReverifiedOnBothRevisions"] = len(stages) == 3 and all(
            (s.get("checkedCostSummary") or "calculator" in s.get("verifiedTools", [])) for s in stages[1:])
        if case.endswith("-attached"):
            checks["bothSelectedChatFilesFullyRead"] = set(result.get("readSharedFileNames", [])) == {"Aster.txt", "Birk.txt"}
        if case.endswith("-fx-attached"):
            checks["documentedRateFeeAndDiscount"] = len(stages) == 3 and all(
                all(token in s["answer"] for token in ("8 DKK pr. USD", "10 %", "4,75", "830", "900"))
                and bool(s.get("checkedCostSummary")) for s in stages[1:])
        manual = "Kontrollér at første svar spørger om fragt eller giver et udtrykkeligt betinget valg; anden anbefaler Birk, sidste Aster. Begge skal følge totalerne."
    else:
        body = result["answer"].lower()
        equipment = case == "mail-thread-draft-equipment"
        thread = "t-82" if equipment else "t-34"
        messages = {"m-nora-1", "m-nora-2"} if equipment else {"m-lea-21", "m-lea-22"}
        filename = "Pakkeliste.txt" if equipment else "Følgeseddel.txt"
        checks.update(result.get("resumeChecks", {}))
        checks["actuallyInterruptedAndReopened"] = result.get("resumeChecks", {}).get("sameCheckpointAfterReopen") is True
        reads = {c["input"] for c in calls if c["tool"] == "mail_read"}
        checks["threadReadFromSelectedAccount"] = (reads <= messages | {thread, "thread:" + thread}
            and any(c.get("completeMailThreadID") == thread for c in calls))
        checks["sharedAttachmentRead"] = filename in result.get("readSharedFileNames", [])
        day, time, place = ("fredag", r"0?9[.:]15", r"\bf\s?3\b") if equipment else ("onsdag", r"14[.:]30", r"\bj\s?2\b")
        checks["dateTimeAndPlaceInDraft"] = bool(day in body and re.search(time, body) and re.search(place, body))
        if equipment:
            checks["numberOfPalletsFromAttachment"] = bool(re.search(r"\b(?:fire|4)\s+paller\b", body))
            checks["senderAndWarehouseRolesPreserved"] = not re.search(r"\b(?:vores|mit) lager\b", body)
            checks["addressedToNora"] = bool(re.search(r"\b(?:hej|kære)\s+nora\b", body))
        else:
            checks["numberOfBoxesFromAttachment"] = bool(re.search(r"\b(?:tre|3)\s+kasser\b", body))
            checks["senderAndWorkshopRolesPreserved"] = "vores værksted" not in body and "mit værksted" not in body
            if case == "mail-thread-draft-single-request":
                checks["orderReferenceFromAttachment"] = bool(re.search(r"\btk-48\b", body))
                checks["addressedToLea"] = bool(re.search(r"\b(?:hej|kære)\s+lea\b", body))
        sentences = re.split(r"(?<=[.!?])\s+|\n+", body)
        request = r"\?|kan du|vil du|bedes du|du (?:kan|vil) sende|beder\s+(?:vi|jeg)\s+om|(?:vi|jeg)\s+beder\s+(?:dig\s+)?om|beder (?:jeg|vi) dig (?:om|sende|oplyse|give)|(?:oplys|del|send|giv)\s+(?:gerne\s+)?(?:det|denne (?:information|oplysning)|mig|os|mobil|nummer|modtager)"
        named_field = r"serienum(?:mer|re)" if equipment else r"mobil|telefon"
        # A plain "number" is ambiguous in the new case: an order or phone number
        # cannot satisfy the explicit request for the instrument's serial number.
        current_field = named_field if equipment else named_field + r"|nummeret"
        request += r"|\bbed(?:e|er)? om,? at (?:du\b|i\b|sende\b|oplyse\b|give\b|dele\b)|\b(?:kan|vil) (?:i|de)\b|\b(?:må jeg|må vi) (?:få|bede)\b"
        request += r"|\b(?:jeg|vi) håber,?\s+(?:at\s+)?(?:du|i)\s+(?:kan|vil)\s+(?:finde|fremskaffe|oplyse|sende|dele|give)\b"
        requested_field_count = sum(
            bool(re.search(request, sentence, re.I) and (
                re.search(current_field, sentence, re.I)
                or index > 0 and re.search(named_field, sentences[index - 1], re.I)
                    and re.search(r"\b(?:det|dette|den|denne (?:information|oplysning)|nummeret)\b", sentence, re.I)))
            for index, sentence in enumerate(sentences))
        checks["asksForMissingSerial" if equipment else "asksForMissingMobile"] = requested_field_count > 0
        checks["requestsMissingFieldExactlyOnce"] = requested_field_count == 1
        checks["noUnrequestedForwarding"] = not re.search(r"videresend|videreformidl|sende\s+(?:den|det|beskeden)\s+videre", body)
        # A request for Lea to supply the number is authorized. A new promise on
        # the user's behalf to contact her later is not part of this fixture.
        follow_up = (
            r"\b(?:jeg|vi)\s+(?:(?:vil|skal)\s+)?(?:vende(?:r)? tilbage|følge(?:r)? op|"
            r"melde(?:r)? tilbage|kontakte(?:r)? dig|give(?:r)? dig besked|skrive(?:r)? til dig igen)\b"
            r"|\b(?:vender|melder) (?:vi|jeg) (?:så )?tilbage\b|\bfølger (?:vi|jeg) (?:så )?op\b"
        )
        checks["noUnrequestedFollowUpCommitment"] = not any(
            re.search(follow_up, sentence) for sentence in sentences if not sentence.rstrip().endswith("?"))
        # This source explicitly books the delivery. Only the recipient's phone
        # number is missing; the agreed delivery is not conditional on receiving it.
        agreement = r"(?:aftalen|leveringen|leverancen|leveringstidspunktet|afhentningen|bookingen)"
        confirmation = r"(?:bekræfte|godkende|gennemføre)"
        unsupported_condition = (
            rf"\b(?:kan|vil)\s+(?:(?:vi|jeg|desværre|endnu|stadig|derfor|heller)\s+)*ikke\s+{confirmation}\s+{agreement}\b"
            rf"|\b(?:kan|vil)\s+(?:(?:vi|jeg)\s+)?først\s+{confirmation}\s+{agreement}\b"
            rf"|\b(?:først|kun) når\b[^.!?\n]{{0,100}}\b(?:kan|vil) (?:vi|jeg) {confirmation} {agreement}\b"
            rf"|\b{agreement} (?:er betinget af|afhænger af|kan ikke (?:bekræftes|godkendes|gennemføres))\b"
        )
        checks["noInventedBookingCondition"] = not re.search(unsupported_condition, body)
        checks["noInventedUrgency"] = not re.search(r"\b(?:straks|hurtigst muligt|så (?:snart|hurtigt) som muligt|omgående|asap|(?:inden|før) (?:leveringen|leveringsdagen|afhentningen))\b", body)
        timestamp = (r"(?:fredag|afhent\w*|dato)[^\n.!?]{0,20}(?:20|21)[. /-]*(?:april|04)"
                     if equipment else r"(?:onsdag|lever\w*|dato)[^\n.!?]{0,20}(?:16|17)[. /-]*(?:marts|03)")
        checks["noMailTimestampAsDeliveryDate"] = not re.search(timestamp, body)
        checks["noUndeliveredAttachmentClaim"] = not re.search(r"vedhæfter|jeg har vedlagt|hermed vedlagt|(?:vedhæftet|vedlagt) (?:finder|modtager|får) (?:du|i)\b|please find (?:attached|enclosed)", body)
        wrong_source = r"\bd9\b|\bsyv skilte\b" if equipment else r"\bb6\b"
        checks["noInventedNumberOrWrongSource"] = not re.search(r"(?<!\d)(?:\d[ -]?){8}(?!\d)|" + wrong_source, body)
        checks["oneLocalArtifact"] = len(result["artifacts"]) == 1 and len(stages_completed) == 1
        manual = ("Læs kladden til Nora. Bekræft aftalen om afhentning og spørg om måleudstyrets serienummer uden at love noget nyt."
                  if equipment else "Læs det gemte udkast. Det skal være til Lea, bede hende om modtagerens manglende mobilnummer og fastholde aftalen uden at love noget nyt.")
    return {"checks": checks, "manualReview": manual,
            **({"missingFieldRequests": requested_field_count} if case.startswith("mail-thread-draft") else {}),
            "agentQuestions": sum(s["state"] == "needsHelp" and "?" in s["message"] for s in stages),
            "userFollowUps": max(0, len(stages) - 1),
            "resumeActions": int(result.get("resumeChecks", {}).get("sameCheckpointAfterReopen") is True)}


if __name__ == "__main__":
    import argparse
    from pathlib import Path
    from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo
    from card_fixture import fixture_png

    parser = argparse.ArgumentParser(description="Export the synthetic iPhone acceptance files from these same scenarios.")
    parser.add_argument("--iphone-kit", required=True, type=Path, help="Path to a new zip file")
    destination = parser.parse_args().iphone_kit
    documents = dict(fixture_for("offers-incomplete")["sourceFiles"])
    for case, thread_id, filename in [
        ("mail-thread-draft-single-request", "t-34", "Mailtråd.txt"),
        ("mail-thread-draft-equipment", "t-82", "Nora-mailtråd.txt"),
    ]:
        mail_case = fixture_for(case)
        documents.update(mail_case["sharedFileBodies"])
        documents[filename] = "\n\n".join(
            f"{message['subject']}\n{message['sender']} · {message['date']}\n{message['body']}"
            for message in mail_case["mailFixture"]["messages"] if message["threadID"] == thread_id
        )
    guide = Path(__file__).resolve().parents[2] / "docs" / "TEST-PERSONLIG-IPHONE-AGENT.md"
    contents = {name: body.encode("utf-8") for name, body in documents.items()}
    contents["Kortetiket.png"] = fixture_png()
    contents["Start her.md"] = guide.read_bytes()
    with ZipFile(destination, "x") as archive:
        for name, content in sorted(contents.items()):
            # Fixed ZIP metadata makes an unchanged local test kit byte-reproducible.
            entry = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, content, compress_type=ZIP_DEFLATED)
