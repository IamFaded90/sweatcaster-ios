# Én samlet iPhone-testpakke: agent og levende Landsby

Den nyeste brugertest er samlet i [Kortfoto, tilbud og mailudkast med PC’en slukket](TEST-PERSONLIG-IPHONE-AGENT.md). Den omfatter turen fra chatten til den samme AI’s computer i Landsbyen. Nedenstående historik dækker også de ældre pakke- og landsbyprøver.

**Rettelse af en leveret besked er afprøvet med rigtige lokale modeller.** Modelrapporten viser de faktiske status-, tids- og formatændringer og deres begrænsninger. Fuld appkontrol, fysisk iPhone og en samlet accept af A/B/C udestår. [Modelrapport](PHONE-AGENT-MODEL-CHECKS.md)

## Lokal integration

Arbejdstræ: `workspace/fadedai-polish-build`, lokal gren `codex/fadedai-abc-local-20261205`. Udgangspunkt `47ae36553a3aa50f674ed44363717dbc4c2fbb43`. Sammenligningsgrenen `codex/fadedai-iphone-code-only-20261205` blev læst og hentet som `708ab4cd9dbe67927d89275fff74c995523b8cb4`. Tre overlappende filer blev samlet manuelt: AgentChatSending, GamingClipLibrary og GamingClipsView. Originalerne ligger i den lokale `.build/abc-integration/before`; integrationsoversigten i `.build/abc-integration/manifest.json`. Stemmerettelser fra den hentede gren blev ikke importeret i denne omgang. Ingen gamle Landsbygrene er hentet ind. Der er ingen commits, push, merge, eksterne kørsler eller deployment fra denne opgave.

Lokal kode og ikke-committet arbejde er bevaret, herunder sletning af indhold, Mixtape, musik/klip, Windows-arbejde og eksisterende video. #139 er ikke genstartet.

## Faktiske ruter

| Indgang | Integreret kæde | Grænse |
| --- | --- | --- |
| Almindelig iPhone-tekstchat | ChatTransport → PhoneAgentCoordinator → GRDB/PhoneAgentLoop → MCP → native værktøj → kontrolleret kvittering | Lokal model skal være klar; ingen automatisk skift af udbyder |
| Foto fra Kamera/Fotos | Eksisterende lokal vision/OCR → aflæst kildetekst → samme agent og værktøjskæde | Billedforståelse/korrekt variant skal afprøves på iPhone; uklare felter må kræve ét spørgsmål |
| Filer/vedhæftet tekst | Eksisterende dokumentimport/uddrag → source_read → samme opgave | Store dokumenter læses som uddrag; der må ikke påstås fuld læsning |
| Cloud valgt i almindelig chat | Samme agent, fast valgt og eksisterende provider → iPhone-værktøjer | Manglende nøgle/forbindelse er en fejl; ingen skjult fallback. Ikke alle specialvisninger er konverteret til denne rute |
| Bot-computer | BotComputerView → PhoneAgentComputerPanel → samme coordinator, owner-ID og arbejdsrum | En iPhone-computer er ikke et Windows-skrivebord. PC-panelerne kræver fortsat PC |
| Landsby | Samme GRDB-record → projection efter UUID → map/rum/status → samme detalje | Animation og behov er simuleret; de bruges ikke som bevis for en virkelig handling |
| Pakkeopfølgning | parcel_status → konkret godkendelse → eksisterende AssistantWatches → stabil varsels-outbox → status-snapshot i GRDB | Ingen døgnvagt. Vis sidste mail/registrering og tidspunkt for opslag, ikke live-transportørstatus |

A: `card_identity`, `web_search`, `web_read` og `card_sales` er integreret. Salgsbevis kræver en faktisk læst side med ordret uddrag, dato, offentlig pris, valuta og præcis variant inkl. sprog/grade. Skjulte accepterede tilbud og Cardmarket handler bruges ikke som konkrete salg. Valutakurser kræver en læst kilde og dato; uden dokumenteret kurs eller tilstrækkelige salg gives en begrænsning. Et beregnet maksbud er et forsigtigt overslag for selve kortet, ikke en afsendt handel eller en garanti for markedets værdi. Ukendt fragt og gebyrer vises separat. Strenge matchkrav kan afvise et reelt salg; det er en kendt begrænsning, der skal måles med rigtige kort frem for at udfylde hullerne med gæt.

