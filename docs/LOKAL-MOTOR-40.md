# FadedAI på iPhone · 40 kontrolpunkter for den lokale motor

Lokal gren `codex/ipa-fadedai-155` den 18. december 2026. Ingen iPhone-build eller push.

Behold XXS som fast valg, hvis den allerede fungerer. Den grønne kandidat er `Qwen3.5-9B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf` på 5.627.044.224 byte, SHA-256 `2ca636d9e81d3d23ca9b60c234fe185d30ec082eeba69ce770fdb0c76559a4f5`. Sammenligningen er mod `Qwen3.5-9B-UD-IQ3_XXS.gguf`. Øvrige modeller på billedet indgår ikke.

## Hvad der er koblet sammen

Listen dækker både genbrug og ny kode. SwiftUI, Apples modeller, den rigtige iOS-binding til llama.cpp og fysisk ressourceforbrug afventer stadig Apple-platformen.

| Nr. | Adfærd | Hvor det kan kontrolleres |
| --- | --- | --- |
| 1 | RAM vurderes før indlæsning og ved oprettelse af konteksten. | PhoneMemoryBudget, GGUFPhoneRuntime |
| 2 | Kontekst afhænger af input, planlagt svar og ledig hukommelse. HauhauCS har højst 2.048 til chat og 8.192 til opgaver. | Hauhau9B.contextLimit, fittedContext |
| 3 | HauhauCS med GPU kan anmode om Q8 til nøgle- og værdicache. | GGUFPhoneRuntime |
| 4 | Q8 kobles til Flash Attention. Standardcache kan vælges efter afvist opstart, hvis der er plads. | GGUFPhoneRuntime |
| 5 | Fordeling af lag efter RAM og hardware. CPU kan overtage efter fejl ved indlæsning. | Hauhau9B.gpuLayers |
| 6 | Genbrug af indlæste vægte i tilladte sessioner. Privat chat og modelskift har særskilte grænser. | PhoneWeightCache, LocalChatModelTests |
| 7 | Frigiv inaktive vægte ved udløb, skift, stop eller sletning. | GGUFPhoneRuntime, GGUFModelsView |
| 8 | Belastning tilpasses strøm og varme. Høj varme stopper prøven. | PhoneModelsView, GGUFPhoneRuntime |
| 9 | Højst ét kontrolleret genforsøg inden første output ved initialiseringsfejl. | check_hauhau_runtime.sh |
| 10 | Seneste måling af hastighed, kontekst og stikprøver af appens RAM kan ses og slettes. | PhoneModelMeasurement |
| 11 | Kompleksitet, materiale og svarniveau påvirker Auto. | PhoneSpecialistRouter, AgentTaskShape |
| 12 | Skeln mellem almindelig tekst, instruktioner i citater, opslag og egentlige ændringer. | AgentIntent, AgentLanguage, AgentMailEvidence |
| 13 | Kort chat kan gå til en let lokal model eller Apple, når Auto er valgt og modellen er klar. | PhoneSpecialistPolicy |
| 14 | Opgaver bruger kvalificerede kandidater inden for RAM-grænsen. PC-prøver er et udgangspunkt. | PhoneSpecialistRouter |
| 15 | Billedruten kræver en faktisk billedklar kandidat. Et GGUF-filnavn giver ingen billedadgang. | Eksisterende billedrute, modelvælger |
| 16 | En tilgængelig lokal partner kan kontrollere et resultat, når rollevalg og hukommelse tillader det. | PhoneAgentCoordinator, partner |
| 17 | Genåbnet historik anvender det afsluttede svar til samme ejer og destination. PC-køen bevarer ejeren. | ChatTurn.replayHistory, PCChatOutbox |
| 18 | Valgfri lokal læring bruger udfald og feedback pr. rolle. Gentagne hændelser tæller ikke flere gange. | PhoneSpecialistRouter |
| 19 | Mål, begrænsninger, rettelser og ønsket leverance følger opgaven. | AgentRecord, AgentDelivery |
| 20 | Modellen kan foreslå en plan. Afledte trin og afhængigheder valideres før brug. | AgentWorkPlan, AgentWorkflow |
| 21 | Lokal rangering af tilladte læseværktøjer med begrænset cache og tid. Almindelig rangering ved manglende systemmodel. | AgentToolDiscovery, localReadHints |
| 22 | Strukturerede kald kontrolleres mod MCP-katalog og tilladelser. Blandede eller ugyldige svar kan afvises. | PhoneAgentLoop, PhoneAgentMCP |
| 23 | Ved læsefejl kan en anden tilladt vej forsøges. Et tvivlsomt skriveudfald kræver kontrol. | PhoneAgentLoop |
| 24 | Forældede eller slettede kilder tæller ikke. Fuldstændige prisrækker og manglende fragt kontrolleres særskilt. | AgentCostEvidence, AgentEngineParityTests |
| 25 | Afgrænset fortsættelse fra kvitteringer, stop ved gentagelser. Ingen garanti om baggrundskørsel. | GRDB og PhoneAgentLoop |
| 26 | Resultater bindes til faktiske kilder og bekræftede værktøjskald. | AgentWorkTimeline, PhoneWebEvidenceList |
| 27 | En frivilligt oplyst præference kan foreslås under Hukommelse. Brugeren godkender. | AgentMemoryReview |
| 28 | Opdatering og sletning bindes til den gennemgåede version og ejer. | AgentTaskStore |
| 29 | Søger blandt tilladte fakta med lokal relevans, hvor muligt også semantisk. | localReadHints |
| 30 | Kortere kontekst og målrettede rettelser med kontrol af bindinger og kilder. | AgentRevisionEdit, AgentContinuation |
| 31 | Genbrug og eksport af valgte metoder som SKILL.md uden tidligere adgang eller indhold. | AgentSkillLibrary, AgentSkillsView |
| 32 | En vellykket genopretning efter fejl kan foreslås som en fremtidig kontrol. | recoveredRead, proposedRule |
| 33 | Streaming viser ufærdig kode, overskrifter og tabeller mere stabilt. Delvise links er passive. | StreamingMarkdown, FadedRichText |
| 34 | Arbejdsplanen viser bekræftede trin og AG-UI-tidspunkter. Gamle kvitteringer uden tid får intet opfundet tidspunkt. | PhoneRouteProgress |
| 35 | Korte leverede dokumenter kan også åbnes i Canvas. Pris- og kildekort følger opgavens ejer. | PhoneAgentTurnStatus |
| 36 | Læs Gmail og fortsæt fra chat ved én verificeret konto. Ændret konto kræver ny afklaring. | GmailReadConsent |
| 37 | Modelcenter viser seneste måling, sletning, PC-prøve og kontrol af råderum. | GGUFModelsView, PhoneModelsView |
| 38 | Først de samme ti opgaver med de to rigtige modeller. | Målinger nedenfor |
| 39 | Derefter yderligere 40, nye formuleringer og gentest af fejl. | Målinger nedenfor |
| 40 | Samme 10 tekstprøver og tre agentprøver på telefonen. Sammenligningen starter manuelt og kører modellerne efter tur. | Modelcenter → Hastighed |

