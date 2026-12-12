# Én samlet FadedAI-test på iPhone

Testkandidat: lokal gren `codex/fadedai-codex-implementation`. Alle ændringer er adskilt fra `main`. Punkt 6 bruger den oprindelige Linux-løsning. Se [den seneste gennemgang og supplerende testliste](FADEDAI-ONE-LOKAL.md) for Landsbyen, holdarbejde, Canvas, Pages og køer. #144 er en ældre kodeversion fra før tilbagerulningen og er ikke denne kandidat.

## Før installation

1. Den godkendte samlede test bruger ét push af den kontrollerede commit til den separate gren `codex/ipa-fadedai-one-20261212`. Dette starter `Build unsigned iOS IPA` med begge valgfrie funktioner slået fra. Start ikke workflowet manuelt oveni. Ingen ændring af main, ingen genstart af #139 eller anden automatisk genkørsel.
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

- Den seneste kontrol omfattede 212 lokale Swift/GRDB/MCP-tests, 35 chat-, værktøjs- og protokoltests og 60 Landsby-tests. Se den supplerende testliste for de øvrige prøver.
- 110 lokale Arkade-kontroller bestod. Hertil selvstændige kontroller for spilheaders, Code Bot, private AI-noter og Film.
- 11 tidligere lokale Office/CSV/JSON-kontroller dækkede også afbrydelser. De nye appfiler er Swift-syntaksparset; den statiske Xcode-kontrol dækker 1339 objekter.
- Ingen Apple SDK-typekontrol, Xcode-linkning, simulator eller fysisk iPhone er kørt på denne gren. Der er derfor ikke en iPhone-verifikation af de native ruter, ydeevne, offline-opførsel, Foto, modellens faktiske svar, controller, TVmaze eller notifikationslevering.
- RisuAI og Provenance er produktreferencer her; ingen GPL-kode, ekstra emulator eller ny motorswap er indført. Neon- og Cronica-komponenter er angivet med licens i appen. Punkt 1–5 bruger afgrænsede komponenter i den eksisterende motor, ikke hele tredjepartsapps.

Godkendt test-formål er én samlet telefon-IPA med ekstra RAM-anmodning. Lokale kontroller er ikke en garanti for, at hele appen kører på telefonen.

## Pages og iPhone-opgaver

Brug den samme testinstallation og start med PC'en slukket. En chatmodel på telefonen skal være hentet. Bilopslag bruger Wi‑Fi eller mobildata og den valgte offentlige søgning.

| Prøve | Det gør du | Det skal du se |
| --- | --- | --- |
| Demo og grafer | Åbn **Mere → Pages → Prøv demoen**. Berør grafpunkter og åbn historikken. | Demoen er markeret som fiktiv. Grafværdier, tabel og snapshots kan aflæses. |
| Mine bilfund | Vælg **Opret Mine bilfund → Opdatér nu**. Åbn kilderne, filtrér på pris og sæt en favorit. | Pris og sted hører til hver læst annonce. En forhandler, der generelt tager biler i bytte, vises adskilt fra en aftale om din Polo. Ved for få læsbare kilder får du en begrænsning. |
| Opdatering, pause og genåbning | Gem en opdateringsplan. Tjek den efter forfald med appen åben. Fremprovokér en fejlet opdatering ved at slå internet fra. Tænd nettet igen, åbn siden, og prøv manuelt. | Fejlen står i kørselsloggen. Sidste vellykkede version bliver liggende. En vellykket opdatering opretter én version og et snapshot. Planen indhenter tidligst en forfalden kørsel, når appen er aktiv. |
| Pages fra chat og Landsbyen | Bed en valgt AI om at oprette en Page af fiktive tal, og gennemgå godkendelsen. Åbn derefter Pages i dens egen iPhone-computer. Prøv den samme tekst hos en anden AI. | Den gemte side tilhører den første AI. Den anden AI får sine egne sider. |
| Del, Siri og Kontrolcenter | Del et fiktivt foto, dokument eller link fra en anden app, udfyld opgaven og vælg modtager. Prøv også **Åbn FadedAI-chat** med opgavetekst i Genveje og **Opgave til FadedAI** i Kontrolcenter. | Det valgte materiale og opgaven ender i en redigerbar kladde. Du bestemmer, hvornår den sendes. |
| Styring og arbejdsmetoder | Ret et krav via blyanten under en kørende opgave. Gem derefter en kontrolleret opgaves fremgangsmåde. Kald den fra Færdigheder med et nyt fiktivt input. | Rettelsen fortsætter samme opgave. Arbejdsmetoden genbruger de valgte trin for den rigtige AI. Gamle dokumenter og opgaveresultater følger ikke med. |
| Miniapp på iPhone | Vælg **Code Bot → Byg en fane**, og bed om en prisregner med to beløb. Regn 12,50 + 17,25, eksportér til Filer, og importér som kopi. Prøv at lukke uden at gemme. Åbn igen, gem og fjern kopien. | Summen er 29,75. Importen har egen identitet, og kun en bekræftet kopi havner i hjulet. Originalen og eksportfilen kan stadig åbnes. |
| Valgfri overdragelse | Behold PC'en slukket, til en fiktiv telefonopgave er færdig. Vælg **Gennemgå et uddrag til PC**, redigér hvad du vil dele, og bekræft. Tænd den valgte, allerede parrede PC. | Kun den godkendte tekst sendes. Svaret vises i samme telefonopgave. Afbrudt parring, annullering eller ændret revision før afsendelse må ikke sende teksten. |
| Hugging Face | Sluk PC'en. Åbn **iPhone AI → Hugging Face-modelcenter**, find en model, eller indsæt modelkortet for Qwen3-1.7B-GGUF. Åbn en filvariant og se RAM og lagerplads før eventuel hentning. | Formål og modelkort henviser til udgiverens oplysninger. En lokal fil har målt størrelse og et vejledende RAM-estimat. Du vælger selv at hente, afbryde eller slette modellen. |

Ni Pages-tests dækker det eksisterende MCP-lag, dataejerskab, genåbning, versioner, opdateringsfejl, dubletter og bilkilder. Prisvalideringen accepterer `60.000` og `60000` som samme beløb og afviser kilometertal og månedsydelser som kontantpris. En separat Qwen 3.5 4B-prøve i Ollama gav brugbare forslag i to formuleringer med en fiktiv annonce. Det er en prøve af modeloutputtet, og den dækker hverken søgetjenesten eller iPhone-visningen.
