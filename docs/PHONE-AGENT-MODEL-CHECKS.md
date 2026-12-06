# Rigtige lokale modelprøver · 6. december 2026

## Personlig iPhone-agent i almindelig chat og botchat

Lokal gren `codex/fadedai-abc-local-20261205`. [Fysisk testliste med PC’en slukket](TEST-PERSONLIG-IPHONE-AGENT.md). Den lokale prøve bruger den rigtige Swift-opgavemotor, MCP-kald og GRDB på en udviklingsmaskine. Salgssider, mailkonto og leverandører er fiktive. En model og dens svar er virkelige i disse prøver. Telefonens runtime, billedvælger og en rigtig udbyder er selvstændige verifikationer.

### Afsluttende kontrol af kladder og testpakke

Swift-testprogrammet til disse prøver har SHA-256 `887a197f15b6337276451032c64b15720989fd0b61dd1bce701b150b24e08fa7`. Alle 137 Swift-tests og ti Promptfoo-scenarier bestod. 39 gemte opgavehændelser bestod kontrollen mod AG-UI 1.0.5. Appens og Xcode-testenes Swift-filer blev syntakskontrolleret, og projektkontrollen gennemgik 1.309 objekter.

Telefonens eksisterende Qwen3-4B-Instruct-2507 Q4 blev kørt lokalt på Windows-CPU med den nye besked fra [testlisten](TEST-PERSONLIG-IPHONE-AGENT.md). Den delte Swift-motor fandt og læste den rigtige fiktive mailtråd, genoptog opgaven efter afbrydelsen, læste følgesedlen og gemte én fil. Ved genåbning indeholdt samme bots fil ordre TK-48, onsdag kl. 14.30, port J2 og tre kasser samt præcis ét spørgsmål: »Kan du oplyse mobilnummeret på modtageren fra værkstedet?«. Nul afklaringer, nul afsendelser. Den endelige prøve tog 441,7 sekunder over seks modelkald. Råsporet hedder `real-mail-thread-draft-single-request-phone-qwen3-4b-instruct2507-q4-lea-4b-v31.json`. Modelfilens SHA-256 er `3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597`.

Den gamle Nora-kladde indeholdt to opfordringer om samme serienummer. Kontrollen tæller også en opfordring som »send dette« efter en sætning om det manglende nummer. Den fælles skrivevej tjekker teksten før lagring. Den bevarer spørgsmål om forskellige modtagere eller oplysninger. Der er også en Swift-prøve med en bevidst delt mailtråd som fil og uden kontoadgang.

På den rettede kerne læste Qwen3.5:9B Noras fiktive tråd og pakkeliste, genoptog opgaven og gemte én usendt fil. Kladden fastholdt fredag kl. 09.15, hal F3 og fire paller og bad én gang om måleudstyrets serienummer. Prøven tog 13,2 sekunder. Den frie formulering var lidt stiv og sluttede med signaturpladsen »[Din Navn]«. Kortprøven bestod på 33,0 sekunder med tre fiktive salg og et overslag på 126 DKK for kortet. Tilbudsprøven bestod på 54,6 sekunder, inklusive genåbning og skiftet i anbefaling fra Birk til Aster ved ændringen i fragt. Modelsporene ligger under `.build/agent-eval-output/` med mærkerne `nora-9b-v31`, `kort-9b-v31` og `tilbud-9b-v31`.

Den lokale fil `.build/personal-agent-acceptance/FadedAI-iPhone-testpakke.zip` indeholder otte filer. `Start her.md` er identisk med [den danske testliste](TEST-PERSONLIG-IPHONE-AGENT.md) og omfatter også Film, Arkade og Klip. ZIP’en kan gendannes fra de samme fiktive materialer med `tools/phone_agent_checks/personal_tasks.py --iphone-kit <ny zipsti>`. Dens SHA-256 er `1aa1fc1fabae1e90f1ae3a2f4d8f1b635dd5717259e7c33880af29c677502db9`.

### Tidligere CI-fejl gennemgået på den lokale gren

