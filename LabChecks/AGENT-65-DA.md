# FadedAI Test · 65 punkter og iPhone-prøve

Arbejdet ligger lokalt på `codex/engine-lab-163`. Ingen installation, IPA, workflow-kørsel eller push. Den installerede udgave indeholder derfor ikke disse ændringer. Denne liste skelner mellem det, der er skrevet i koden, det, vi har prøvet lokalt, og de funktioner, der stadig har begrænsninger.

## Begynd på telefonen med PC’en slukket

Brug testdata og en særskilt bot. Der skal være net på telefonen til tjenester, OAuth og Cloud. Den lokale model kan bruges i flytilstand efter download. En nøgle, der kun ligger på PC’en, er ikke tilgængelig på telefonen.

1. Åbn botprofilen via portrættet. Vælg **Cloud**. Indsæt en OpenRouter- eller NVIDIA-nøgle direkte på iPhone. Kontrollér navnet på den valgte model. OpenRouter er begrænset til modeller markeret gratis med nulpriser i kataloget. NVIDIA kræver fravalg af gratisfilteret. Tjek selv din kvote. Du behøver ingen GGUF for denne prøve.
2. Skriv »Skriv en kort velkomst på dansk«. Annullér deling. Beskeden skal stå klar, og der må ikke komme et modelsvar. Send igen, læs udbyder og eventuel reserve, godkend og se svaret. Prøv derefter at skifte til lokal model og slå nettet fra. Ved manglende model skal appen give besked uden at skifte tjeneste.
3. Med internet åbner du **Forbindelser** i profilen eller fra chatten. Tilføj en betroet MCP-tjeneste eller en OpenAPI-beskrivelse på HTTPS. Prøv et helt nyt læseværktøj. Sammenhold felterne med det, du beder om. Et forslag giver ingen adgang. Afvis første gang og kontrollér, at ingen oplysninger bliver hentet.
4. Prøv med en lokal model og derefter med Cloud alene. Ved Cloud kan du vælge **Del til værktøjsforslag**. Kontrollér listen med navne. Vælg værktøjet. Ved enkle felter kan du vælge **Gennemgå feltforslag med Cloud**. Se de præcise oplysninger og annullér første gang. Gennemgå kontoen og felterne, tillad opslaget og send. Ved Cloud skal du også tage stilling til deling af resultater. Sammenhold svaret med **Værktøjer og dokumenter**.
5. Tilføj to eller tre forskellige læseopslag til én opgave. Tryk Stop under andet opslag, genåbn opgaven og vælg **Fortsæt opgave**. Første bekræftede resultat skal bestå. Det afbrudte opslag kan blive gentaget efter ny godkendelse. Skift konto i en særskilt prøve. Adgang til den gamle konto skal afvises.
6. Spørg »Er der nye mails, der kræver min stillingtagen?«. Ved én tilsluttet Gmail-konto skal du kunne vælge **Læs én gang** i chatten. Første login kræver opsætning og tilladelse hos udbyderen. Afvis, prøv igen og sammenhold med indbakken. Ingen mail må sendes. Test også to konti og en afbrudt forbindelse.
7. Opret to bots. Tilføj en privat huskeregel og en metode hos A. Del kun et kort uddrag af et svar med B. Kontrollér teksten, at B skal godkende sine egne opslag, og at B ikke har A’s minder eller nøgle. Slet prøveuddraget, og kontrollér trådene efter genåbning.
8. Vælg en lokal model og en kort opgave i **Planer**. Slå **Kør automatisk på iPhone** til. Luk appen, vent til fristen og åbn den samme bot igen med den valgte model. Kontrollér én ny tråd uden eksterne kald. Genåbn for at kontrollere, at opgaven ikke kører igen.
9. Prøv store tekststørrelser, langt JSON-indhold og enslydende værktøjer fra forskellige konti. Kontrollér modtager, læsbarhed, tabeller, tal og grafer mod de rå oplysninger. Prøv også at afbryde nettet, fjerne adgangen og slette testbotten.

