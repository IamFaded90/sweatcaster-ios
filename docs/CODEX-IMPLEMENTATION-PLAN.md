# FadedAI: Codex-planens 11 projekter

Produktmål og anvendelse følger Codex-tråden **FadedAI iOS-app**. Det er ikke nok, at et projektnavn kan knyttes til en tilfældig ændring. Mærk delvis integration som delvis. Skift ikke funktion eller fane uden aftale med ejeren.

## Tilbagerulning

Arbejdet foregår kun på den separate lokale gren codex/fadedai-codex-implementation fra den tilbageførte revision 74a2383. Main, den tilbageførte arbejdsgren, Windows-arbejdet og Landsbyen ændres ikke. De aftalte chatdele er bevaret. Windows-arbejdet er ikke taget med. Den allerede startede #144 bygger den tidligere revision, ikke denne tilbageførte gren. Ingen ny push eller app-build.

## Oprindelige mål

| Nr. | Projekt | Målet fra Codex | Status |
| --- | --- | --- | --- |
| 1 | AgentRunKit | Naturlig almindelig chat og overgang til opgaver. | Afgrænset eksisterende port bevaret. |
| 2 | PocketPal AI | Stabil udførelse og tydelige fejl for lokale modeller. | Afgrænset eksisterende port bevaret. |
| 3 | PhoneClaw | Opfølgninger og kontekst, uden at originalopgaven gentages. | Afgrænset eksisterende port bevaret. |
| 4 | Pi | Ret agenten, mens den arbejder, ved et sikkert trin. | Afgrænset eksisterende port bevaret. |
| 5 | mobileLLM | Lang samtale: prioritér aktive krav og kilder inden for budget. | Afgrænset eksisterende port bevaret. |
| 6 | OpenMinis | Agenternes computer: arbejdsrum, browser, filer, godkendte telefonværktøjer og synlig aktivitet. | Behold den oprindelige løsning uændret efter ejerens beslutning. Ingen OpenMinis-motor eller yderligere arbejde under punktet. |
| 7 | OpenIntelligence | Dokumentassistent på iPhone: PDF, billeder, Office, struktur, søgning på tværs, trykbare passagehenvisninger og genoptagelse af større importer. | Eksisterende lokale ekstraktorer bevares. Se delmilepæl nedenfor. Genoptagelig PDF-delingsimport er implementeret og kontrolleret lokalt. Andre importveje og komplette iPhone-forløb er endnu ikke leveret. |
| 8 | Neon Vision Editor | Code Bot-projekter med flere filer, faner og genoptagelse, HTML/Markdown/SVG-preview, filændringer og AI med valgt kontekst. | Projektværksted, faner, statiske previews, filsammenligning og markeret AI-kontekst er kodet; iPhone-prøve udestår. |
| 9 | RisuAI | Privat chat: personlighed, lang kontekst, brugerafgrænset viden, frivillige gruppesamtaler og medier. | Privat samtaletilstand, noter, afgrænset historik, separat Holdchat og foto-OCR kodet. iPhone-prøve udestår. |
| 10 | Provenance | Arkaden: identificér spil, vis omslag og oplysninger, gemte spiltilstande, controllere og organiseret konsolbibliotek. | Spilmetadata, konsolbibliotek, valgte omslag, save state-billede og eksternt A/B-layout kodet. iPhone-prøve udestår. |
| 11 | Cronica | Film: se-liste, episodehistorik, favoritter/samlinger, relevante udgivelsespåmindelser og film-/serieoplysninger. | Se-liste, set-historik, favoritter, samling, metadata og kalenderfast episodepåmindelse kodet. iPhone-prøve udestår. |

Landsbyen/Pixel Agents kommer kun tilbage i udviklingsopgaven, når ejeren selv siger til. Behold eksisterende telefonagent, data, rettigheder og standardopsætning.

## Første delmilepæl: dokumentpassager i den fælles opgave