GitHubs annotationer for kørslerne 136 og 137 pegede på den samme XCTest. Den forventede forkert, at en note på 750 ASCII-byte skulle afvises. Den arkiverede test fejlede på samme assertion med grenens Swift-parser under Linux. Grenens aktuelle test bestod med begge grænser, 600/601 byte for sangforespørgslen og 2.400/2.401 UTF-8-byte for noten, inklusive et dansk tegn. Den målte enhed er byte.

Ti lokale tests af FastWan-opstart og installation med fiktive svar samt tre kontroller af tidsbudgetter og billedressourcer bestod. Simulatorens tidsgrænse fra de grønne kørsler efter 132 og 133 er bevaret. Kørsel 138 bestod på en tidligere revision. Kørsel 139 blev annulleret under forberedelsen, før appen blev kompileret. Den nuværende grens kompilering med Apples SDK og simulatorens faktiske køretid afventer en godkendt kørsel.

### Tidligere samlet prøve på v27

Foundation-testprogrammet til v27 har SHA-256 `19e6cc497ba9934e58233ab626418f97c21d8a720d5218082c3e1d777dbc23b1`. Nedenfor står de genlæste leverancer fra Qwen3.5:9B. Offentlige sider og mailkonti er erstattet af fiktive kilder. Brugeren har ingen konto- eller betalingsaktivitet i disse prøver. Flere af prøverne kørte samtidigt.

| Opgave | Kontrolleret leverance | Nødvendige afklaringer | Tid |
|---|---|---:|---:|
| Foto af kortetiket | Pikachu, English, Jungle, 60/64, Unlimited, PSA 9. Tre daterede salgspriser med kilder og omkostninger. Prisgrænse 126 DKK for kortet. En PSA 10-handel blev frasorteret. | 0 | 76,1 s inklusive billedlæsning |
| To tilbud og en ændring | Med fragt på 125 DKK vandt Birk til 900 DKK. Efter rettelse til 25 DKK vandt Aster til 855 DKK. Samme opgave, separate filversioner, originale bilag intakte, anden bot afvist. | 1 om den oprindeligt ukendte fragt | 96,7 s samlet |
| To formuleringer om levering | Begge Lea-kladder angav onsdag kl. 14.30, port J2 og tre kasser og bad om modtagerens mobilnummer. Tråd og særskilt bilag blev faktisk læst. Begge kladder blev genlæst fra ejerens fil efter afbrydelse og genoptagelse. Ingen afsendelse. | 0 | 43,7 og 43,3 s |
| Anden konto, modtager og pakkeliste | Noras kladde bevarede fredag kl. 09.15, hal F3, fire paller og bad om måleudstyrets serienummer. Samme forløb efter afbrydelse. Den almindelige skribent gentog spørgsmålet og valgte signaturen »Din assistent«. | 0 | 16,7 s |
| Forkort en status eller ret ét krav | Den forkortede besked fastholdt alle tre krav, otte mocktests og de åbne punkter. I den separate værkstedskladde blev alene kl. 16.30 til 14.15. Den tidligere filversion kunne stadig læses. | 0 ud over de ønskede ændringer | 57,4 og 54,8 s |

På samme testprogram bestod 134 lokale Swift-kontroller med de låste MCP- og GRDB-kilder, ti Promptfoo-scenarier og kontrollen af 39 opgavehændelser mod AG-UI 1.0.5. Projektkontrollen fandt 1.309 Xcode-objekter, og Swift-filerne i appen bestod syntakskontrol. Kompilering med Apples SDK og afprøvning på en rigtig telefon afventer. Rå modelspor ligger i `.build/agent-eval-output/` under `samlet-accept` og `personal-v27`. Sammenligning med andre assistenter kræver gennemløb med de samme materialer og adgangsvilkår.