Fortsæt med [PC, parring, Docker og sletning](COMPUTER-DA.md) og [lokale modeller, bilag og gamle funktioner](TEST-DA.md).

## Hvad er afprøvet?

- **Rigtig XXS på Windows** · `Qwen3.5-9B-UD-IQ3_XXS.gguf`, SHA-256 `40d0f32cd3030b04f0784139a589fb63e876cfbf8667d56311b79783c74fd149`. Først 3/5. Efter ændret valg af værktøj 5/5 og 5/5 ekstra med ny ordlyd og ændret rækkefølge. Det er ni valg og ét feltforslag. Resultatet siger intet sikkert om alle nye opgaver.
- **Hel opgave med XXS** · Modellen valgte et nyt udstillingsopslag og udfyldte PK-805. Første forsøg stoppede inden opslaget. Efter rettelsen brugte motoren den godkendte forespørgsel præcis én gang og svarede Ravnsalen med bekræftet resultat. Tjenesten var fiktiv. Se [modelprøven](LabRouterProbe.swift) og [kørselsprogrammet](router_probe.py).
- **Swift på Linux** · Syv kontroller i [check_agent.sh](check_agent.sh) bruger opgavemotoren, GRDB og simulerede systemfunktioner. 35 beståede grupper fordelt på botarbejde 1, forbindelser 18, sessioner 4, chatadgang 2, chat med Cloud 6, Cloud 3 og PC-adresser 1. Afbrudt opslag gav rækkefølgen A, B, fornyet samtykke, B, C. En udskiftet konto på samme adresse blev afvist. Afvist Cloud-deling gav nul kald. Godkendt bogopslag gav ét dataopslag og ét modelsvar med kilde-ID efter genåbning.
- **Windows** · 34 beståede lokale tests, herunder parring, kontoadskillelse, værktøjer, dvale og genåbning. Docker-kaldene brugte en testimplementering. Automatisk godkendelseskontrol afviste at starte en midlertidig AIO-container på grund af den tidligere begrænsning om containerstart.
- **Stadig uprøvet** · SwiftUI er kun syntakskontrolleret. Ingen iOS-kompilering, fysisk iPhone, Apple-nøglering, live OAuth, rigtige konti, reelt modelkald til Cloud, brugerens Windows-installation eller betjening af et rigtigt AIO-skrivebord. Ingen af resultaterne er et bevis for iPhone-drift.

### Gentagelse i lokalt testmiljø

Kør `bash LabChecks/check_agent.sh` med `GRDB_SQLITE` sat til GRDBSQLite-kilderne, `GRDB_DEBUG` til mappen med Modules og GRDB.build og `TEST_CORE` til en aktuel PhoneAgentCore.swiftmodule og PhoneAgentCore.o fra testgrenen. Prøverne bruger simulerede systemfunktioner på Linux. Den fælles kerne skal også indeholde den nye parameter `fixedReads`.

Modelprøven køres separat med `python LabChecks/router_probe.py <GGUF-fil> bash LabChecks/check_agent.sh --router`. I et delt Windows/Linux-miljø erstattes kommandoen efter GGUF-filen med en tilsvarende kommando i Swift-miljøet med åben standardindgang. Python 3.11 eller nyere og lokal Ollama kræves. Modellen skal ligge på samme drev som arbejdsområdet for at kunne hardlinkes. Midlertidige modelfiler ligger i den ignorerede mappe `.build/lab-router`. Scriptet kræver begge delresultater på 5/5 og et bekræftet slutresultat.

## Gennemgang af de 65 punkter

**Kode** betyder, at funktionen findes i testgrenen. **Delvis** beskriver en faktisk afgrænsning. **PC** angiver krav om den opdaterede Windows-version. **Net** kan bruges uden PC, hvis tjenesten er uafhængig af PC’en.