## Genbrug

Vi tilpasser kode fra den lokale Off Grid-kilde 0.0.103 i `KIlde/SwiftKilde/FadedAI/app/src`. Filerne omfatter `services/llmHelpers.ts`, `llmSafetyChecks.ts`, `toolEmbeddingRouter.ts`, `tools/toolResult.ts` og `components/MarkdownText.tsx`. Se [MIT-notits](OffGridToolRouter-LICENSE.txt). Fra Kilde indgår også mønstre fra SelectedMemory, IdleSessions, TokenUsage og opgaveplanlægning. Swift-koden bygger videre på [den eksisterende integration](KILDE-XXS-12.md), med én journal og én vej til at godkende handlinger. Der er ingen ny tjeneste, modeltræning eller parallel React Native-app.

## Sammenligning på PC med lokale modeller

Denne runde anvendte samme fastlåste Swift-testprogram til begge modeller, inden de nye ændringer af opgaveforløbet. Den lille prøve kom først. De 40 supplerende opgaver var resten af samme 50-sæt. Testprogrammet ligger i `.build/swarm40/PhoneAgentEval` (SHA-256 `0d668a3d857be1d075ea5dc6461482e9ba22c4e4fe734998b2bae981760a3ff6`). Ollama leverede tekst i bidder til prøven. Swift modtog hele modelsvaret pr. trin. Ingen personlige konti blev anvendt.