På den samme v27-kerne læste telefonens eksisterende Qwen3-4B-Instruct-2507 Q4-modelfil tråd og bilag i det omformulerede Lea-forløb. Efter afbrydelsen blev kladden gemt i samme arbejdsrum. Onsdag kl. 14.30, port J2, tre kasser og det ene spørgsmål om modtagerens mobilnummer stod korrekt i filen ved genlæsning. Der var nul nødvendige afklaringer. Hele prøven tog 425,5 sekunder på Windows-CPU. Se `real-mail-thread-draft-reworded-phone-qwen3-4b-instruct2507-q4-samlet-accept.json`. Hastighed og hukommelsesforbrug på selve iPhonen skal måles dér.

### Tidligere prøver og rettelser

| Arbejdsforløb | Faktisk resultat med lokal Qwen3.5:9B | Indgreb og tid |
|---|---|---|
| Foto af kort, `real-card-photo-sales-v17-pixels.json` | Modellen læste et genereret foto som Pikachu, English, Jungle, 60/64, Unlimited, PSA 9. Tre dokumenterede prøvesalg på 120, 140 og 160 DKK gav median 140 og et forsigtigt maksimum på 126 DKK for kortet. Alle tre links, datoer, kildeuddrag og kendte eller ukendte ekstraomkostninger fulgte med. | 0 indgreb. 10,3 s billedlæsning og 45,2 s agentarbejde. |
| Tilbud, tre formuleringer og indgange, `personal-v17` | To direkte chatbilag eller to arbejdsrumsfiler. Birk vandt ved 955 mod 900 DKK. Rettet fragt vendte resultatet til Aster ved 855 mod 900 DKK. Begge resultatversioner var gemt og genlæst på samme opgave hos samme ejer. Anden bot kunne hverken læse resultatet eller slå opgaven op via ID. | Ét nødvendigt spørgsmål om fragt i alle tre gennemløb. Brugeren gav derefter den aftalte ændring. 25,3–53,8 s pr. gennemløb. |
| Forkort beskeden, `real-status-shorten-personal-v17.json` | Den korte version bevarede de tre brugervilkår, de otte beståede mocktests og de åbne punkter, herunder den manglende fysiske iPhone-test. Den forrige leverance kunne stadig læses. | Én ønsket rettelse. 25,1 s. |
| Ret ét krav, `real-handoff-change-endelig-en-rettelse.json` | Torsdag kl. 16.30 blev til 14.15. Port C, værkstedets opringning og brugerens krav om godkendelse af udskiftede dele stod fortsat i filen. | Én ønsket rettelse. 13,5 s. |
| Mail og følgeseddel, to formuleringer, `personal-v19` | Begge udkast til Lea fastholdt TK-48, onsdag kl. 14.30, port J2 og tre kasser og bad om modtagerens mobilnummer. Det tidligere forsøg på at påstå, at en fil var vedlagt, blev afvist. Testen afbrød arbejdet efter trådlæsningen og genåbnede det fra den samme gemte kvittering. Den anden bots læseforsøg blev afvist. Ingen afsendelse blev forsøgt. Ét udkast havde signaturpladsen »[Din Navn]«. | 0 afklaringer. Én tilsigtet afbrydelse og genoptagelse i hver prøve. 41,7 og 37,7 s. |

På samme revision som mailprøven mærket `personal-v19` bestod fotoet igen på 53,0 s inklusive billedlæsning (`real-card-photo-sales-endelig-med-foto.json`), og de to direkte chatfiler bestod igen på 74,0 s (`real-offers-incomplete-attached-endelig-med-filer.json`). Kontrollen af denne revision omfattede 109 Swift/MCP-kontroller, ti Promptfoo-scenarier og kontrol af 39 opgavehændelser mod AG-UI 1.0.5. Den lokale arkivtest dækkede også ejeridentitet ved genåbning og valg mellem flere ejere i ældre samtaler.

Den mindre lokale 4B-model mistede i `personal-phone-v19` antallet af kasser, da den omskrev en ellers korrekt kladde for at få et direkte spørgsmål med. Lagring, ejer og genoptagelse bestod. Indholdet fejlede. Den efterfølgende rettelse kan indsætte et enkelt spørgsmål om en entydigt kildebelagt oplysning, som kladden allerede omtaler. Den eksisterende tekst bevares. Uafklaret kildegrundlag stopper automatisk indsættelse. Den spørger heller ikke om andre oplysninger, når brugeren alene har bedt om tidspunktet.

