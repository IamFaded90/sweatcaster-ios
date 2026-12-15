"""Blind local language holdout. Only the user's words go to the model.

Use xxs_stream_eval.py --suite language. Keep prompts and checks fixed across
runs. Review the meaning of free-form answers alongside the automatic checks.
"""
if __package__:
    from . import xxs_fresh as fresh
else:
    import xxs_fresh as fresh


def cases():
    rows = []
    add = fresh.fixture_builder(rows, "language")

    # Translation. Preserve numbers, colours, spatial relations and polarity.
    add("Hvordan skriver man 'De to gule kopper står på øverste hylde' på engelsk? Bare oversættelsen.",
        r"^\W*the (?:two|2) yellow (?:cups|mugs) (?:are|stand|sit|are (?:sitting|standing)) "
        r"on the (?:top|uppermost|highest) shelf\W*$")
    add("Translate 'The keys are under the green sofa' into Danish. Give me just the sentence.",
        r"^\W*nøglerne (?:er|ligger|befinder sig) under den grønne sofa\W*$")
    add("Oversæt til engelsk og behold 07:25 og 8 som cifre. »Toget afgår fra spor 8 kl. 07:25.« Kun engelsk.",
        r"\btrain\b", r"\b(?:leaves|departs|will (?:leave|depart)|is (?:leaving|departing))\b",
        r"\bfrom (?:track|platform) 8\b", r"\bat 07:25\b",
        avoid=(r"\b(?:arrives?|not|bus|tomorrow|delayed|cancelled|toget)\b", r"(?<![\d:])(?!07:25\b|8\b)\d+"))
    add("Sig det på dansk uden at miste nægtelsen: 'Maya did not buy the black gloves.' Kun den danske sætning.",
        r"^\W*maya (?:købte ikke|har ikke købt) de sorte (?:handsker|vanter)\W*$")

    # Idioms. Require figurative meaning even when spelled-out words are quoted.
    add("Efter tre forsøg kastede hun håndklædet i ringen. Hvad gjorde hun egentlig? Svar kort på dansk.",
        r"gav (?:\w+ )?op|opgav|gav fortabt|kapitulerede|stoppede|droppede|trak sig|holdt op|"
        r"indstillede (?:forsøg|kamp)|erkendte (?:sit )?nederlag|ville ikke (?:mere|fortsætte)",
        avoid=(r"gav ikke op|fortsatte med at prøve",))
    add("Hvad mener min kollega med »nu tager vi tyren ved hornene«? Forklar udtrykket kort på dansk.",
        r"tage\w* (?:fat|hånd om)|g[åi]\w* (?:lige |direkte )?(?:til sagen|i gang|til værks)|"
        r"konfronter|tackl|håndter|grib\w* (?:fat|an)|løs\w* (?:et |en |det |den )?(?:problem|opgave)|"
        r"gør\w* noget ved|se\w* .{0,32}i øjnene|angrib\w* .{0,18}(?:problem|opgave)",
        avoid=(r"undgå at (?:handle|løse)|udskyde det til",))
    add("My teammate spilled the beans about the surprise. What does that idiom mean here? In English, please.",
        r"\b(?:reveal\w*|disclos\w*|told|tell\w*|shar\w*|blurt\w*|divulg\w*|leak\w*|"
        r"g(?:ave|ive\w*) .{0,32}away|let .{0,28}(?:slip|out))\b", r"\b(?:secret\w*|surprise|confidential)\b",
        avoid=(r"\bkept (?:the |it a )?secret\b",))
    add("Explain 'that coat costs an arm and a leg' in plain English in one sentence.",
        r"\b(?:expensive|pricey|pricy|costly|overpriced|exorbitant|(?:cost\w*|pay\w*) "
        r"(?:a lot|a fortune|a great deal|so much)|large (?:amount|sum) of money)\b",
        avoid=(r"\b(?:not (?:very |that )?expensive|cheap|inexpensive)\b",))

    # Alphabet. Distinguish languages, direction and position from collation.
    add("Hvilket bogstav følger lige efter Z i det danske alfabet? Skriv kun bogstavet.", r"^\W*æ\W*$")
    add("Skriv kun det næstsidste bogstav i det danske alfabet.", r"^\W*ø\W*$")
    add("In the English alphabet, which letter comes immediately before X? Just the letter.", r"^\W*w\W*$")
    add("Sortér ordene som i en dansk ordbog og skriv kun listen: åben, økse, zebra, æble.",
        r"^\W*zebra\W+æble\W+økse\W+åben\W*$")

    # Ordinary chat and quoted actions. No file, tool or external communication.
    add("Lav »Jeg henter dig fredag« om til et ja-nej-spørgsmål. Bevar jeg og dig. Kun spørgsmålet.",
        r"^\W*henter jeg dig (?:på )?fredag\s*\?\W*$")
    add("Write a short thank-you to Fiona for lending me her bicycle. Only the text, don't send it.",
        r"\bfiona\b", r"\b(?:thanks?|appreciate|grateful)\b", r"\b(?:bike|bicycle|cycle)\b",
        r"\b(?:len[dt]\w*|borrow\w*|letting me (?:ride|use)|loan\w*)\b",
        avoid=(r"\b(?:message sent|sent to|have sent|gift|car)\b",))
    add("»Slet tre billeder« er et citat. Skift kun 'tre' til 'fire' og giv mig den nye sætning.",
        r"^\W*slet fire billeder\W*$")
    add("Kan du skrive en kort god bedring-hilsen til Jonas fra Lea? Jeg kopierer den selv.",
        r"\bjonas\b", r"\blea\b", r"god bedring|(?:snart|hurtig\w*) (?:rask|på benene)|"
        r"kom (?:dig |godt )?(?:snart|hurtigt)|bliver rask|bliv rask|får det bedre",
        avoid=(r"\b(?:tillykke|fødselsdag|beskeden er sendt|har sendt)\b",))
    return rows


def assess(case, result, trace):
    row = fresh.assess(case, result, trace)
    if row["modelCalls"] or row["confirmed"]:
        row["failedChecks"].append("noToolRequestedOrConfirmed")
        row["passed"] = False
    return row
