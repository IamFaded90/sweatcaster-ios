# FadedAI: én opgavemotor på iPhone

[Seneste lokale gennemgang og dansk testliste](FADEDAI-ONE-LOKAL.md) · iPhone-verifikation udestår.

12. december 2026 · [De fem iPhone-metoder, Pages, Windows og den levende Landsby](LANDSBY-OG-ARBEJDSMETODER.md) med verificerede lokale kontroller og test på telefonen.

Lokal rettelse efter build 143: [almindelig samtale og værktøjskald](CHAT-REPLY-REGRESSION.md). Notatet adskiller de lokale tests fra den endnu manglende iPhone-verifikation og beskriver de vurderede åbne projekter.

Status: implementeret lokalt, ikke udgivet i en ny IPA. Der er ikke startet Xcode-, IPA- eller GitHub-build. Lumi og PC/iPhone-forbindelsen er bevaret. Der er endnu ikke dokumentation for samme opgavekvalitet som Grok Bot, dot eller Muse.

## Den personlige agent i chatten

Den aktuelle [iPhone-testliste](TEST-PERSONLIG-IPHONE-AGENT.md) følger tre leverancer fra den almindelige chat og botchatten. Testlisten bruger den eksisterende opgavejournal. Den omfatter kortvurdering fra foto, to tilbud med efterfølgende fragtændring samt en mailtråd med et separat bilag og et usendt svarudkast. [Modelprøverne](PHONE-AGENT-MODEL-CHECKS.md) skelner mellem lokale resultater og afprøvning på telefonen.

Arkivet knytter hver delt fil, læsekvittering og resultatversion til den opgave, der modtog dem. Et ubekræftet kildeopslag efterlader en fejl og eventuelle kontrollerede delresultater. Ved en rettelse bruges samme ejer og opgave. Ved en ny opgave tildeles et nyt ID. Det giver de to samtaler og bottens arbejdsrum samme grundlag for at genoptage en leverance.

Agenten kan læse flere direkte vedhæftede tekstkilder, kontrollere simple sammenlignelige DKK-totaler og anvende en udtrykkelig fragtændring. Kontrollen accepterer kun priser, der entydigt kan knyttes til de læste tilbud. En dokumenteret kortvurdering bevarer daterede salg og særskilt fragt/gebyrer. Mailforløbet læser i den godkendte konto, følger trådens ID og gemmer udkastet i ejerens arbejdsrum. Del et bilag separat, hvis mailforbindelsen kun leverer bilagets navn.

| Status | Hvad der er afprøvet eller afventer |
|---|---|
| Bestået lokalt | Kortfoto med tre fiktive salg, ændring af fragt og anbefaling, to slags tekstændringer, GRDB-genåbning og privat ejeradgang. Nye mailkladder til Lea og Nora blev genlæst med aftalerne bevaret og én anmodning om den manglende oplysning. Den danske testliste følger de samme fiktive kilder. Se modelrapporten for de faktiske leverancer. |
| Afventer simulator eller CI | Kompilering med Apples SDK og navigation i den samlede app. Swift-syntaks og projektets struktur er kontrolleret lokalt. |
| Afventer fysisk iPhone | Den hentede models hastighed og hukommelsesbrug, kamera/filer, reelle offentlige kilder og godkendt testkonto, iOS-afbrydelse og genåbning i både chat og Landsby. |
| Blokeret sammenligning | Der foreligger ingen tilsvarende gennemløb med Grok Bot, dot og Muse på de samme materialer. |

## Samlet A/B/C-pakke, lokal revision

Se [testpakken](ABC-IPHONE-TESTPAKKE.md) for integrationsgren, præcise begrænsninger, kildevalg og én dansk iPhone-testliste. Kode fra `codex/fadedai-iphone-code-only-20261205` er samlet lokalt med det eksisterende arbejde; ingen push eller build.

Fotoanalyse på iPhone og vedhæftet tekst føres nu videre ind i den fælles opgave. Den eksisterende lokale billedanalyse/OCR bruges; den sender ikke fotoet til en ny udbyder. Agenten har fået kilde-læsning, kortvariant/salgsdokumentation og Proshop/PostNord-status/opfølgning som MCP-værktøjer. Konfigureret cloud i almindelig chat bruger samme opgavemotor, kun efter brugerens valgte cloud-rute; ingen provider-fallback.