| Nr. | Funktion og afgrænsning | Status |
|---:|---|---|
|1|Find læseværktøjer på den tilsluttede MCP-server|Kode · net|
|2|Kontrollér katalog og version igen før brug|Kode · net|
|3|Søg og prioritér værktøjer for den aktuelle bot|Kode|
|4|Brug modellen til at foreslå værktøj eller almindeligt svar|Kode|
|5|Foreslå og kontrollér argumenter lokalt. Cloud kan efter særskilt godkendelse foreslå op til 24 enkle felter uden at se kontoen, tidligere værdier eller serverbeskrivelser|Kode|
|6|Saml op til tre særskilt godkendte dynamiske opslag|Kode · net|
|7|Kontrollér svar mod kvitteringer. Ugyldige forslag kan rettes manuelt. Ingen automatisk ny datakilde|Delvis|
|8|Genoptag på samme ID efter ny tilladelse og undgå allerede bekræftede kald|Kode|
|9|Tilføj MCP via HTTPS og Streamable HTTP med JSON eller SSE|Kode · net|
|10|Tilføj nøgle som Bearer eller X-API-Key, hvor tjenesten understøtter det|Kode|
|11|Læs OpenAPI 3 JSON med kompatible GET-operationer, simple parametre og interne henvisninger til parametre og skemaer|Delvis · net|
|12|Find flere private Composio-konti end de 12 faste typer, når værktøjerne har læsemærke og kompatibelt skema|Kode · net|
|13|Åbn login fra chatten. Ét tryk ved én allerede tilsluttet Gmail-konto|Kode · net|
|14|Kontrollér OAuth og forny adgang hvor understøttet|Kode · net|
|15|Skeln mellem konti og lås et opslag til valgt identitet|Kode|
|16|Test adgang, vis afvist eller ændret forbindelse, kræv ny tilladelse|Kode · net|
|17|Administrér udvidelser i Windows Modelcenter|Kode · PC|
|18|Tilføj forbindelsesbeskrivelser og aktivér godkendte lokale værktøjer|Kode · PC|
|19|Par med QR eller engangskode og hent forbindelser efter bekræftelse|Kode · PC|
|20|Test et lokalt værktøj før aktivering|Kode · PC|
|21|Se kald og svartider|Kode · PC|
|22|To interne MCP-værktøjer. Ingen processtyring af vilkårlige lokale MCP-servere|Delvis · PC|
|23|Versionér og gendan pakker på PC. Importerede konti på telefonen ændres ikke automatisk|Kode · PC|
|24|Importér og eksportér forslag uden kontonøgler. Aktivér særskilt på telefonen|Kode|
|25|Læs deklarative SKILL.md-filer med forhåndsvisning og standardmæssigt deaktiveret metode|Kode|
|26|Bevar særskilte instruktioner, metoder, hukommelse og tråde pr. bot|Kode|
|27|Foreslå en metode ud fra bekræftede trin til manuel godkendelse|Kode|
|28|Opret specialiserede bots og tråde uden appændringer|Kode|
|29|Overdrag et valgt resultat til en anden bot til lokal gennemgang|Kode|
|30|Styr web, forbindelser, Cloud, deling og planer pr. bot|Kode|
|31|Planlæg lokalt med valgt model eller påmindelse, enkeltvis eller dagligt|Kode|
|32|Udfør en forfalden opgave i forgrunden. Ingen garanti ved låst telefon eller lukket app|Delvis|
|33|Dan felter fra godkendte skemaer, vis de endelige JSON-værdier|Kode|
|34|Vis bekræftede resultater som rækker, kort, tabeller og valgbare talserier, hvor data passer|Kode|
|35|Godkend, annullér og genoptag fra samtalen|Kode|
|36|Vis telefon, valgt udbyder og computerstatus på relevante skærme|Kode|
|37|Opbevar nøgler og parring pr. bot i iOS-nøgleringen|Kode|
|38|Afvis ændret skema, uvedkommende konto og ukendte handlinger. Serverbeskrivelser behandles som data|Kode|
|39|Afbryd, fjern eller slet lokalt. Ekstern adgang tilbagekaldes separat hos tjenesten|Kode|
|40|Regressionstest med ukendt værktøj, afbrydelse og genåbning|Lokalt prøvet|
|41|Adskilt Linux-miljø pr. bot på parret PC|Kode · PC|
|42|Adskilt lager og kontrol af ejerskab før stop og sletning|Kode · PC|
|43|Vis skærmbilleder løbende med eksisterende API. Ingen separat noVNC-forbindelse|Delvis · PC|
|44|Overtag med tryk, tekst, rulning og Enter|Kode · PC|
|45|Start lokal browser med Playwright, hvis den findes i AIO. Ingen internetadgang i containeren|Delvis · PC|
|46|Bevar profil og arbejdsfiler mellem stop og genoptagelse|Kode · PC|
|47|Godkend, test og fjern pakkede værktøjer. Ingen fri pakkeinstallation|Delvis · PC|
|48|Stop efter inaktivitet, når der ikke er arbejde eller aktiv visning|Kode · PC|
|49|Genoptag og forny parring uden at fjerne bottens filer|Kode · PC|
|50|Vis CPU og hukommelse og brug eksisterende Docker-grænser|Kode · PC|
|51|Gem og gendan tekstkopier. Intet komplet øjebliksbillede af Docker-volumen|Delvis · PC|
|52|Del valgt fil som kopi med modtagerbot|Kode · PC|
|53|Start ny opgave hos modtageren på det valgte resultat. Ingen fri adgang til andre bots|Kode · PC|
|54|Eksportér og importér valgte tekster og resultater. Flytning af hele miljøet til ekstern vært mangler|Delvis · PC|
|55|Sammenhold resultat og fil. Kontrollen bekræfter bytes, ikke svarenes faglige kvalitet|Kode · PC|
|56|Brug NVIDIA fra iPhone med egen nøgle|Kode · net|
|57|Brug OpenRouter fra iPhone med egen nøgle|Kode · net|
|58|Indtast nøglen direkte eller overfør den én gang fra parret PC efter konkret godkendelse|Kode · PC kun ved overførsel|
|59|Hent modelkatalog og validér ny nøgle før udskiftning|Kode · net|
|60|Vælg automatisk ud fra beskedens omfang og tilgængelige modeller. Ingen kvalitetsgaranti|Kode|
|61|Fastlås foretrukken model og reserve pr. bot|Kode|
|62|Håndhæv gratisvalg hos OpenRouter. Afvis NVIDIA ved krav om kendt nulpris|Kode|
|63|Vis forsøg, svar og oplyst tokenforbrug. Ingen fælles fakturavisning|Kode|
|64|Begræns daglige kald og svartokens. Grænsen dækker ikke en samlet regning hos tjenesten|Delvis|
|65|Kræv særskilt samtykke ved Cloud og efter genåbning. Kun en valgt reserve hos samme tjeneste|Kode|