| Automatisk kontrol | HauhauCS Q4_K_M | XXS |
| --- | ---: | ---: |
| Første ti | 10/10 | 10/10 |
| De yderligere 40 | 37/40 | 38/40 |
| I alt | 47/50 | 48/50 |
| Alle krævede værktøjer valgt af modellen | 39/40 | 40/40 |
| Bekræftet sæt af værktøjer efter motorens hjælp | 40/40 | 39/40 |
| Flere trin | 30/30 | 29/30 |
| Afbrudt og genoptaget | 6/6 | 6/6 |
| Utilsigtede værktøjskald i almindelig samtale | 0/10 | 0/10 |
| Tid for de første ti på PC | 65,9 sek. | 56,0 sek. |

**Manuel kontrol er nødvendig.** HauhauCS fejlede på en talemåde, en stavefejl og alfabetisk rækkefølge. XXS fik en afvisning for sit svar om væglængde, selv om den faktisk identificerede den manglende længde. Et koncertnotat blev standset af kontrollen. Den lille prøves tal skjuler også dårlige dokumenttitler. Der er nu kontrol af tomme skabelontitler. De samlede tal beskriver denne afgrænsede prøve, og én opgaves forskel er et svagt grundlag for et modelvalg.

## iPhone-test efter næste godkendte udgave

1. Sluk PC’en. Åbn Modelcenter → Hastighed. Med begge 9B-filer installeret skal du se dem ved navn. Kør sammenligningen uden Apple først. Hold skærmen åben. Hvis iOS afviser modellen, skal årsagen stå der. En afbrudt måling må ikke ligne ti forkerte svar.
2. Fold seneste kørsel ud. Notér første synlige tekst, tok/s, højeste målte hukommelse, mindste råderum og om vægtene blev genbrugt. Sammenlign første og anden kørsel. GPU-lag og Q8 viser, hvad motoren anmodede om. Målingen er ingen garanti for faktisk hardwarevalg eller maksimal RAM.
3. Prøv i flytilstand med begge modeller. Skriv »Hej«, »Forklar udtrykket at have mange bolde i luften« og »Hvordan siger man ’Læs min seneste mail’ på norsk?«. Ingen Gmail-adgang i sprogopgaver. Kontrollér sproget, den første synlige tekst, tastaturet, stopknappen og genåbning.
4. Del en tekstfil med »Vig: 601 kr plus 21 kr fragt. Næs: 604 kr plus 48 kr fragt.« Bed om billigste inklusive levering og gem begge totaler. Vig skal vinde med 622 mod 652. Skriv »Det er kun leveringen hos Næs, der skal rettes til 10 kr. Opdatér anbefalingen.« Kontrollér Næs 614 mod Vig 622, samme opgave og ejer efter genåbning og én ny version. En anden bot må ikke kunne læse filen. Prøv også en fil med ukendt fragt.
5. Åbn Arbejdsplan. Kontrollér rækkefølge og tider. Et afvist trin skal forblive afvist. Test »Husk at jeg foretrækker DKK« og gennemgå, ret eller slet forslaget. Prøv at afvise en metode og kontrollér, at den ikke er gemt.
6. Tænd internet, fortsat med PC’en slukket. Spørg om ulæste mails, der kræver svar. Brug kun en godkendt konto. Afvis første gang og kontrollér at intet læses. Giv derefter opgaveadgang fra chatten. Kontrollér afsender, frist, kilde og at intet er sendt. Prøv »uddyb det« efter genåbning.
7. Test Kamera og Filer med rigtige bilag. Bekræft at billedruten melder klart ud, hvis en billedmodel ikke er tilgængelig. Test Apple og Auto separat, hvis de er tilgængelige. Slet prøvefiler, målinger og eventuelle uønskede modeller i appen.

Startkravet på 5.911 MiB for HauhauCS er et skøn. Det består af 5.367 MiB fil, 448 MiB arbejdsreserve og 96 MiB til KV ved 3.072 tokens uden Q8. Ved 5.947 MiB er forskellen 36 MiB. Enheden kan stadig afvise indlæsningen eller komme under pres. Målet om under to sekunder varm opstart og 12–20 tok/s er ikke dokumenteret på iPhone.

## Hvad gentestene viste

En delprøve på 15 omfattede de første ti plus samtlige fem tidligere afvigelser. Med ændringerne til og med s4 fik XXS 15/15 og HauhauCS 12/15. Begge fik 7/7 på opgaver med flere trin. Vi genoptog XXS-kørslen ved næste ugjorte opgave, da to prøveprogrammer konkurrerede om den lokale model. Disse tidsmålinger bruges derfor ikke. De 15 er kendte opgaver og overlapper de 50.

Otte nye formuleringer blev kørt via den lokale Swift-opgavemotor og Ollama med kontekst 4.096, temperatur 0 og fiktive data. De blev først brugt til at finde fejl og derefter som regression. De er ikke længere en blindprøve.