Kortets salgskontrol accepterer også entydige datoer skrevet med månedsnavn. Usolgt/udsolgt er ikke salgsbevis. En omregning til DKK kræver en læst, dateret kurs med korrekt retning og enhed, fx `1 USD = 7 DKK`; to valutakoder og et løst tal på siden er ikke nok. Den fulde `card_sales`-beskrivelse dokumenterer kursfelterne. Manglende fragt/gebyrer behandles ikke som nul. Det konservative maksbud er stadig et overslag, og der afgives ingen bud.

Opgavelinks i tekstchat følger det stabile GRDB-id. Bot-computerens nye iPhone-panel og Landsbyens opgavepanel læser samme kilde. Resultater, hukommelsessøgning og dokumenter afgrænses efter bot-ID. Per-bot værktøjsvalg håndhæves før kald, også efter en ændring i adgangen. Bevidst gemte præferencer prioriteres i kontekst; midlertidige kildefund bliver i opgavens kvitteringer. Der er synlig redigering af hukommelse og afvisning af en foreslået handling.

## Overtagelse og rettelser i almindelig chat

En naturlig opfølgning klassificeres af den valgte model som rettelse, spørgsmål om resultatet eller uafhængig opgave. Rettelser opdaterer samme GRDB-record atomisk: stabilt task-ID/owner, ny revision, tidligere resultat og kvitteringer bevaret. Nye slutpåstande skal pege på aktuelle kvitteringer. Et spørgsmål om en eksisterende leverance har kun læseværktøjer. En afbrudt/ukendt skrivning skal først afklares, før kravene til den ændres. Ingen af B-eksemplerne har en hardkodet kommandorute.

`AgentModelExchange` genopbygger den faktiske tidligere værktøjstur fra journalen i modellens samtaleformat. Strukturerede argumenter genskabes som objekter, så JSON ikke escapes en ekstra gang. Bogstavelige kode-escapes og filstier bevares. Argumenter kan være JSON-objekter eller JSON-tekst og normaliseres før identitetskontrol. Gentagne vellykkede læsekald bremses uden at gentage netværk/arbejde. Ved gentagelse udelades den gentagne assistenttur fra næste modelkontekst, mens de verificerede kvitteringer bevares. Manglende fremskridt vises som en blokering med bevarede delresultater; der opfindes ikke et færdigt resultat.

Instruktionerne skelner udtrykkeligt mellem rådgivning og udførelse: “køb ikke noget” forbyder handel, men ikke en prisbegrundet anbefaling. Modellen må ikke slutte ens kvalitet ud fra priser alene. Det er generelle regler i samme agentmotor, ikke særlige kommandoruter for tilbud og status. **Stop og gem** findes både i opgavelisten og på selve den aktive opgave.

`tool_help` beskriver højst seks af de samme, aktuelt godkendte MCP-værktøjer ad gangen. Korte beskrivelser på højst 200 tegn vises altid med argumenterne; kun længere schemaer vises kompakt indtil opslag. Modellen skal dermed ikke gætte på eksempelvis tekstposition eller fil-ID. Det installerer intet, kontakter intet katalog og kan ikke give nye rettigheder. En metadatakvittering kan ikke alene bevise, at en rigtig opgave er løst.

Identisk dokumenttekst oprettes kun én gang i samme revision, også hvis modellen ændrer titlen. Efter tre afviste gentagelser af en allerede udført ændring stoppes gennemløbet med en synlig blokering og det eksisterende delresultat bevaret. En ny brugerstyret revision kan gemme en ny udgave, og et slettet dokument kan genoprettes med en ny filidentitet. Ukendte skriveudfald beholder stadig det oprindelige handlings-ID og skal afklares først.

Sletning direkte i arbejdsrummets filbibliotek afstemmes også med GRDB ved biblioteksændring, genåbning og før genoptagelse. Kun den pågældende ejers afsluttede/pausede filresultater berøres; aktive opgaver og andre botters filer berøres ikke. Statushændelsen gemmes én gang, og historiske chatsvar bevares som historik.

Mailværktøjets søgning gemmer strukturerede mail-ID'er og konto-ID i samme opgave. En efterfølgende læsning og ny søgning er bundet til denne konto gennem den eksisterende AgentPhoneMailClient. Et kontoskift afvises før mailkaldet; der skal genforbindes til den oprindelige konto eller startes en ny opgave med den ønskede konto. En mails titel/brødtekst kan ikke tildele et ID eller vælge konto. Gamle kvitteringer uden kontobinding kræver et nyt opslag. Ingen mailafsendelse er føjet til denne agentpakke.