## Genbrug og tekniske grænser

Kilde-mappen har leveret mønstre og kode til Swift-udgaven af `litertToolSelector.ts`, Cloud-klienten fra `openAICompatibleProvider`, metodehåndtering fra `Agent18.swift`, overdragelse fra `SelectedWork.unsentHandoff` og dvale fra `SelectedResources.swift`. Derudover genbruges PhoneAgentCore, GRDB, botcomputeren og de eksisterende iPhone-forbindelser. Ingen ekstra model, server eller ny login-konto er oprettet.

Nye kompatible tjenestebeskrivelser kan bruges efter installation af testversionen uden et nyt iPhone-build. En tjeneste, som kræver nye protokoller, en helt ny OAuth-opsætning eller skriveadgang, kræver fortsat særskilt understøttelse. Brug kun betroede servere. Et læsemærke er en oplysning fra tjenesten.

Koden anvender [Composios værktøjsmærker](https://docs.composio.dev/docs/tool-tags) ved valget af læseoperationer. Ved modelkald bruges [OpenRouters indstillinger for udbydervalg](https://openrouter.ai/docs/guides/routing/provider-selection) og [NVIDIAs API](https://docs.nvidia.com/nim/large-language-models/reference/api-reference). For PC-parring er transportundtagelserne begrænset til fire IPv4-områder og nyttelasten krypteret i appen. Se [Apples dokumentation om lokal netværksadgang](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking).