B er nu almindelig overtagelse af en opgave fra delt materiale, ikke pakkesporing. `AgentContinuation` lader den valgte model skelne en rettelse, et spørgsmål om resultatet og en ny opgave. En rettelse gemmes atomisk i samme GRDB-record med samme task-ID/owner; tidligere kvitteringer og filer bevares som historik. Den aktuelle revision kræver nye kvitteringer. Et rent spørgsmål har kun læseværktøjer. Der er ingen kommandorute for tilbud eller Codex-status. Modellen får den faktiske tidligere værktøjstur i samtaleformat og den gemte kvittering som grundlag for næste trin. Den leverede fil genlæses og vises direkte; modellens afsluttende fritekst kan ikke erstatte den med en anden opsummering. En eksperimentel ekstra modeldommer gav falske afvisninger og er taget ud af produktionskæden; dens udviklingstest er ikke et kvalitetsbevis. Faktakvalitet vurderes særskilt fra kontrol af handlinger.

Proshop/PostNord-forløbet er bevaret som regression, inklusive stabile varslings-ID'er og fejlet enqueue/genstart. Det er ikke udvidet som produktmål. Fiktive mails bruges fortsat til test.

C: Rum og Kontor bruger samme BotComputerView. Tasks, fil-læsning, hukommelse og samtaler er afgrænset efter stabilt bot-ID; profiler med samme navn forbliver adskilte. Et bot-arbejdsrum læser ikke andre botters GRDB-opgaver eller hukommelse. Brugeren kan se sin samlede opgaveoversigt i Landsbyen. Profilspecifikke værktøjsvalg håndhæves igen ved selve kaldet. Eksisterende manuelt bekræftet PC-fildeling er bevaret; nye lokale delingsrettigheder er ikke automatisk tilføjet.

## Lokale kontroller før ændringen af tekstredigering

- 69 lokale Swift-kontroller består: kerne, MCP SDK, genoptagelse/revision, privat samtalekontekst, afvisning og tilbagekaldt gemning, kildebeviser, store salgsrapporter, kildestøttet kortsprog med dansk/engelsk navnematch, kontobinding, eksisterende DKK-præferencer og deres sletning, metadatakatalog samt den bevarede pakke-regression. De seneste regressioner omfatter skrevne salgsdatoer, valutakursens retning/enhed/alder, usolgte/udsolgte annoncer, korrekt JSON-historik, dubletter ved ændret filtitel, genoprettelse af slettede filer og afstemning mellem filbibliotek og opgaver. Mail-ID og konto valideres struktureret, herunder modstridende/ældre kvitteringer. Et nyt stop efter tre identiske skriveforsøg bevarer én fil og markerer opgaven som blokeret frem for færdig. Heri indgår negative tests af den valgfrie modelkontrolhook; den er ikke aktiveret i appen. Log: `.build/agent-eval-delivery/tests.log`.
- 101 eksisterende AI-integrationskontroller består med den faktiske Foundation-kompatible appkode, herunder arbejdsrumsfiler, UUID-adskillelse, genåbning, genveje og pakke-regression. En regression i “følge min PostNord-pakke” blev rettet; pakkefunktionerne er ikke udvidet. Log: `.build/agent-eval-output/ai-integration.log`.
- Alle 10 Promptfoo-kontraktscenarier består, inklusive rettelse uden ny opgave og stop af gentagen læsning. 39 faktiske AG-UI-hændelser validerer mod schema 1.0.5. De er kørt med samme seneste testprogram som de 69 Swift-kontroller. Resultater: `continuation-promptfoo-results.json` og `continuation-promptfoo.log`.
- Alle `App/*.swift` samt de ændrede native testfiler er syntakskontrolleret. `verify_project.py` kontrollerer 1309 objekter. Ingen fuld UIKit/EventKit/SwiftUI-typekontrol eller app-linkning på Windows. Native tests for flere filkilder, historiske ChatTurn-data, Landsbyens liv og dens reducerede gemmefrekvens kræver Xcode/CI.
- Nye fotoopgaver gemmes med stabilt id og en app-ejet kildekopi **før** fotoanalyse. Stop/genstart kan derfor bevare kilden. Slet opgave fjerner kildekopien, ikke originalen i Fotos/Filer. Native filbeskyttelse og genoptagelse af billedanalyse afventer iPhone.

## Kontrolmatrix