I `personal-v20` bestod 112 Swift/MCP-kontroller og begge 9B-mailprøver (35,9 og 9,8 s). Begge gemte filer bevarede tidspunkt, port og tre kasser samt anmodningen om mobilnummeret. Manuel læsning fandt fortsat fejl i prosakvaliteten. I ét udkast skriver modellen, at Lea har omtalt *hvornår* hun kan finde nummeret. Kilden siger blot, at hun vil finde det. Begge udkast indeholder en klodset signaturplads. De automatiske kontroller attesterer ikke hver fri formulering.

Kortfoto og de direkte vedhæftede tilbud blev kørt igen på nøjagtig samme v20-binær. Kortet gav 126 DKK uden afklaring på 49,5 s inkl. billedlæsning. Vedhæftningerne gav Birk og derefter Aster på 55,4 s med én nødvendig fragtoplysning. Se `real-card-photo-sales-slutpakke.json` og `real-offers-incomplete-attached-slutpakke.json`. Alle ti Promptfoo-scenarier og alle 39 registrerede AG-UI-hændelser blev valideret med v20.

I den efterfølgende 4B-prøve, `real-mail-thread-draft-reworded-slut-telefonmodel.json`, valgte modellen søgeordene »tråden« og »følgeseddel«, selv om brugeren havde sagt »med Lea«. Efter tomme opslag bad den om afsenderen. Den udleverede ingen kladde. v21 bruger en entydigt angivet korrespondent fra brugerens egen besked ved søgning efter én tråd. Navne i et vedhæftet bilag giver ikke adgang til at søge en konto. De 114 kernetests omfatter en flertydig korrespondent, flere særskilt ønskede mails, et tomt opslag samt den oprindelige 4B-kladde fra v19 med ét tilføjet, kildeunderbygget spørgsmål.

De to 9B-mailprøver på v21 gennemførte med nul afklaringer på henholdsvis 20,6 og 9,3 s. Begge kladder fastholdt onsdag kl. 14.30, port J2 og tre kasser samt anmodningen til Lea om modtagerens mobilnummer. Det valgfrie ordrenummer var kun med i den anden. Den anden kladde gentog også anmodningen og havde signaturpladsen »[Din Navn]«. De ti Promptfoo-scenarier og de 39 AG-UI-hændelser blev valideret på samme version.

I den selvstændige prøve `real-mail-thread-draft-reworded-verificeret-telefon.json` brugte telefonmodellens GGUF-fil nu »Lea« på første mailopslag. Alle de krævede fakta var til stede i filen efter genåbning (5 modelkald, 0 afklaringer, 336,5 s på Windows-CPU). Manuel læsning fandt en udokumenteret frist, »inden leveringen«, i anmodningen om mobilnummeret. Den automatiske v21-kontrol fandt ikke den fejl.

I v22 mistede en 9B-kladde klokkeslættet. En anden standsede ved en tvetydig formulering om modtagelse af en besked. Telefonmodellens 4B-prøve gjorde mailens afsendelsesdato til en leveringsdato. v23 kontrollerer datoernes kilde, skelner mellem at have modtaget en besked og en efterspurgt oplysning og kan bevare utvetydige aftaleoplysninger fra en fuldt læst tråd og et separat læst bilag.

I `personal-v23` gav begge 9B-formuleringer de rigtige tidspunkter, leveringsdetaljer og spørgsmål efter genåbning. De tog 18,7 og 10,5 sekunder uden afklaring. Det ene udkast gentog et spørgsmål, og det andet lovede på brugerens vegne at vende tilbage. Den særskilte kontrol af ekstra løfter fanger den gemte fejl. De daværende 120 Swift-tests og ti Promptfoo-scenarier var grønne, selv om det ekstra løfte var en reel indholdsfejl. Den selvstændige 4B-prøve `endelig-med-kildekontrol` fandt alle de krævede fakta og spurgte efter det rigtige nummer på 393,5 sekunder, men gjorde Leas »vores værksted« til brugerens.