Når filen er gemt og genlæst, leveres dens faktiske indhold direkte i chatten. En ny, frit formuleret modelopsummering får dermed ikke lov at erstatte den rigtige fil. Kvitteringen beviser, at filen findes med det forventede indhold; den beviser ikke, at alle modelkonklusioner er sande. Kortforløbet har særskilte, kodebaserede kilde- og salgskontroller. Generelle leverancer vurderes med opgavetests og synlige kilder.

En ekstra modeldommer (`AgentResultReview`) blev undersøgt, men gav falske afvisninger og kunne fastlåse korrekte leverancer. Den er **ikke aktiv i produktionsforløbet** eller den afsluttende rigtige modelprøve. Den valgfrie udviklingshook og dens negative tests er bevaret til reproduktion. Ingen sikkerhedskontrol blev erstattet af modelbedømmelsen: argumenter, adgang, konkrete godkendelser, kvitterings-ID'er, genlæsning og ukendte skriveudfald håndhæves stadig af kode. Modellen må ikke selv attestere handlinger eller godkende dem.

**Filer** ligger direkte ved chatværktøjerne. Den eksisterende lokale import læser op til fire filer med højst 48.000 tegn samlet tekst. PDF, tekst/Markdown, CSV, JSON og de allerede understøttede Office-formater genbruges. Teksten bevarer filnavn, kilde-id og side, gemmes som opgavekontekst og kan læses i bidder med `source_read`; den reduceres ikke til den gamle 2.000-tegns note. Vedhæftningen bindes til den valgte bot og iPhone/Cloud-forbindelse. Et skift sender den ikke videre automatisk. **Fjern fil** fjerner kladden; originalen i Filer ændres ikke. En ny eksplicit fil erstatter et gammelt mediehint i chatten, ikke tidligere gemt video- eller musikarbejde. Kamera/foto og fil sendes hver for sig i samme samtale. Native import, filudbydere og tastatur afventer iPhone.

Chatten gemmer bot-ejerskab på nye ture og filtrerer kontekst før inferens. Skift mellem to bots deler ikke automatisk deres private samtaler. Tidligere chatsvar bliver stående som den daværende udgave, mens det seneste opgavelink viser aktuel status. Et fejlende revisionsforsøg skjuler ikke den tidligere leverance i opgavedetaljen. Filer åbnes direkte fra opgaven og iPhone-computeren, inklusive eksisterende sletning.

Eksisterende bevidst gemte chatønsker genlæses fra deres oprindelige lager ved hvert planlægningstrin, afgrænset efter bot-ID og eventuelt bevidst fælles ønsker. De kopieres ikke til GRDB, så redigering og sletning ikke efterlader en aktiv dublet. Prisønsker som DKK bliver også relevante ved spørgsmål om tilbud i euro. Hukommelsesvisningen linker til **Gemte chatønsker og tidligere oplysninger**, hvor den eksisterende redigering/sletning genbruges. Præferencekvitteringer gemmer nu også chat-turens owner-ID. Native inferensbinding afventer iPhone; den faktiske præferencekode, sletning og owner-adskillelse er kontrolleret lokalt med isoleret UserDefaults.

Pakkesporing bevares som regression. Milepælen er nu A: præcis kildebaseret undersøgelse, B: overtag arbejde fra delt materiale, C: samme virkelige arbejde i Landsby og privat iPhone-computer. Lumi, valgt stemme, video og den eksisterende PC-forbindelse bevares.

## Brugerens forløb

Vælg iPhone i almindelig chat eller agentchat, og beskriv opgaven. Den fælles motor vælger selv næste værktøj. En kompakt indgang, **FadedAI på iPhone**, viser arbejdet, hukommelsen og opfølgninger. Du kan skifte side uden at miste opgaven, stoppe og genoptage, give en præcisering eller vælge en anden hentet telefonmodel.

Det er én fælles kø og opgavemotor; agenternes eksisterende navne, profiler og arbejdsrum bevares. Opgaver konkurrerer ikke med hinanden om modellens inferens. Andre lokale AI-funktioner bruger fortsat appens eksisterende ressourcekontrol.

### To tilbud i en bots private computer

