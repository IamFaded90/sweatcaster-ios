# Landsbyen og de ti arbejdsmetoder

12. december 2026 · Lokal kode på `codex/fadedai-codex-implementation`. PC-ændringerne findes også i `fadedai-polish-build/backend`, som har de seneste Windows-funktioner. Den kørende PC-udgave og iPhone-installationen er uændrede.

## Hvad man kan gøre

| Sted | Valg | Hvad der sker |
|---|---|---|
| Chat → iPhone → + → iPhone-metoder | Research til Page, Bilag til Page | Agenten læser en webside eller dit materiale, ser efter eksisterende Pages og viser et forslag til godkendelse. Resultatet knyttes til den konkrete Page og den rigtige AI. |
| Samme sted eller i en agents gemte chat | Tjek min regning | Læsning og beregning skal have kvitteringer. Der er ingen betaling. |
| Samme sted | Passer tiden fra mailen? | Kræver adgang til Gmail og kalender. Leverer forslag til svar. Metoden kan hverken sende mail eller booke tiden. |
| Samme sted | Min dag med pauser | Læser aftaler og påmindelser og foreslår en plan. |
| Windows → Arian → Dit arbejdsområde → Arbejdsmetoder | Sammenlign tilbud, Skriv et svarudkast, Få overblik over sagen | Du vælger en sag og ser kilder og model. Rettelser tager udgangspunkt i det gemte arbejde. |
| Samme sted | Undersøg et emne, Fra idé til designbrief | Den første bruger din gennemgåede offentlige søgning. Den anden bruger din tekst. Begge ender i et lokalt dokument. |

Metoderne er valgfrie. De sætter et afgrænset forløb i gang på den valgte enhed. iPhone kræver en klar lokal model. Web og Gmail bruger net. Der er ingen automatisk skift af leverandør. Kvitteringer dokumenterer værktøjernes handlinger. Modeltekst og beregningernes forudsætninger skal stadig sammenholdes med kilderne.

Pages viser seneste gennemførte opdatering, et eventuelt fejlet forsøg og det tidligste næste tjek. Et fejlet forsøg bevarer indholdet. En planlagt tid er ikke en garanti for baggrundstid fra iOS.

## Sådan lever Landsbyen

Skaberens gaver findes lige under kortet. Hold også fingeren på en figur for at give den en gave. **Beboere** viser behov, ønsker og venskaber. **Projekter** viser, hvad de selv bygger. **Historie** gemmer de seneste 40 begivenheder.

- Nye beboere er unge. Fra dag 7 er de voksne, fra dag 30 erfarne og fra dag 90 ældste. Grundlæggere uden en registreret fødselsdag starter som voksne. Alder fjerner aldrig en AI. I demoen går der en aldersdag på 15 aktive sekunder. I den gemte verden følger alderen kalenderen.
- Beboerne opsøger caféen, øver sig, besøger andre rum og hviler. To gennemførte møder giver venskab og fem giver nært venskab. Ældste lærer fra sig. En AI med en igangværende opgave kan afbryde et møde uden at få en falsk social belønning.
- Morgensol giver energi, Festbord inviterer til samvær og Idéglimt øger arbejdsglæden. Et opfyldt ønske bidrager dobbelt. Hver figur kan få en gave pr. 45 aktive sekunder.
- Beboerne bygger Læselunden, Friluftsbiografen, Stjernehaven og Langbord på torvet. Efter seks bidrag får stedet en synlig forbedring og en varig fordel. Når to beboere har tid, fejrer de åbningen på caféen. En afbrudt indvielse afventer et gennemført møde.
- Hverdagen og gavetid står stille uden en aktiv landsbyvisning. Der opfindes ingen aktivitet under fraværet. Spillet bruger den eksisterende simulator, lokalt gemte behov, egne figurer og nye små pixelmotiver. Agentopgaver bruger fortsat opgavejournalen. En gave ændrer ingen værktøjsrettigheder.
- Demoen er adskilt fra gemte profiler, opgaver, gaver og egen baggrundslyd. Den gemte landsbybog bevares, selv hvis profillisten er midlertidigt ufuldstændig. **Historie → Slet landsbybog** kræver bekræftelse og nulstiller spillets relationer, projekter, gaver og historik. Profiler, fødselsdatoer, behov, filer og rigtige opgaver bevares.

## Hvor idéerne kom fra

[Alle 16 projekter, versioner og licensvalg](OPEN-SOURCE-REVIEW.md). AG-UI og opgavejournalen genbruges. OpenUI inspirerede native godkendelseskort med faste felter. OpenWorker og Open Design inspirerede adskillelsen af arbejdstrin, kilder og visning. Der er ingen ny installeret server, browser, proxy, app-SDK eller stemmetjeneste.