OpenIntelligence SearchPassagesIntent, MIT, revision 0078645328416f6f60dcdfa67ea2d8bf2ac90b29: et begrænset, struktureret resultat med faktiske passager, ikke et modelskrevet søgesvar. I FadedAI søges kun i de filer, der er valgt til den konkrete opgave, med den eksisterende lokale rangering og filtilladelse. Resultatet åbnes på opgaven med navn, side eller Office-lokation, uddrag og præcist tegnindeks. Brug ikke et søgetræf som bevis for, at hele dokumentet er læst. Ingen ny model eller server.

En PDF delt til FadedAI gemmer nu hver færdiglæst side i den allerede valgte dels private område og genoptager fra sidste gemte side. Teknikken følger OpenIntelligences fingeraftryksbundne streaming-checkpoint. Status for Office står nedenfor. PDF viser nu præcise sidebegrænsninger. Fysisk iPhone-afprøvning udestår.

Lokalt: 149 Swift/GRDB/MCP-kontroller bestod, bl.a. to nye kontroller af PDF-/Office-lokationer, filer med samme tekst, genåbning og ejeradskillelse. App-filerne er syntaksparset; projektets statiske kontrol godkendte 1313 objekter. Ikke en iPhone-build.

På den adskilte gren bestod 151 lokale Swift/GRDB/MCP-kontroller. De to nye prøver kontrollerer genoptagelse fra sidste gemte side, dokumentidentitet, fastholdt OCR-budget og stop ved mislykket checkpoint-skrivning. Projektreferencer og Swift-syntaks bestod. Det er ikke en kørsel af appen på iPhone.

Den kombinerede Swift-regression med to valgte PDF-kilder og en ikke-valgt kilde bestod: Afbrudt laesning genoptages uden dubletter, og citaterne bevarer hver sin kilde og side efter genaabning. Alle 152 lokale kontroller bestod. Proeven bruger syntetiske sidetekster; PDFKit og fysisk iPhone er ikke testet.

## PDF-genoptagelse fra chatternes filvælgere

Både almindelig chat og agentchat genbruger nu mekanismen til at gemme sidefremskridt, når samme PDF vælges igen efter en afbrydelse. Genoptagelse kræver samme ejer og samme filindhold, ikke bare samme navn. Der gemmes ingen reference til den valgte original og ingen kopi af PDF'en. Beskyttet, midlertidig sidetekst fjernes efter vellykket læsning og indeksering. På en senere import opryddes cacheposter ældre end et døgn, og der beholdes højst 12 poster. Hvis cachen ikke er tilgængelig, prøves almindelig import uden genoptagelse. Bibliotekets og arbejdsrummets øvrige filvælgere er uændrede.

iPhone-prøve: Vælg en lokal, flersidet PDF i almindelig chat og igen i agentchat, afbryd, og vælg derefter samme fil hos samme ejer. Kontroller sidetal og kilder. Prøv en anden PDF med samme navn og samme PDF under en anden ejer. Ingen af dem må genbruge checkpointet. Afprøv også lokale filer og iCloud-filer separat. Ingen push eller ny iPhone-build.

Lokalt: 153 Swift-kontroller bestod. De aendrede app-filer bestod Swift-syntakskontrol, og 1313 projektreferencer blev godkendt. Selve iPhone-filvaelgeren og PDFKit afventer afproevning.

## Office-genoptagelse

Almindelig chat, agentchat og deling bruger samme lokale Office-læser. Excel genoptager ved næste ark og PowerPoint ved næste dias. Word genbruger dokumentteksten, hvis selve dokumentdelen allerede var læst før en afbrydelse; en afbrudt gennemgang midt i Word-teksten starter forfra. Excel og PowerPoint genlæser metadata og eventuelle fælles tabeller, ikke allerede behandlede ark eller dias. Ordren og de præcise kildehenvisninger bevares. Cache-genbrug kræver matchende filindhold og samme ejer i filvælgeren eller samme element i delingsindbakken. En færdig fil i chatten sletter filvælgerens midlertidige cache; delingsindbakkens cache følger det delte elements sletning. Dokumentet behandles uden pc, modelupload eller ny afhængighed.