| Område | Bestået lokalt | Afventer CI/simulator | Afventer fysisk iPhone | Blokeret |
| --- | --- | --- | --- | --- |
| Kerne, GRDB, MCP, gem/genoptag, præcis godkendelse | Swift-testprogrammer | Fuld app-typekontrol | Suspension/RAM og brugerforløb | Xcode/iOS SDK findes ikke på denne Windows-maskine |
| A: kildekrav og fravalg af falske salg | Syntetiske sider/varianter | Native foto-rute | Faktisk kort, vision og adgang til aktuelle salg | Login-lukkede eller skjulte salgspriser kan ikke dokumenteres |
| B. Materiale → leverance → rettelse | Gemte før- og eftertekster er kontrolleret med lokale modeller. Testene dækker statusforkortelse, ét ændret aftalefelt og genberegning | Fuld app-typekontrol og filimport | Kamera/Filer, tastatur, lås/baggrund og samme opgave efter genåbning | Fri formulering ud fra lange kilder er endnu ikke kvalitetsgodkendt |
| C: ejeradskillelse og samme task-ID | GRDB og kombineret opgave/resultat | Nye VillageLifeContractTests | Kort, rum, Kontor, genåbning, zoom, tilgængelighed | Ingen påstand om at animation er afprøvet her |
| Kode/projekt | Swift-parser og verify_project | UIKit/EventKit/SwiftUI linking | Touch, tastatur og navigation | Buildstop respekteres |

Kontrakttests bruger en scriptet model. Derudover bruger `tools/run_phone_agent_real_model.py` installerede modeller, produktionens Swift-motor, GRDB og appens MCP-transport. Filerne gemmes og genlæses i en isoleret mappe. Efter genåbning sammenlignes opgavens ID, ejer og dokumenternes indhold. Resultater og begrænsninger er beskrevet i [modelrapporten](PHONE-AGENT-MODEL-CHECKS.md).

## Dansk testliste med PC slukket

Før test: Hav den kuraterede lokale instruktionsmodel og den eksisterende fotoanalyse klar, iPhone på Wi-Fi/mobildata og den eksisterende søgeforbindelse godkendt **på telefonen**. Mail er kun nødvendig til den bevarede pakke-regression. Kontroller forbindelser i indstillinger; et navn i modelmenuen beviser ikke adgang eller RAM-fit. Undlad at vælge Cloud, hvis hele testen skal bruge lokal inferens. Tillad notifikationer kun ved opfølgningsdelen. Brug to gemte bots med forskellige UUID'er; de må gerne hedde det samme. Se PHONE-AGENT.md for agentens særskilte tekstbudget og RAM-margin; korte ældre modeller og 9B-modeller skal afprøves særskilt, ikke antages egnede.

Fiktive delbare tekstfiler til B ligger i [testdata](agent-testdata/README.md). De er ikke appressourcer og indeholder ingen personlige oplysninger. Brug dem i den fælles chats Filer-handling efter en senere godkendt installation.