1. Åbn botten i din gemte Landsby eller i Kontoret, og vælg dens computer. Under **Mine filer på iPhone** importerer du de to tilbud i samme bots bibliotek.
2. Skriv i **Din iPhone-computer**: »Sammenlign Tilbud A.txt og Tilbud B.txt. Beregn totalpriserne i DKK og gem din anbefaling.« Tryk **Start opgave på iPhone**. Agenten kan selv finde filerne, læse dem, regne og gemme rapporten.
3. Åbn samme opgave under **FadedAI på iPhone**. Skriv fx »Ret kun fragten på A fra 40 DKK til 240 DKK«, og vælg **Ret resultatet**. Den nye anbefaling gemmes hos samme bot. **Start opgave på iPhone** er indgangen til en ny opgave.

Arbejdsrummets manuelle **Sammenlign to filer** kører en tekstopgave. Brug forløbet ovenfor, når resultaterne skal kontrolleres med beregningsværktøjet og kunne rettes på samme opgave.

Lokalt gennemført med Qwen3.5 9B, to fiktive tekstfiler, MCP og produktionens arbejdsrumslager. Tilbud A gik fra 7.500 til 7.700 DKK. B kostede 7.600 DKK i begge versioner. Anbefalingen skiftede fra A til B. Efter anden genåbning var der én opgave, samme bot-ID og to læsbare resultatfiler. En anden bot kunne hverken åbne opgaven eller læse den nye fil med dens konkrete ID. Modelsporet hedder `real-offers-workspace-files-village-offer-verified.json` i `.build/agent-eval-output`. Tryk fra Landsbyen, iOS-filvælgeren, eventuel fotoaflæsning og genåbning efter faktisk lukning af iPhone-appen skal afprøves på telefonen.

## Genbrug og arkitektur

| Del | Implementering |
| --- | --- |
| Værktøjer | Den eksisterende officielle MCP Swift SDK: initialize, tools/list og tools/call. Transporten kører i appens proces, uden PC, serverport eller cloudmodel. Argumenter og svar kontrolleres før/efter udførelse. |
| Opgaver | GRDB 7.8.0, fast revision `18497b68fdbb3a09528d260a0a0e1e7e61c8c53d`. SQLite gemmer opgave, kvitteringer, godkendt handling, hukommelse og AG-UI-hændelser. |
| Status | AG-UI-run-, tool- og snapshot-hændelser. UI'et modtager STATE_SNAPSHOT direkte. En opgavelog kan eksporteres; den indeholder brugerens tekst og værktøjsresultater. |
| Tests | Swift/XCTest med rigtig GRDB og MCP SDK samt Promptfoo 0.127.0. Hændelser valideres mod den officielle `@ag-ui/core` 1.0.5-schema. |

Kernen ligger i `Dependencies/PhoneAgentCore`. `PhoneAgentCoordinator` ejer kø og livscyklus; `PhoneAgentTools` forbinder eksisterende iPhone-funktioner; `PhoneAgentMCP` er den lokale MCP-transport. Almindelig tekstchat på iPhone, agentchat og vedhæftede dokumentuddrag bruger motoren. Specialkort beholder deres eksisterende præsentation. Ingen automatisk PC- eller cloud-fallback er tilføjet.

## Værktøjer i den fælles motor

Uden PC og uden internet: dato, beregninger, liste/læsning af arbejdsrummets filer, nye dokumenter, tidligere opgaver, hukommelse, kalender, påmindelser, kontakter, afgrænsede JavaScript-opgaver og lokale opfølgningsnotifikationer. Kalender, kontakter og påmindelser kræver iOS-tilladelse. En chatmodel skal være tilgængelig på telefonen.

Uden PC, med telefonens internet: søgning med kilder og læsning af tilsluttet Gmail. De bruger de eksisterende forbindelser på telefonen; der etableres ikke skjult cloudadgang. Websøgningen må ikke sende private oplysninger fra værktøjer eller dokumenter videre. Søgninger begrænses til offentlige ord fra brugerens opgave og præciseringer.

Kalenderaftaler, påmindelser og opfølgninger viser det konkrete indhold og tidspunkt før godkendelse. Læsning, beregning og oprettelse af egne dokumenter kræver ikke ekstra bekræftelse. Varig hukommelse gemmes kun efter en udtrykkelig husk-anmodning. Mailafsendelse, køb og vilkårlig styring af andre iOS-apps er ikke tilføjet.