iPhone-prøve: Afbryd import af flere Excel-ark og PowerPoint-dias, vælg samme fil igen, og kontrollér rækkefølge og kildehenvisninger. En ændret fil med samme navn må ikke genbruge det gamle indhold. Prøv begge chattyper og en delt fil.

11 lokale Office/CSV/JSON-kontroller bestod med den eksisterende ZIPFoundation. Det inkluderer tre nye afbrydelses-/genoptagelseskontroller med XLSX, PPTX og DOCX. Native indgange bestod Swift-syntakskontrol, ikke iPhone-test.

## PDF-læsedækning og samlet iPhone-prøve

Chat og delingsindbakke viser, hvilke PDF-sider der ikke gav tekst, og hvilke der kun blev læst delvist. Vedhæftningen giver agenten den samme besked, men kun rigtige tekstafsnit indekseres som kilder. I testen på iPhone vælges en PDF med en side uden tekst mellem to sider med tekst, samt en stor PDF via deling. Kontrollér sidetallene og at en ulæst side ikke vises som en verificeret kilde.

Telefonprøven samles i én AltStore-IPA med den eksisterende ekstra RAM-anmodning. Før der spørges om en build, skal alle aftalte krav på den separate gren være gennemgået, og den samlede testliste skal angive lokale resultater og iPhone-prøver for hvert punkt. Punkt 6 bruger fortsat den oprindelige løsning. Landsbyen er ikke en del af denne omgang. Ingen push eller workflow-kørsel uden særskilt godkendelse. Ved senere godkendelse verificeres både kildecommit og RAM-anmodning for det endelige artefakt, ikke blot filnavnet. Apppakken anmoder om ekstra RAM, men om den er tilladt efter AltStores signering, hører til iPhone-prøven.


### RAM-test i samme iPhone-runde

1. Kontrollér SHA-256 og den godkendte commit for den færdige `FadedAI-AltStore-memory-request.ipa`. Pipelinekontrollen bekræfter, at artefaktet anmoder om `com.apple.developer.kernel.increased-memory-limit`. Det er ikke kontrol af AltStores endelige signatur.
2. Installér via AltStore Classic, når den ene build er godkendt. Ved skift fra en anden installationsmetode: Kontrollér backup af vigtige appdata før installationen. Kontrollér, at den installerede app åbner. Hvis den endeligt signerede pakke er tilgængelig, kontrollér at signaturen stadig anmoder om ekstra RAM, og at klargøringsprofilen tillader det. Ellers markeres det trin som ikke verificeret.
3. Med pc'en slukket: Åbn FadedAI fra kold start, vælg den aftalte lokale model, og brug **Indstillinger → PC og ressourcer → Eksportér fejllog**. Notér model, pc-forbindelse, appens RAM-forbrug og ledig RAM til appen. Gennemfør én af de aftalte lokale dokumentopgaver uden pc, og notér resultatet. En enkelt måling viser pladsen i den aktuelle kørsel, ikke hvor meget RAM-grænsen er steget.