1. **A fra almindelig chat:** Vælg iPhone. Vedhæft et tydeligt kortfoto og skriv: “Hvilken præcis variant er det? Find dokumenterede solgte eksemplarer og giv mig et forsigtigt maksbud i DKK. Vis kilder, dato, fragt og gebyrer hver for sig.” Kontroller sprog, sæt, nummer, variant og grade. Ved tvivl skal ét afgørende spørgsmål vises. Søgetræffere alene må ikke optræde som verificerede salg. For få beviser skal give en klar begrænsning.
2. **A i bot-computer:** Start samme opgave hos bot A via dens iPhone-computer og bed: “Gem vurderingen som et dokument her.” Åbn resultatet via opgavelinket i chat, derefter Landsbyens status og bot A's filer. Det skal være samme task-ID/owner. Bot B må ikke kunne søge det frem med “Find mit kortresultat”. Slet dokumentet via det synlige slettevalg; originalfotoet bevares.
3. **B: overtag statusarbejde:** Brug chatværktøjet **Filer** til en tekstfil eller Kamera/Fotos til et screenshot med fiktive krav (uden PC, gemt resultat, ingen build) og status (kræver PC, ugemt kladde, 8 mock-tests, fysisk iPhone ikke testet). Skriv: “Sammenhold Codex' status med mine krav, find blokkeringerne, og skriv en besked, jeg kan sende. Start ikke en build.” Den skal levere en brugbar kladde, skelne mock fra fysisk test og hverken sende noget eller starte et build. Ret bagefter: “Tilføj også at mock-tests ikke beviser iPhone-adfærd. Gem beskeden som dokument.” Samme task-ID og ejer, tidligere udgave bevaret. Prøv en naturlig omformulering uden at vælge et værktøj. Importér også to separate tilbudsfiler, kontroller filnavne/sider og Fjern fil; skift AI/forbindelse før afsendelse og se, at vedhæftningen ikke deles automatisk.
4. **B: sammenlign tilbud og ret kravet:** Del A: 1.000 EUR + 40 DKK fragt, B: 7.600 DKK inkl. fragt, brugerens kurs 7,46 DKK/EUR. Skriv “Sammenlign de to tilbud i DKK og gem anbefalingen. Køb ikke noget.” A skal være 7.500 DKK og anbefales med prisbegrundelse uden køb. Ret: “A har 200 DKK ekstra i gebyr. Ret anbefalingen og gem den nye version.” A bliver 7.700, B er nu billigst; samme opgave, ny filversion, ingen opfundet budgetgrænse. Luk/genåbn mellem trinnene, og kontroller begge filer og historiske chatsvar. Prøv også “Læg din begrundelse i en fil til mig; ingen bestilling.”
5. **C demo:** Åbn Landsbyen → “Demo · simuleret”. Se ændret aktivitet/gang inden ti sekunder. Pause, genoptag og slå Reduce Motion til. Ingen model skal indlæses eller netværk være nødvendigt. Kontroller at Demo ikke indsætter Adam/Eva i dine gemte profiler.
6. **C rigtigt arbejdsrum:** Skift til “Min landsby”. Start B hos bot A via almindelig agentchat eller dens computer fra et rum. Gå tilbage til samme kortudsnit, og åbn opgaven fra Virkelige opgaver. Find samme task-ID, korrekte ejer, status og fil i bot A's computer. Åbn bot B med samme navn fra Kontoret: dens opgaver, filer, hukommelse og samtale skal være dens egne. Skift også agent i fælles chat; bot B må ikke automatisk få bot A's samtalekontekst. Brug beboerlisten ved små/overlappende figurer. En almindelig FadedAI-opgave uden profilejer vises i panelet uden gættet figur.
7. **Genoptagelse, net og tilladelse:** Start en flerstegsopgave, tryk Stop, lås/luk/genåbn og fortsæt fra detaljen. Den afsluttede fil/kalenderaftale må ikke blive oprettet igen. Afbryd nettet ved læsning af en kilde; et delresultat og præcis fejl skal bevares, og næste forsøg bruge samme opgave. Afvis en konkret kalenderhandling og nægt iOS-tilladelse: ingen handling må vises færdig. Se at godkendelsen viser korrekt konto og kalender/liste; ændr tilgængeligheden før udførelse og kontroller, at der ikke skrives til en anden konto som fallback. Usikkert skriveudfald skal kontrolleres under samme ID før retry. Stop og slet en opfølgning; intet nyt varsel bagefter. Regression for pakkevarsler bruger fiktive fixtures, ikke din indbakke.
8. **Navigation og forbindelser:** Gå ind i et tomt rum, tilbage, zoom/pan, ind i Kontoret og tilbage. Bevar rum/kortfokus. Afbryd/genetabler en valgfri PC-forbindelse: lokale bot-computere skal stadig åbne, og lokale opgaver må ikke blive PC-fejl. Prøv VoiceOver-listen og stor tekst. Kontrollér at animation og behovsdrift stopper uden for Landsbyen.
9. **Personlige præferencer:** Sig “Husk at jeg altid vil have priser i DKK”. Genåbn og spørg om et tilbud i euro uden selv at skrive DKK igen. Åbn Hukommelse → **Gemte chatønsker og tidligere oplysninger**, ret oplysningen og slet den igen. Nye GRDB-oplysninger har også Ret/Glem i den fælles hukommelsesvisning. Bot B skal ikke automatisk få bot A's private ønsker eller hukommelse; kun bevidst fælles ønsker er fælles.

## Open source-valg