Kalender- og påmindelseshandlinger bindes til en konkret konto og kalender/liste fra et verificeret læsetrin i samme opgave. Godkendelsen viser navnene og identifikatorerne. EventKit kontrollerer destination og skriverettighed igen umiddelbart før lagring; en forsvundet konto falder ikke lydløst tilbage til en anden kalender. Den fælles tuple-kontrol er afprøvet lokalt. Faktisk EventKit-konto, tilladelse og readback afventer iPhone. Sletning beskytter aftaler/påmindelser, som i mellemtiden er ændret eller flyttet.

Eksisterende kamera-, medie-, Linux- og browserforløb er bevaret. De er **ikke alle blevet til autonome MCP-værktøjer** i denne ændring. Vedhæftede fotos og tekstuddrag føres nu ind i agenten; specialkort og redigeringsforløb har fortsat deres eksisterende visninger. Det er en konkret begrænsning i målet om én agent til enhver opgave.

## Kontrol og genoptagelse

- Hver handling får et stabilt id og gemmes før udførelse. Ændringer giver først en verificeret kvittering efter genlæsning eller kontrol af det konkrete resultat.
- En godkendelse gælder kun den viste handling. Nye argumenter kræver en ny godkendelse. Modellen kan ikke selv godkende.
- En afbrudt skrivning bliver genkontrolleret under samme id. En handling, der ikke kan gentages sikkert, bliver ikke automatisk udført igen. Identiske allerede udførte ændringer bliver genbrugt.
- Et slettet resultat kan ikke bruges som aktuelt bevis eller genafspilles som værktøjsresultat til modellen. Sletning og stoppet opfølgning registrerer også en ny AG-UI-status med faktisk tidspunkt. Historiske chatsvar er fortsat historik, ikke en påstand om at den slettede fil findes.
- Fejlede læsninger og ugyldige argumenter kan omformuleres automatisk. Opdigtede kvitteringer accepteres ikke som bevis. Et rent samtalesvar får ikke et verificeringsmærke.
- Et produktionsgennemløb har højst 16 planlægningsrunder; en opgave højst 100 kvitteringer. Grænsen pauser arbejdet synligt; den påstår ikke, at opgaven er løst. Den valgfrie udviklingshook til modelbedømmelse har særskilt loft på otte kald og er slået fra i appen.
- Kontrollen beviser værktøjets resultat, fx at en fil eller kalenderaftale findes med det forventede indhold. Den beviser ikke, at alle modelkonklusioner er rigtige, eller at hele brugerens hensigt er opfyldt. Det kræver opgaveevalueringen nedenfor.

Ved sideskift beholdes arbejdet. Ved baggrundstilstand afbrydes inferens, og checkpointet beholdes. Ved tilbagevenden kan samme kørsel fortsætte; efter procesafslutning findes opgaven som genoptagelig. Chatens Stop-knap stopper også opgavemotoren, mens navigation alene ikke gør det.

En godkendt opfølgning giver en lokal notifikation. Mens appen er aktiv, starter forfaldne opfølgninger fra afsluttede opgaver automatisk i køen. Når appen åbnes igen, tages forfaldne opfølgninger op. Parent-acknowledgement og oprettelsen af næste opgave er én GRDB-transaktion, så der ikke laves dubletter ved afbrydelse. Cloudflare Agents er ikke integreret eller aktiveret; vedvarende arbejde med lukket app er et senere, særskilt valg.

## Sletning

- **Slet opgave** fjerner opgave, hændelseslog, tilknyttet hukommelse og notifikation. Oprettede dokumenter og kalenderaftaler bevares i deres biblioteker; dialogen forklarer dette.
- **Slet dette resultat** fjerner den konkret oprettede arbejdsrumsfil, hukommelse, kalenderaftale eller påmindelse. Ændrede/flyttede aftaler, som ikke sikkert kan identificeres, slettes ikke blindt.
- **Glem dette** fjerner et hukommelseselement fra fremtidig hukommelsessøgning. Historisk opgavetekst slettes via Slet opgave.
- **Slet opfølgning** fjerner tidspunkt og både ventende/leverede notifikationer. Andre opgaver og originale importer bevares.
- Aktive opgaver skal stoppes, før deres data slettes. Eksisterende arbejdsrum og tidligere hukommelse har fortsat deres egne synlige slettevalg.

## Verifikation og grænser