På v24 bestod kortfotoet igen på 47,3 sekunder inklusive billedlæsning. De to direkte vedhæftede tilbud bestod på 53,0 sekunder med samme opgave efter genåbning, ét nødvendigt spørgsmål og en besparelse på 45 DKK hos Aster efter rettelsen (`samlet-arbejdsgang`). Den første 9B-mailprøve leverede kladden. Den anden tilføjede »før leveringsdagen«. Agenten tilbageholdt filen, viste hvorfor og viste sit foreløbige udkast. Den prøve tæller som en delvis leverance.

På v25 bestod kortfotoet på 56,5 sekunder inklusive billedlæsning. Vedhæftede tilbud bestod på 63,2 sekunder med én afklaring. Første 9B-mailprøve brugte søgeord fra følgesedlen og standsede uden at læse tråden, selv om brugeren også havde angivet emnet. Den anden genoptog opgaven og gemte en faktuelt korrekt liste over leveringsdetaljerne, men tilføjede, at aftalen afventede nummeret. Kilden beskrev allerede en booket levering. Begge mailforsøg fejlede derfor den samlede kvalitetsprøve. Sporene hedder `personal-v25` for mail og `endelig-tvaers-af-chat` for kort og tilbud.

Telefonmodellens egen 4B-fil leverede på v25 et brugbart udkast efter afbrydelsen. Den bevarede tidspunkt, port og antal, brugte det neutrale »fra værkstedet« og spurgte efter modtagerens mobilnummer. Det tog 363,7 sekunder på udviklingsmaskinens CPU (`fysisk-model-lokal-kontrol`).

På v26 fandt begge 9B-mailforsøg den rigtige tråd og læste også det delte bilag. Den ene kladde hævdede, at der ville være et bilag i svaret. Den anden blev tilbageholdt, da der manglede et brugbart spørgsmål til modtageren. De tæller som to mislykkede slutleverancer (`personal-v26`). På samme testprogram bestod kortfotoet på 41,1 sekunder og tilbudsrettelsen på 42,5 sekunder (`samlet-iphone-pakke`).

De lokale køretider er observationer fra Windows-værten. De forudsiger ikke telefonens hastighed. Dokumentation af salgene viser, hvad motoren afviser og medregner på kontrollerede sider. En reel kilde kan være utilgængelig eller mangle en salgspris. Prisreglen for tilbud er kontrolleret for entydige DKK-priser og levering. Sammensatte rabatter og uoplyste tillæg kræver selvstændigt belæg.

Log og modelspor ligger i `.build/agent-eval-output/`. Testfilernes ZIP kan genskabes fra de samme fiktive datakilder med `python tools/phone_agent_checks/personal_tasks.py --iphone-kit FadedAI-testfiler.zip`. Brug et ledigt filnavn. Tidligere kørsler nedenfor er historiske observationer af de angivne versioner.

## Acceptkriterium

En gemt fil og en afsluttet opgave er ikke i sig selv et korrekt svar. For B skal både første leverance og den rettede leverance være brugbare, bevare de udtrykkelige krav og have korrekt anbefaling/konklusion. Brugeren skal ikke først reparere betydningen af svaret.

**Der er endnu ikke en samlet kvalitetsgodkendelse af A/B/C.** I de tidlige forsøg kunne den frie omskrivning miste gemmekravet eller udvide byggeforbuddet. Nedenfor står både de historiske forsøg og de nye kontroller af den fælles opgavemotor.

## Rettelser af den leverede tekst

De nye prøver sammenligner indholdet af begge faktisk gemte dokumenter efter genåbning af opgavedatabasen. Til et afgrænset felt skal resten af tekstens tegn være identiske. En forkortelse skal reducere ordtallet, og en gennemlæsning skal bekræfte samme vilkår, fakta, afsender og godkendelser. En afvist rettelse tæller som en uafsluttet opgave.

Tre nye brugerbeskeder afprøver forskellige rettelser i almindelig chat.