| Projekt | Valg og begrundelse |
| --- | --- |
| [Pixel Agents](https://github.com/pixel-agents-hq/pixel-agents) | Kun reference: arbejde og ventende input projiceres fra hændelser. Ingen extension, Node, webview, kode eller grafik importeret; ingen uklar grafiklicens påført appen. |
| [Wudland](https://github.com/joexk1/wudland) | Kun produktreference. Relay-/desktop-setup indføres ikke. |
| [Tiled](https://github.com/mapeditor/tiled), [JSON-format](https://github.com/mapeditor/tiled/blob/master/docs/reference/json-map-format.rst) | Kun reference; eksisterende VillageMapLayout beskriver zoner/ankre enklere. Ingen runtime eller editorinstallation. |
| [swift-clocks](https://github.com/pointfreeco/swift-clocks) | Fravalgt som ny pakke. Eksisterende Date-parametre og SimulationEngine.clock genbruges til fixtures. |
| [Kenney Tiny Town](https://kenney.nl/assets/tiny-town) | CC0 undersøgt; ingen konkret grafikhul krævede import. Beholder de eksisterende assets. |
| [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) | Genbrugt i produktet, allerede pinned. In-process tools/list/call; ingen ny server eller HTTP-endpoint. Eksisterende MCP-SDK-LICENSE.txt følger pakken. |
| [GRDB](https://github.com/groue/GRDB.swift) | Genbrugt i produktet, revision 18497b6 (7.8.0), minimum iOS 17; appens minimum iOS 18 opfylder dette. MIT-note i GRDB-LICENSE.txt. |
| [AG-UI](https://github.com/ag-ui-protocol/ag-ui) | Genbrugt wire-format og status; schema 1.0.5 bruges til udvikling/test (MIT). Ingen frontend-runtime i appen. |
| [Tavily MCP](https://github.com/tavily-ai/tavily-mcp) | Eksisterende godkendte Tavily/Composio-søgning og extract genbruges. Ingen ny konto/server/dependency. |
| [GitHub MCP](https://github.com/github/github-mcp-server) | Fravalgt i produktpakken; A/B/C kræver ikke repo-adgang. GitHub-connectoren blev brugt læsende til sammenligning. |
| [Playwright MCP](https://github.com/microsoft/playwright-mcp) | Fravalgt i pakken; ingen iOS-browser eller ny PC-afhængighed. |
| [MCP Registry](https://github.com/modelcontextprotocol/registry) | Kun reference/discovery, ikke godkendelse eller automatisk installation. |
| [Glama MCP Registry](https://glama.ai/mcp/servers) | Undersøgt som udviklerkatalog. De konkrete huller var genoptagelse, modeldialog og kontrol af resultatet; de løses i eksisterende kode. Ingen kandidat krævede ny runtime, konto, adgang eller hosting. Ingen Glama-afhængighed i appen. |
| [Promptfoo](https://github.com/promptfoo/promptfoo) | Brugt til udvikling/test, pinned 0.127.0 (MIT), uden for iPhone-pakken. |
| [LangGraph checkpoints](https://docs.langchain.com/oss/python/langgraph/persistence) | Kun reference. Eksisterende GRDB-transaktioner og stabile handlings-ID'er genbruges; ingen Python-motor i appen. |

Nye runtime-pakker ud over den eksisterende agentbaseline: ingen. Der er ikke indført Cloudflare, Hermes, ny serverdrift eller mere stemmearbejde. Lumi, valgt stemme og eksisterende videoarbejde bevares; TikTok er ude af testen (fremtidig præference: engelsk tale og engelske undertekster).

## Ressourcer og sammenligning

Koldstart, installeret størrelse, IPA-størrelse og faktisk RAM/CPU kan ikke måles korrekt uden den godkendte appbygning og fysisk telefon. Efter build: noter IPA-byte, installeret størrelse i iPhone-lager, tid fra tap til brugbar almindelig chat og Landsby hver for sig. Mål Energy/CPU/RAM med Instruments for chat uden Landsby, 60 sek. demo, 60 sek. gemt Landsby og efter navigation væk. Ingen ny model hentes for at animere. Eksisterende billedcache og figurer genbruges. Kontroller særligt, at ticks og sprite-timelines stopper, og at almindelig chat ikke indlæser kort-assets.

Sammenlign Grok Bot, dot og Muse med samme kortfoto/salgsdatoer og de to B-opgaver ovenfor, hvor produkternes adgang tillader det. Notér brugbart korrekt resultat, kildebevis, manuelle indgreb, tid og genoptagelse. Ingen sammenligning er kørt mod konkurrenterne i denne omgang; der påstås ingen paritet.

## Først efter et nyt ja

Når indholdsblokeringen er løst, og kun native verifikation mangler, er den foreslåede eksterne handling at committe den gennemgåede lokale samling, pushe `codex/fadedai-abc-local-20261205` og starte præcis én workflow_dispatch af iPhone-workflowet på denne gren, inklusive AltStore-pakken med RAM-anmodningen. Grenen udløser ikke automatisk workflowet ved push. Ingen af handlingerne er udført, og #139 genstartes ikke. Der anmodes ikke om build, mens en kendt indholdsblokering står åben.