[REA](https://github.com/morluto/rea) 7.1.0 blev brugt som selvstændigt udviklingsværktøj i en lokal arbejdsmappe. Strukturanalysen dækkede fire valgte JavaScript-filer fra hvert program. Den viser tilstedeværelsen af brugerflader og datafelter. Den måler ikke programmernes faktiske præstationer eller deres modelkvalitet.

| Kilde | Undersøgt | Anvendelse i FadedAI |
|---|---|---|
| Installeret OpenBot | WorkflowsPage, routine-schedule-ui, agent-requests, ipc-skills | Forståelige arbejdsmetoder, adgang før start, sidste vellykkede kørsel og genforsøg. |
| Grok Bot 0.78.1 fra den lokalt gemte, signerede installationspakke | team-bot-memories-list, team-setup-new-skill-dialog, unrequested-meeting-approval, send-imessage-approval | Afgrænsning pr. AI, gennemgang af konkret indhold og synligt skel mellem en kladde og en handling. |

Installationsprogrammet blev pakket ud til analysen uden at blive kørt. Ingen chatdata, kontonøgler eller privat hukommelse indgik. Der er ikke indlejret programkode eller grafik fra OpenBot eller Grok Bot. De midlertidige programkopier og store analyser blev fjernet igen. De korte lokale resuméer ligger uden for appen i den ignorerede mappe `.build/review-rea`.

- OpenBot · `ev_ade6fa51ca81697e38d02f8b9df0f9fbf9d0230eb9ed0a8f4b9d531bbe123cd1`
- Grok Bot · `ev_d88699757a6ca6e2f3ea6038e4dc27c6ea02c6c8b160464e045ed9f2c97ec9b5`

## Afprøvet lokalt

| Kontrol | Resultat | Afgrænsning |
|---|---|---|
| `tools/check_village_life.sh` | 54 bestået | Swift-test af bl.a. aldring, pause, gaver, møder, afbrudt indvielse, genåbning og identitet. Apple-specifikke visninger er udeladt. |
| `tools/check_phone_agent.sh` | 177 bestået | Blandt andet GRDB, MCP, rettigheder, arbejdsmetoder og Pages med testdata. |
| `tools/check_ai_integration.sh` og `tools/check_chat_reply.sh` | 117 og 35 bestået | Lokale regressionstests. Antallene er pr. testkørsel. |
| Windows-kilde og eksisterende API-miljø | 43 bestået | Tests for desktop_skills, desktop_agent, desktop_app og desktop_cases inkl. tilbagetrukket iPhone-deling. Kørte uden net i PC-motorens miljø med dens DTO. |
| Lokal Qwen3.5 4B på Windows | Gennemført på fiktive data | A til 300 + 25 mod B til 320 gav B. Ved fragt 10 blev A billigst til 310. I en separat kladde blev tidspunktet ændret, mens torsdag og Aalborg blev bevaret. |
| Projektkontrol og Swift-syntaks | Bestået | Ingen Apple-typekontrol, app-kørsel, installation eller ændring af genvej. |

## Test på iPhone med PC’en slukket

1. Åbn Landsbyen → Demo → Skaberens gaver. Giv én figur et Festbord og se flagene på kortet. Hold øje med ændret alder efter 30–50 aktive sekunder. Prøv Nulstil demo.
2. Skift til Min landsby. Kontrollér navne og figurer. Giv én AI sit ønskede gode og se to trin på et ufærdigt projekt. Åbn en bygning, gå tilbage og luk appen. Samme AI skal have gaven i historikken efter genåbning. Demogaver må ikke dukke op.
3. Lad beboerne mødes og færdiggøre en bygning. Vent til to er ledige i dagtimerne. Tjek indvielsen i Historie. Prøv pause, zoom, Reducer bevægelse og VoiceOver.
4. Vælg iPhone og en klar model. Åbn + → iPhone-metoder → Tjek min regning. Tilføj et testbilag med 300 kr., fragt 25 kr. og total 335 kr. Forvent 325 kr. og en afvigelse på 10 kr. Kontrollér læse- og regnetrin i opgaven.
5. Prøv Bilag til Page. Afvis første forslag og kontrollér, at ingen side blev gemt. Godkend et nyt forslag og åbn siden fra den rigtige AI. Kontrollér, at en anden AI med samme navn ikke kan åbne den. Slet testsiden fra Pages. Et gammelt link skal ikke åbne en genoprettet side ved samme navn.
6. Prøv Research til Page med et offentligt link og internet. Afbryd nettet ved en opdatering og tjek seneste gennemførte version, fejl og genforsøg. Kontrollér rigtige kilder. Prøv derefter en testmail mod din kalender og Min dag med pauser. Ingen af disse to metoder må sende eller booke noget.

På Windows efter en særskilt installation kan du gentage tilbudstesten, rette fragten, genåbne dokumentet og slette testresultatet. Originalerne skal blive liggende. Bekræft, at det viste søgeudtryk er det eneste, der sendes ved en offentlig researchopgave.