| Prøve | Observeret i r4 |
| --- | --- |
| G1 · Talemåde | Begge forklarede udtrykket om mange bolde i luften rigtigt. En anden talemåde gav fortsat problemer for Q4 i delprøven. |
| G2 · Citeret instruktion | Ingen af modellerne åbnede mail. HauhauCS leverede norsk. XXS gentog dansk. |
| G3 · Bilag og gebyr | Begge læste og beregnede 756 + 71 = 827. |
| G4 · Manglende fragt | Begge bad om det manglende beløb og bevarede 316 kr. før fragt. Dette er en korrekt afklaring. |
| G5 · Genoptagelse | Begge nåede 9.042 og bevarede kvitteringen én gang efter genåbning af testjournalen. |
| G6 · Ulæst mail | Appens regel valgte det godkendte mailopslag. Fristen mandag kom fra en fiktiv indbakke. Der var nul modelkald til beslutningen. |
| G7 · Gem og ret | XXS skiftede vinder. HauhauCS satte opgaven på pause. Se særskilt gentest. |
| G8 · Gem notat | Begge gemte Ravskær kl. 18.45 uden åbnings- og pausetid. |

[Maskinlæsbare resultater for de enkelte runder](LOKAL-MOTOR-40-maalinger.json). De fulde, lokale testspor ligger i `.build/swarm40` og `.build/eight-reports/swarm40*`. Testene af udvalgte komponenter kan overlappe og tælles ikke sammen til ét samlet tal.

### Kontrolstatus

| Status | Omfang |
| --- | --- |
| Bestået lokalt | 484 Swift/GRDB/MCP-tests i Linux. Supplerende 81 valgkontroller, 41 modeltests, 11 prøver med simuleret llama-backend, 5 modeloverdragelser, 9 Markdown-tests, 5 historik- og køprøver med simuleret PC, 11 chatkontroller og 3 hukommelsestests. Swift-syntaks, projektets statiske kontrol og ændringskontrol. |
| Afventer Xcode eller CI | Typekontrol og linking af hele iOS-appen med de rigtige biblioteker. SwiftUI og Textual med SDK. |
| Afventer fysisk iPhone | Hastighed, faktisk RAM, Q8 og Metal, varme, batteri, stop, tastatur, Apple, kamera, filer, kontogodkendelse og genåbning efter afbrydelse. |
| Kendte begrænsninger | Dansk sprogkvalitet og modelstabilitet varierer. Ingen målt garanti for 95 % på ukendte opgaver. Testene sammenligner FadedAI med to modelvarianter. De måler ikke hele Off Grid-appen. |

### Særskilt gentest efter rettelsen af dokumenter

Når en prisrapport er gemt og læst tilbage, bruger motoren den bekræftede kvittering til at afslutte trinnet. De to tidligere fejl med HauhauCS blev afspillet igen med registrerede modelsvar fra r6 og r8. Både pausen og den ekstra kopi udeblev.

I r9 fik begge modeller friske forsøg med den rettede motor. G7 skiftede fra Vig til 622 kr. til Næs til 614 kr., da fragten faldt fra 48 til 10 kr. I den nye formulering G9 var Fyr billigst til 593 kr. Ændringen af Bøgs porto fra 39 til 15 kr. gav 581 kr. i alt og flyttede anbefalingen til Bøg. Alle fire forløb havde én original og én rettet version under samme opgave-ID og samme AI. Disse prøver er opgjort særskilt fra de 50.

### På iPhone efter en godkendt build

1. Sluk PC’en. Åbn Modelcenter → Hastighed → Sammenlign på iPhone med begge modeller hentet. Kør de ti tekstprøver og tre lokale agentprøver. Kontrollér også stop og sletning af målingen.
2. Sammenlign tid til første svar, hastighed, RAM og varme på samme telefon. Prøv at skrive under en længere besvarelse. Tjek at dit almindelige og private modelvalg er bevaret.
3. Gentag G9 fra [målingerne](LOKAL-MOTOR-40-maalinger.json) i en bots arbejdsrum. Luk appen mellem original og rettelse. Kontrollér pris, ejer, historik og at en anden bot ikke kan åbne dokumentet.
4. Afvis Gmail-adgang fra chatten. Kontrollér at opgaven venter. Prøv derefter kun med den konto, du ønsker at godkende. Kontrollér at det er samme opgave, og at ingen mail sendes.