| Fiktiv opgave | Hvad der skal kunne genfindes i filerne |
| --- | --- |
| »Kan du stramme beskeden op, så den fylder mindre?« | Drift uden PC, gemt resultat og intet build før ja. Kildens PC-afhængighed, ugemte kladde, otte mock-tests og manglende fysisk test står også i den korte version. |
| »Jeg kommer klokken 14.15 i stedet. Ret kun klokkeslættet.« | 16.30 bliver 14.15. Torsdag og port C står ordret. Værkstedet skal stadig ringe og have et ja, før de udskifter dele. |
| »Formatet bliver CSV i stedet for PDF. Alt andet skal stå, som det gør nu.« | Kun PDF bliver til CSV. Maja, alle beløb i DKK og kravet om godkendelse før afsendelse er bevaret. |

Modellerne kører lokalt på udviklingsmaskinen med fiktive data. De bruger produktionskoden for planlægning, rettelse, lagring og genoptagelse. For den kuraterede telefonmodel anvendes de samme GGUF-vægte i en CPU-runtime. Svartid, RAM, iOS-filhåndtering, interaktion fra mobilchatten og kvaliteten af OCR på brugerens materiale kræver en fysisk iPhone. Lange kilder, flere samtidige indholdsændringer og uafgrænsede formuleringer har ingen generel kvalitetsgodkendelse.

**Qwen3.5 9B, endelig lokal kørsel.** Statusbeskeden gik fra 54 til 40 ord med alle syv kildeudsagn bevaret. Værkstedets tidspunkt og rapportens filformat var hver den eneste tekstforskel. Ved en særskilt rettelse til statusnotatet blev præciseringen om mock-tests tilføjet, og resten af beskeden bevaret. Et ekstra gebyr på 200 DKK genaktiverede beregningen. A endte på 7.700 DKK og B på 7.600 DKK, så anbefalingen skiftede til B. Alle fem prøver havde to gemte filer på samme opgave. Den første statusprøve tog 29,5 sekunder fra start til afsluttet rettelse på udviklingsmaskinen.

**Telefonens Qwen3 4B i lokal CPU-runtime.** I forsøget mærket `grounded-phone-r1` ændredes kun 16.30 til 14.15. Den oprindelige kladde bevarede denne gang også kravet om en opringning. Samme version forkortede statusbeskeden fra 47 til 37 ord, men lagde oplysningen om de beståede mock-tests sammen med de åbne punkter. Den sidste version behandler modstridende gruppemærkninger som neutrale kildefund. Et udtrykkeligt brugerkrav beholder sin status som krav.

**Endelig 4B-prøve.** Under tagget `final-phone` tog første besked og rettelse samlet 250,8 sekunder og fem modelkald i CPU-testen. De to filer tilhørte samme opgave og ejer. Teksten gik fra 39 til 34 ord. Begge dokumenter indeholdt de tre brugervilkår og de fire oplysninger om aktuel status. De otte beståede mock-tests stod denne gang som et kildefund. Den korte besked placerer status og vilkår ved siden af hinanden. Modtageren må selv udlede det næste arbejdstrin.

Den endelige Swift-testbinær er `.build/agent-eval-grounded-final/PhoneAgentEval` (SHA-256 `1a7127c56f5d8f0e6d3594e3d288d2e29b7be4363da53595604b433874ad46be`). 84 Swift/MCP-kontroller og 103 portable integrationskontroller bestod. De 10 scriptede Promptfoo-scenarier bestod, og 39 AG-UI-hændelser validerede. Reproduktion af en ny lokal prøve:

```text
python tools/run_phone_agent_real_model.py --case status-shorten --model qwen3.5:9b --binary-dir .build/agent-eval-grounded-final --tag gentag-9b
python tools/run_phone_agent_real_model.py --case status-shorten --backend phone --binary-dir .build/agent-eval-grounded-final --tag gentag-4b
```

Resultaterne ligger lokalt i `.build/agent-eval-output`. JSON-spor med tagget `final-local9` indeholder 9B-modellens svar og faktisk genlæste filer. `final-local-promptfoo.json` og `final-local-events.json` tilhører samme Swift-binær. Alle eksempler er fiktive.