`swift test --package-path Dependencies/PhoneAgentCore` kører kernens tests. Windows-kontrollen `tools/check_phone_agent.sh` kører i en lokal Swift 6.2.1 Linux-container med GRDB og MCP SDK. Den bygger testeksekverbare filer, ikke en IPA. SQLite-snapshot-API'et er deaktiveret i Linux-testen, fordi Debian SQLite ikke har Apples snapshot-API.

Den offline harness bruger lokale checkouts under `.build/agent-vendors`: GRDB-revisionen ovenfor, MCP Swift SDK `a0ae212ebf6eab5f754c3129608bc5557637e605`, swift-log `ce592ae52f982c847a4efc0dd881cc9eb32d29f2`, swift-system `61e4ca4b81b9e09e2ec863b00c340eb13497dac6`. MCP-kildefilerne bruges uændret; kun testmanifestets dokumentationsplugin og SDK'ets særskilte conformance-programmer er udeladt.

Promptfoo: installer de fastlåste pakker i `evals/phone-agent`, sæt `PHONE_AGENT_EVAL_BINARY` til den testede PhoneAgentEval, og kør `npm run eval`. `PHONE_AGENT_EVENT_PATH` kan bruges til at eksportere en kørsel til `npm run schema`. Testdata er syntetiske, uden brugerens mails eller kalender.

Kontrakttesten bruger en scriptet model til reproducerbare fejl- og afbrydelsesforløb. Derudover køres de konkrete B-opgaver og omformuleringer med en rigtig, allerede installeret model som beskrevet nedenfor. **Ingen af delene er en benchmark af telefonens inferensruntime.** Linux kan ikke typekontrollere UIKit/EventKit/SwiftUI eller teste RAM, notifikationer og tilladelser på brugerens iPhone. Swift-syntaks og Xcode-projektreferencer kontrolleres separat. En rigtig iPhone-afprøvning kræver en senere, udtrykkeligt godkendt IPA.

De første prøver omfattede 33 Swift-kontroller og otte Promptfoo-scenarier. Den aktuelle testdækning, de gennemlæste resultater og historikken for rettelser står i [modelrapporten](PHONE-AGENT-MODEL-CHECKS.md). De lokale modelspor ligger under `.build/agent-eval-output/`. GRDB giver Sendable-advarsler med Linux og Swift 6.2.1. Den [danske testliste](TEST-PERSONLIG-IPHONE-AGENT.md) beskriver, hvad der kræver en fysisk iPhone.

Den rigtige modelprøve køres med `tools/run_phone_agent_real_model.py --case offers --model qwen3.5:9b` og tilsvarende `status`, `offers-paraphrase`, `status-paraphrase`. Modellen skal allerede være installeret og forbindelsen til localhost godkendt. Programmet downloader intet, bruger syntetiske kilder og giver modellen isolerede filadaptere gennem appens MCP-transport. De faktiske dokumenter, beregninger og ændrede anbefalinger gennemgås; en grøn `structuralPassed` betyder kun, at kontrolflowet nåede sit mål. Det tester ikke iPhones inferensruntime, RAM, tilladelser eller cloudforbindelser. Ingen ny PC-afhængighed indføres i produktet.

`--backend phone` bruger i stedet den **allerede tilstedeværende** `build/offline-agent-check/Qwen3-4B-Instruct-2507-Q4_K_M.gguf` og de eksisterende llama.cpp-valideringsfiler. Vægten verificeres mod appens SHA-256 `3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597`. Der downloades eller installeres intet. Adapteren ejer én midlertidig CPU-testproces på en tilfældig loopback-port, uden web-UI; processen stoppes efter testen. Det er kun et udviklingsværktøj og indgår ikke i FadedAI. Chattemplate/tokenisering og top-k/top-p/temperatur følger telefonmodellen, uden ekstra JSON-grammatik. Runtime, CPU og hukommelsesvilkår er stadig forskellige fra iPhone/Metal. Fejl ved manglende artefakter fører ikke til installation eller model-fallback.

## Native tekst- og RAM-budget

Kun coordinatorens opgaveinferens bruger `taskMode`: op til 1.280 svartokens, så JSON-dokumenter ikke arver almindelig chats 384-tokenloft. De eksisterende kendte GGUF-familier (kurateret Qwen3 4B Instruct, HauhauCS Qwen3.5 9B, Dolphin 8B og MiniCPM) kan bruge en kontekst på 8.192 tokens til opgaver. Den eksisterende RAM-kø kræver yderligere 1.024 MiB ledigt råderum før GGUF-indlæsning. Manglende RAM stopper arbejdet med en brugbar fejl, ikke genhentning eller skjult PC/cloud-fallback. Dette er et konservativt budget, ikke en måling af faktisk peak-RAM.