Kilder: [AltStore Classic](https://faq.altstore.io/release-notes/altstore) · [Apples RAM-anmodning](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit) · [Apples klargøringsprofiler](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles).

## Code Bot: lokale projekter, første del

Code Bot har en selvstændig indgang til projekter på iPhone. Der kan oprettes flere projekter, importeres kopier af UTF-8-filer, redigeres og gemmes tekst samt lukkes og genåbnes dokumentfaner. Åbne faner og aktiv fil gemmes på telefonen. Standardvejen kræver ikke PC, opretter ingen job og kører ingen kode. Importerede originaler ændres ikke. Den oprindelige Linux-terminal, PC-projekter og Byg en fane er ikke ændret.

Lokalt kontrolleret: Swift 6 prøve for genindlæsning af faner og redigerede bytes, bevarelse af original, afvisning af filer fra et andet projekt, navnevalidering og størrelsesgrænse. Swift-syntaks og projektreferencer kontrolleret. Ikke en Xcode-appbuild eller fysisk telefonprøve.

Denne ændring er strukturen til dokumentforløbet, ikke en fuld Neon-port. Ophavsbelagt Neon-kode er ikke importeret i denne del. Forhåndsvisning, visuel sammenligning og AI begrænset til valgt kontekst udestår. Test på iPhone med PC slukket: opret to projekter med hver deres index.html, redigér og gem den ene, luk/genåbn værkstedet, kontrollér at faner vender tilbage, og at den anden fil og originalen i Filer er uændrede.

### Code Bot: filsammenligning og statiske previews

Den åbne fils oprindelige kopi sammenlignes nu med editorens indhold, også inden det er gemt. Neon Vision Editors DocumentDiffBuilder er tilpasset fra f9300d112588091e455e5fa7c77f2cefd19e90ae (Apache-2.0; licensen følger i docs). Sammenligningen er bytepræcis, viser gamle/nye linjenumre og har grænser for hukommelse og linjeantal. Ingen fil skrives fra visningen.

HTML og SVG vises statisk i en separat WebKit-visning med JavaScript slået fra, net- og filindlæsning blokeret og navigation afvist. Markdown vises lokalt med grundlæggende inline-formatering og uden åbning af links. Det er ikke en ændring af den eksisterende interaktive webfane. Projektressourcer henvises ikke automatisk til. Lokal prøve dækker sammenligning og dokumentkonstruktion; WebKits faktiske rendering og blokering kræver iPhone-test.

### Code Bot: markeret AI-kontekst

Markér tekst i den åbne fil og vælg Ret markeret tekst med AI. Se uddraget før kørsel. Kun uddraget og din besked gives til den valgte, allerede klargjorte model på iPhone; ikke filnavn, andre faner, resten af filen eller tidligere samtaler. En manglende model stopper processen uden cloudskift. Forslaget er kun tekst. Et aktivt valg indsætter det i editoren, og Gem fil gemmer bagefter. En ændret filversion eller andet projekt afviser indsættelsen.

Lokal Swift-kontrol bruger syntetisk kode og et fiktivt modelsvar. Den bekræfter inputgrænsen og at kun det markerede udsnit skifter, inklusive emoji og formatering. Swift-syntaks og projektreferencer kontrolleret. Marker en linje i et projekt på iPhone med PC slukket, kontrollér at en lokal model kun får den linje, anvend forslaget, og bekræft at omkringliggende tekst, andre faner og originalen er uændrede. Prøv også en model, der ikke er klar. Verificér statiske previews for HTML/Markdown/SVG og at den eksisterende interaktive fane og Linux-terminal åbner som før.

Den eksisterende Fanebygger har nu et eksplicit valg Åbn projektkopi på iPhone for kladder og gemte faner. HTML kopieres til index.html første gang. Når samme fane åbnes igen, genåbnes den redigerede projektkopi uden at overskrive den. Projektet ændrer ikke den installerede webfane. Den eksisterende interaktive faneprøve er uændret; den nye projektvisning er statisk. Test: byg en fane med den eksisterende rute, prøv den, åbn projektkopien, og kontrollér efter en rettelse at genåbning kun viser projektændringen og ikke ændrer fanen i hjulet.

## Punkt 9: per-agent viden og privat samtaletilstand

RisuAIs karakterbog og lange samtaler er produktreference; ingen GPL-kilde er kopieret. Under Personlighed kan brugeren se, oprette, redigere, slå fra og slette noter per stabilt agent-ID. Privat samtale på iPhone bruger denne agents eksisterende persona og lokale model. Den tager kun relevante, udtrykkeligt oprettede noter med, afgrænser nyere/relevante ældre svar og kører ingen værktøjer. Sessionen gemmes ikke efter lukning. Almindelig chat, Holdchat, cloud, Lumi-stemmen og Landsbyen er uændrede. Samtaletilstanden kan også åbnes fra Lumi uden at ændre stemmen eller gemme hendes normale chat. En frivillig genvej åbner eksisterende Holdchat uden private noter eller beskeder og uden PC-valg fra denne indgang. Et foto kan vælges og dets læsbare tekst analyseres lokalt med eksisterende Vision-OCR. Der udføres ikke fuld billedforståelse i den private tilstand. Det native iPhone-forløb for alle tre indgange udestår. Lokal prøve: to agent-ID'er, søgeord, en deaktiveret note, ikke-lokal rute og et relevant samtaleemne 24 svar tilbage.

## Punkt 10: lokal spilidentifikation, første del

Arkaden viser nu titel og eventuel produktkode fra understøttede Game Boy-, Game Boy Advance- og DS-filhoveder ved ny import. Læser maksimalt 352 byte og tjekker formatets header-checksum. Et manglende eller ugyldigt headerresultat falder tilbage til det eksisterende filnavn, uden et gæt eller udgående opslag. Koden og den indbyggede titel kan søges i biblioteket. Eksisterende poster, filnavne, ROM-originaler, emulatorer og save states ændres ikke. Provenance er produktreference for biblioteket; ingen ny emulator eller Provenance-kode er importeret i denne del. Omslag, visuelle save states og controllerindstillinger udestår. Test på telefon samlet senere.

### Arkaden: omslag, gemte positioner og controller

Spiloplysninger er koblet på det eksisterende konsolbibliotek. Brugeren kan vælge et lokalt omslag fra Fotos. Det opbevares som en selvstændig kopi, og et mislykket skift bevarer det gamle. Uden omslag vises det eksisterende konsolikon. Nye save states og checkpoints prøver at gemme et lille billede fra det faktiske Delta-videoframe. Billedet vises kun, når det matcher save-filen; et manglende frame må ikke gøre en gyldig spilgemning ugyldig. Gammel gemning uden billede vises stadig med dato. Under Controller kan understøttede eksterne controllere bytte A/B for det konkrete spil eller beholde Standard. Skærmstyring og menu er uændret. Delta, arkiver, spillenes originale filer og gemmeformater er bevaret. Ingen nye kerner, licenser eller ROM-downloads er indført.

Lokalt: 110 Arkade-kontroller bestod for import, omslag, stabilt bibliotek, gammel/ny savedata, thumbnailkobling, A/B og sletning/rollback. Fejlen med mappekontrol før oprettelse blev rettet og genprøvet. Swift-syntaks og 1317 projektreferencer bestod. Fysisk iPhone: importér et godkendt testspil, vælg/fjern omslag, gem et checkpoint, kontrollér det viste frame og genoptagelse, tilslut controller og prøv Standard/Byt A og B med PC slukket.

## Punkt 11: Min se-liste i Film

Film har en direkte se-liste, som ikke erstatter bogmærker, afspiller eller Cast. Titler kan tilføjes manuelt eller med den aktuelle titel fra afspilleren. Film kan markeres som set. For serier vælger brugeren det nøjagtige TVmaze-match, hvorefter episoder kan markeres og filtreres per sæson. Favoritter og navngivne samlinger virker lokalt. Filmens spilletid bruger det eksisterende entydige Wikipedia-opslag. Cronicas EpisodeHelper (f1bc461547ba4b490a48431653a73143d25c0c11, MIT) er tilpasset uden at overtage Core Data eller dets tjenestekrav. Næste usete episode kommer fra det faktiske katalog, ikke fra et gæt på næste nummer. Der tilbydes én lokal notifikation pr. titel, kun efter et valg og med et verificeret udsendelsestidspunkt fra kataloget; uden præcist klokkeslæt tilbydes ingen notifikation. Den fjernes, hvis en genindlæsning ændrer tidspunktet. Datoer er ikke påstand om dansk streaming. Påmindelse om en premieres dato for spillefilm er ikke tilføjet, da denne rute kun dokumenterer spilletid.

Filmvennen kan efter valg bruge set-status for én entydig matchende titel som baggrund på iPhone, uden episodehandling eller senere scener. Det erstatter ikke faktisk afspilningsposition. Lokalt bestod tests for se-liste, dubletter, sæsonrækkefølge med huller, fremtidige/udaterede episoder, genåbning, titelmatch og spoilergrænse. Swift-syntaks kontrolleret. TVmaze-netopslag, visning, levering af lokal notifikation og Cast sideløbende afventer iPhone.