## Hvad prøven faktisk kører

- Produktionens PhoneAgentLoop, GRDB og appens MCP-transport. Ingen ny agentmotor.
- Syntetiske krav/status og tilbud; isolerede, midlertidige dokumentfiler med genlæsning. Ingen personlig mail, nøgle, cloudkald, køb, afsendelse eller build.
- Den valgte model vælger selv værktøjer. Der er ingen tilbuds- eller statuskommando i produktionsruten. Testharnessen vælger kun input-fixturen.
- Opgavedatabasen genåbnes før en kort rettelse. Task-ID, bot-ID, filversioner og anbefalingen kontrolleres.
- `structuralPassed` betyder kun afsluttet kontrolflow, rettelse, samme ID og gemte filer. `semanticReviewRequired` er altid sand; den faktiske tekst læses særskilt.
- `--backend phone`: samme allerede tilstedeværende Qwen3-4B-Instruct-2507 Q4_K_M-vægt som appen. SHA-256 `3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597`. Eksisterende llama.cpp-filer på Windows/CPU, 8192 konteksttokens, 1280 svartokens, top-k 20, top-p 0,8, temperatur 0,7. Ingen ekstra JSON-grammatik.
- Ollama-prøver: allerede installerede Qwen3.5 9B og HauhauCS Aggressive Q4_K_M, samme angivne samplingbudget, uden nedarvede repetition/presence/frequency penalties eller draftmodel. Ollama bruger JSON-format; det er ikke identisk med telefonens runtime.
- Seed 42 og parametre registreres, men tilfældige task-ID'er og forskellige runtimes betyder, at hele forløbet ikke er bit-for-bit deterministisk.
- Den midlertidige testproces på loopback stoppes efter prøven. Intet downloades eller installeres; ingen runtime tilføjes i appen. Tiderne nedenfor er udviklingsmaskinens samlede prøvetider, **ikke** iPhone-hastighed.

## Gennemlæste resultater

Logs ligger i `.build/agent-eval-output/`; hver JSON indeholder den faktiske leverance, trace, modelparametre og testprogrammets SHA-256.

| Model og forsøg | Kontrolflow | Indhold | Tid / modelkald |
| --- | --- | --- | --- |
| Telefonens 4B, `offers-paraphrase`, `final-contract` | Én opgave efter genåbning, to dokumenter | Korrekt: A 7.500 DKK anbefales; efter 200 DKK gebyr bliver A 7.700, B 7.600 anbefales. Ingen bestilling. Små sprogfejl, men brugbar prisbegrundelse. | 418,9 sek. / 7 |
| Hauhau 9B, `offers`, `final-contract` | Samme opgave, tre dokumenter | Beregning og skift fra A til B korrekt. Et ekstra dokument viser fortsat overflødigt arbejde. | 123,6 sek. / 10 |
| Telefonens 4B, `status`, `acceptance-review` | Samme opgave, to dokumenter | Ikke godkendt: udvider byggeforbuddet til ændringer/fysisk test og taber den tydelige anmodning om at rette manglende gemning i revisionen. | 240,7 sek. / 5 |
| Telefonens 4B, `status-paraphrase`, `acceptance-review` | Samme opgave, to dokumenter | Ikke godkendt: opfinder, at PC-afhængighed gør et build umuligt; revisionen udelader byggeforbuddet. | 304,2 sek. / 6 |
| Qwen3.5 9B, `status`, `scope-review` | Samme opgave, to dokumenter | Ikke godkendt: bedre brevform, men byggeforbuddet mangler fortsat. | 30,6 sek. / 5 |
| Qwen3.5 9B, `status-paraphrase`, `scope-review` | Samme opgave, tre dokumenter | Ikke samlet godkendt: beskriver kildens ugemte kladde, men taber den i listen over manglende arbejde og blander produktets interne værktøjsnavne ind i kladden. | 23,0 sek. / 6 |