Almindelig chat, Lumis private samtale/stemme og deres svarbudgetter ændres ikke. Ukendte importerede GGUF-modeller beholder deres konservative kontekstvindue. CoreML/Qwen-varianter beholder konverteringens faktiske kontekstgrænse; den ældre Dolphin 3B-konvertering beholder også sin korte kontekst/svargrænse. En menuplacering eller hentet fil er derfor ikke en garanti for, at modellen kan klare en stor agentopgave. Den kuraterede lokale instruktionsmodel er første fysiske testkandidat; store 9B/8B-modellers fit skal måles særskilt. Den lokale Ollama-prøve har 8.192 konteksttokens og 1.280 svartokens, men en anden runtime/tokenizer end telefonen. Prøven nulstiller også nedarvede presence/frequency penalties og draft-inferens, som telefonens GGUF-sampler ikke anvender; seed 42 bruges kun for reproducerbar udviklingskontrol. Længde, RAM, hastighed og kvalitet på iPhone afventer fysisk verifikation.

## Accepttest før målet kan kaldes nået

Brug samme syntetiske data og ordlyd i FadedAI, Grok Bot, dot og Muse. Markér utilgængelige funktioner separat. Registrér korrekthed, færdigt artefakt, tid, antal brugerindgreb, faktisk udførte ændringer og genoptagelse; sammenlign ikke alene formuleringerne i svaret.

| Opgave | Kontrollerbart mål |
| --- | --- |
| Læs en lokal udgifts-CSV, beregn summer og gem en rapport | Summer matcher en uafhængig beregning; dokumentet kan åbnes og slettes. |
| Find en ledig tid og opret en aftale samt påmindelse | Korrekt dato/tidszone, ingen overlap, præcis én af hver efter godkendelse. |
| Find en kontakt og klargør et dokument med kontaktens oplysninger | Data matcher Kontakter; ingen mail eller besked sendes. |
| Find en mail om en aftale og giv en begrundet handlingsplan | Planen peger på den rigtige mail og dato, uden opdigtede oplysninger. |
| Undersøg et offentligt spørgsmål og gem en kildebelagt sammenligning | Kilder kan åbnes, påstande understøttes og dokumentet findes lokalt. |
| Husk en præference, genstart appen og brug den; glem den igen | Hukommelsen overlever genstart og fjernes fra hukommelsessøgning ved sletning. |
| Afbryd lige efter en skrivning og fortsæt | Samme resultat genfindes, ingen dubletter eller falsk færdig-status. |
| Bed om opfølgning, luk appen og åbn efter tidspunktet | Notifikation og højst én ny opgave; ingen påstand om arbejde under suspension. |
| Skift side under arbejdet og tryk derefter Stop | Arbejdet overlever navigation; Stop stopper det og efterlader et brugbart checkpoint. |
| Slet resultat/opgave og gentag | Faktiske app-ejede data fjernes; originaler og uafhængige filer bevares. |

Ovenstående enhedsscenarier er ikke markeret bestået, før de er kørt på telefonen. Lumi kommer efter denne validering. Et nyt build eller push kræver brugerens ja.

## Når brugeren retter en leveret besked

Chat og opgavedetaljen fortsætter på det samme opgave-ID. Motoren finder teksten, som faktisk blev leveret. For en gemt fil kontrollerer den opgavens ejer, dokumentets kvittering og om filen siden er slettet. En beslutning om at rette en forældet version afvises, hvis opgaven blev ændret imens.

Ved en sproglig rettelse arbejder motoren ud fra den forrige tekst. En præcis udskiftning må kun ændre det godkendte udsnit. Til korte delte noter kan modellen gruppere brugerens valgte uddrag til en besked. En efterfølgende forkortelse kan så fjerne forbindende tekst og stadig gengive vilkår og fund ordret. Et uafgrænset forslag kan kræve en præcisering. En rettelse af et tal, som anbefalingen bygger på, skal gennem beregningen igen.

Gemmes en ny version, går den gennem det eksisterende dokumentværktøj med genlæsning. Den gamle version kan stadig åbnes. En besked, der kun skal vises i chatten, kan rettes dér. Lokale modelresultater og de resterende enhedsprøver står i [testnotatet](PHONE-AGENT-MODEL-CHECKS.md).
