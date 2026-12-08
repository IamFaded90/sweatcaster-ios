# Én samlet FadedAI-test på iPhone

Testkandidat: lokal gren `codex/fadedai-codex-implementation`. Alle ændringer er adskilt fra `main`. Punkt 6 bruger den oprindelige Linux-løsning, og Landsbyen er ikke ændret. #144 er en ældre kodeversion fra før tilbagerulningen og er ikke denne kandidat.

## Før installation

1. Først efter nyt, udtrykkeligt ja: push kun den separate gren og start præcis én ordinær `Build unsigned iOS IPA` på dens aktuelle commit. Begge valgfrie workflow-input skal være standard (false). Push på denne gren matcher ikke workflowets push-filter. Ingen ændring af main, ingen genstart af #139 eller anden automatisk genkørsel.
2. Verificér at GitHub-kørslen har samme commit og at det endelige `FadedAI-AltStore-memory-request.ipa` faktisk har `com.apple.developer.kernel.increased-memory-limit`. Installér først efter backup af vigtige appdata, hvis der skiftes signeringsmetode. Gem IPA'ens SHA-256 og den aktuelt fungerende version til tilbagerulning.
3. Efter installation: tjek at FadedAI åbner. Hvor muligt kontrollér forespørgslen i den signerede pakke og at profilen tillader den. Ellers marker signeringen som ubekræftet. Med PC slukket eksporteres fejllog fra Indstillinger → PC og ressourcer. Notér model, RAM-forbrug og tilgængelig app-RAM før og under en lokal opgave. En RAM-anmodning er ikke dokumentation for ekstra RAM givet af iOS.

## Brug én installation til alle punkter

| Punkt | Hvad du gør på iPhone | Forventet resultat |
| --- | --- | --- |
| 1 AgentRunKit | I samme chat: skriv først »Hej« og derefter »Sammenlign de to fiktive tilbud, jeg har valgt«. | Hilsnen bruger ikke et værktøj. Tilbudsopgaven vælger relevant værktøj uden at du vælger tilstand. |
| 2 PocketPal AI | Afbryd eller fjern én aftalt testforbindelse. Gå tilbage, og genoptag. | Svaret skelner mellem det gemte delresultat og et ubekræftet trin. Ingen gentagelse af et bekræftet resultat. |
| 3 PhoneClaw | Bed om at forklare sidste resultat. Skriv derpå »ret kun fragten fra 40 til 240 kr.« | Samme opgave, ingen ny handling for forklaringen. Rettelsen justerer totalen uden at ændre øvrige krav. |
| 4 Pi | Ret et krav mens en fiktiv opgave arbejder. | Det næste værktøjstrin bruger rettelsen; et allerede udført trin gentages ikke. |
| 5 mobileLLM | Test en længere, flersproget samtale med to valgte kilder og nyt krav. | Det aktive krav og seneste verificerede kilde bevares, eller begrænsningen oplyses tydeligt. |
| 6 Oprindelig computer | Åbn den eksisterende Linux-terminal. | Samme forløb og runtime som før. Ingen OpenMinis-installation. |
| 7 OpenIntelligence | Vælg to PDF'er med samme udtryk, Excel med flere ark og et foto. Afbryd en flersidet import og vælg samme fil igen. | Genoptagelse bevarer de læste sider og de rigtige kildeplaceringer. Ulæste og begrænsede sider er markeret. Et andet dokument med samme navn må ikke genbruge importerede sider. |
| 8 Neon Vision Editor | Åbn Code Bot → Projekter på iPhone. Redigér to dokumenter, genåbn, se HTML/Markdown/SVG og sammenlign. Markér én linje og bed om en ændring. Test også Fanebyggerens projektkopi. | Original, øvrige filer og fanehjulet er uændrede. Kun markeringen gives til den lokale AI. Projektvisningen er statisk; den gamle interaktive forbliver tilgængelig. |
| 9 RisuAI-forløb | Opret en fiktiv note hos én AI. Brug hendes private samtale, genoptag et ældre emne, og prøv et foto med tekst. Åbn Holdchat og en anden AI. | Den første AI bruger den relevante note; andre ruter får ikke noten. Ved foto uden tekst oplyses begrænsningen. Lumi-stemmen er uændret, og den private session gemmes ikke efter lukning. |
| 10 Provenance-forløb | Importér et lovligt testspil, vælg et omslag, gem et checkpoint, luk og åbn igen. Prøv ekstern controller med Standard og Byt A og B. | Spilmetadata vises, originalen bevares, det rigtige save state-billede vises når det findes, og controllerens menu/skærmstyring ændres ikke. |
| 11 Cronica | Åbn Film → Min se-liste. Tilføj en film og en serie, vælg serien præcist på TVmaze, markér en episode, og sæt/fjern én testpåmindelse ved dokumenteret tidspunkt. Prøv Filmvennen og eksisterende afspilning. | Set-status overlever genåbning, favoritter/samlinger virker, og en tvetydig titel må ikke give forkert privat historik. Datoen er kildens udsendelse, ikke en dansk streaminggaranti. |

PC slukket er standard for test. Brug Wi-Fi eller mobildata ved offentlig søgning, Wikipedia eller TVmaze; prøv også frakoblet for de lokale funktioner. Brug fiktive dokumenter og kontodata. Notifikationstilladelse og eventuelt Photos/iCloud-adgang testes, når funktionen selv beder om det. Kontroller dansk tale og eksisterende Cast funktion, uden at ændre Lumis stemmevalg.

## Hvad er allerede kontrolleret?

- 154 lokale Swift/GRDB/MCP-tests samt 26 chat-, værktøjs- og protokoltests bestod.
- 110 lokale Arkade-kontroller bestod. Hertil selvstændige kontroller for spilheaders, Code Bot, private AI-noter og Film.
- 11 tidligere lokale Office/CSV/JSON-kontroller dækkede også afbrydelser. De nye appfiler er Swift-syntaksparset; den statiske Xcode-kontrol dækker 1317 objekter.
- Ingen Apple SDK-typekontrol, Xcode-linkning, simulator eller fysisk iPhone er kørt på denne gren. Der er derfor ikke en iPhone-verifikation af de native ruter, ydeevne, offline-opførsel, Foto, modellens faktiske svar, controller, TVmaze eller notifikationslevering.
- RisuAI og Provenance er produktreferencer her; ingen GPL-kode, ekstra emulator eller ny motorswap er indført. Neon- og Cronica-komponenter er angivet med licens i appen. Punkt 1–5 bruger afgrænsede komponenter i den eksisterende motor, ikke hele tredjepartsapps.

Godkendt test-formål er én samlet telefon-IPA med ekstra RAM-anmodning. Lokale kontroller er ikke en garanti for, at hele appen kører på telefonen.