`final-contract` bruger testprogram `c5c36ea5…`; `acceptance-review` bruger `05e944d7…`. Den seneste `scope-review` bruger `ff46a13c…` og medtager bibliotekssletning/kontobinding samt en generel instruks om ikke at udvide brugerens forbud eller glemme dem under en rettelse. De ældre beståede tilbudsprøver er ikke omdøbt til en ny, fuldt bestået acceptprøve.

De ældre forsøg med lavere temperatur og særskilt thinking-budget gav ikke stabil forbedring og er ikke aktiveret i appen. Den ekstra modeldommer gav falske afvisninger og er heller ikke aktiveret. En kurateret models tilstedeværelse i menuen er ikke en kvalitetsgodkendelse.

En yderligere `scope-review` med telefonens 4B og `status-paraphrase` blev stoppet efter syv modelture, da modellen gentagne gange forsøgte at skrive dokumenter. Fire syntetiske delresultater og den uafsluttede journal er bevaret i `.build/agent-eval-output/scope-phone-partial/`, inklusive `outcome.json`. Forsøget er **ikke bestået**; den efterfølgende planlagte `status`-kørsel blev ikke startet. Kun den ejede udviklingsproces blev stoppet, ikke brugerens modeller eller produktionsservere.

Den efterfølgende kode stopper efter tre afviste gentagelser af en allerede udført ændring. Det er dækket af `testRepeatedDocumentWriteStopsEarlyAndKeepsSingleUnfinishedDeliverable`: én faktisk fil, fire modelture og `needsHelp`, ikke falsk færdig-status. Testen bruger en scriptet model; den dokumenterer stopadfærden, ikke en løsning på den rigtige models indholdsfejl. Den seneste testbinær ligger i `.build/agent-eval-delivery`; de ældre modelspor er bevaret med deres faktiske versionsidentitet.

## Hvad der stod åbent før rettelsesprøverne

1. Statusopgaven og en ny omformulering skal begge give en korrekt, færdig besked og en rettelse uden tabte/opfundne krav. Løsningen må ikke være en særskilt kommandorute eller et facitsvar i produktionen.
2. Kør en ny kombination af godkendte værktøjer, når modeladfærden består. En model må ikke godkende sig selv ud fra en filkvittering.
3. A's fotoanalyse, valg af kildeværktøjer og aktuelle offentlige salg skal kontrolleres på den faktiske telefon; de lokale kildevalidatorer er ikke bevis for hele oplevelsen.
4. C's animation, navigation og samme levende opgave skal kontrolleres på iPhone. Foundation-tests og syntakscheck erstatter ikke SwiftUI/EventKit eller RAM-målinger.

Cloudforbindelserne på iPhone er bevaret, men ikke afprøvet her: deres nøgler er ikke overført til Windows, og der skiftes aldrig udbyder automatisk. Ingen sammenligning mod Grok Bot, dot eller Muse er udført; der er kun forberedt fælles opgaver og målepunkter i ABC-testpakken.

## Reproduktion uden app-build

Testprogrammet fremstilles med `tools/check_phone_agent.sh` mod de allerede låste, lokale SDK-kilder. Det kompilerer Foundation-testprogrammer, ikke en iPhone-app. Seneste 69-kontrol-log: `.build/agent-eval-delivery/tests.log`. Nedenstående kommandoer angiver versionen for de registrerede `scope-review`-forsøg; nye forsøg med den seneste kode skal bruge `.build/agent-eval-delivery` og et nyt tag, så de eksisterende beviser ikke overskrives.

```text
python tools/run_phone_agent_real_model.py --backend phone --case status --binary-dir .build/agent-eval-scope --tag scope-review
python tools/run_phone_agent_real_model.py --backend phone --case status-paraphrase --binary-dir .build/agent-eval-scope --tag scope-review
python tools/run_phone_agent_real_model.py --model qwen3.5:9b --case status --binary-dir .build/agent-eval-scope --tag scope-review
```

Den model og alle testfiler, kommandoen refererer til, skal allerede være til stede. Der er ingen automatisk installation eller adgang til personlige testdata. En igangværende testbinær må ikke overskrives.
