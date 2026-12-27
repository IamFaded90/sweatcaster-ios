# Plan 11 · Chat — 06 Værktøjsinventar (50 navne, status)

Uddrag af 01d §2 (fuld analyse i 01-kortlaegning.md). Status pr. navn: A = PhoneAgentTools (hovedløkke), B = AssistantToolCatalog (legacy), C = AgentLocalTool, D = MCP-transport (0 nye), E = AgentBuiltTools (0 model-nåbare).

## 2. Komplet værktøjsinventar

### 2.1 Kontraktens grundproblem

`AgentToolSpec` i `Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentRecord.swift` har kun bl.a. `name`, `summary`, `changesData`, `approval`, `replaySafe`, `inputSources`, `textFields` og `allowsEmptyQuery`. Den har **ikke** et feltvis parameterskema.

Parametrene nedenfor er derfor rekonstrueret fra tre kilder:

- summary-fritekst i spec’en,
- `PhoneAgentTools.validate` og de konkrete dekodere i `execute`,
- `PhoneToolArguments` i MCP-laget.

Det er i sig selv et hovedfund: “Skemaet” er ikke ét sted og er ikke det, modellen får vist som fuld kontrakt.

### 2.2 System A — `PhoneAgentTools.specs` (33)

Kilde: `App/PhoneAgentTools.swift` (`specs`, `validate`, `execute`) + `App/AssistantPageTools.swift` for de fem Page-værktøjer. **A** = approval. **R/W** følger `changesData`.

| # | Værktøj | Formål og parameterskema (rekonstrueret) | A | R/W | Nåbarhed |
|---:|---|---|:---:|:---:|---|
| 1 | `tool_help` | Læs fuld beskrivelse af op til 6 værktøjer. Input: kommaseparerede navne eller JSON `{query}` / `{queries:[…]}` / JSON-liste. Kun allerede scoped katalog; giver ingen ny adgang. | Nej | R | Kun hovedløkke |
| 2 | `connected_read` | Læs oversigt fra en tilsluttet tjeneste. Input skal være præcis ét service-id fra den scoped summary. Forsvinder helt uden nævnt + bevilget tjeneste. | Nej | R | Kun hovedløkke, betinget |
| 3 | `date` | Dato/klokkeslæt forskudt i dage. Rent heltal −3650…3650. | Nej | R | Kun hovedløkke |
| 4 | `calculator` | Beregn udtryk. `{expression}` eller `{query}` som streng. | Nej | R | Begge løkker via forskellige indgange |
| 5 | `workspace_list` | Find filer i botens arbejdsrum. Søgeord eller tom streng; maks. 15 resultater i A. | Nej | R | Begge kataloger, forskellig semantik |
| 6 | `workspace_read` | Åbn én arbejdsrumsfil via præcist fil-UUID; A returnerer op til 10.000 tegn. Kræver normalt `workspace_list` som kilde. | Nej | R | Begge kataloger, forskellig semantik |
| 7 | `source_read` | Læs materiale delt direkte med opgaven via tegnindeks, fx `"0"`. Ikke arbejdsrumsfiler. | Nej | R | Kun hovedløkke, kun ved delt materiale |
| 8 | `source_search` | Søg i opgavens delte dokumenter. JSON `{query: påkrævet ≤400 tegn, limit?: 1–8}`. | Nej | R | Kun hovedløkke, betinget |
| 9 | `receipt_read` | Genlæs en verificeret kvittering fra samme opgave. JSON `{id: UUID, offset: streng-heltal ≥0}`. | Nej | R | Kun hovedløkke |
| 10 | `document_create` | Gem nyt dokument i arbejdsrummet. Efter kanonisering reelt `{title: 1–160 tegn, text: 1–20.000 tegn}`. | Nej | W | Kun hovedløkke |
| 11 | `memory_search` | Find gemte oplysninger med søgeord. Kun iPhone-rute til privat hukommelse. | Nej | R | Kun hovedløkke |
| 12 | `task_recall` | Find tidligere opgaver/resultater med søgeord. | Nej | R | Kun hovedløkke |
| 13 | `memory_remember` | Husk et udsagn, brugeren udtrykkeligt beder om. Ren tekst, ikke-tom, ≤1.200 tegn; direkte skrivning kræver brugerens eget ønske. | Nej | W | Kun hovedløkke |
| 14 | `calendar_list` | Læs kalenderen én dag. Heltal −365…365; returnerer snapshot inkl. destinationer. | Nej | R | Kun hovedløkke |
| 15 | `reminder_list` | Læs uafsluttede påmindelser; søgeord eller tom tekst. | Nej | R | Kun hovedløkke |
| 16 | `contacts_find` | Find kontakt på iPhone. Navn som ikke-tom tekst ≤80 tegn. | Nej | R | Kun hovedløkke |
| 17 | `mail_find` | Find mails i tilsluttet Gmail. Fritekst, afkortes til 500 tegn og omskrives af inbox-regler. | Nej | R | Kun hovedløkke, adgangsbetinget |
| 18 | `mail_read` | Læs én mail eller tråd. Mail-id eller `thread:<id>`; valget skal kunne føres tilbage til `mail_find`-bevis. | Nej | R | Kun hovedløkke, adgangsbetinget |
| 19 | `calendar_create` | Opret kalenderaftale. JSON med påkrævet `title`, ISO8601 `start`/`end`, `end > start`, fremtid + destinationsfelter valideret mod `calendar_list`-kvittering. | **Ja** | W | Kun hovedløkke |
| 20 | `reminder_create` | Opret påmindelse. JSON med påkrævet `title`, ISO8601 `due` i fremtiden + destinationsfelter fra `reminder_list`. Der er en inkonsistens: validate tillader titel ≤500, execute kræver ≤160. | **Ja** | W | Kun hovedløkke |
| 21 | `web_search` | Find offentlige kilder via telefonens internet. Kun offentlige termer fra brugerens opgave. | Betinget | R | Begge kataloger, forskellig rute/semantik |
| 22 | `web_read` | Læs offentlig side via præcis HTTPS-URL; URL skal bestå `task.permitsSourceURL`. | Nej | R | Kun hovedløkke |
| 23 | `card_identity` | Registrér aflæst Pokémon-kortvariant før prissøgning. JSON med 6 påkrævede strenge: `name`, `language`, `set`, `number`, `variant`, `grade`. | Nej | R* | Kun hovedløkke; registrerer kun i kvittering |
| 24 | `card_sales` | Tjek læste salg og maksbud. Enten `{}` efter `web_read` eller fuld JSON med `identity`, `sales[]`, evt. `budgetDKK` og `rates[]`. | Nej | R | Kun hovedløkke |
| 25 | `parcel_status` | Find Proshop-ordre/PostNord-status i godkendt mail. JSON med præcis én af `{order}` eller `{tracking}`; værdien skal forekomme i opgavekonteksten og bestå formatvalidering. | Nej | R | Kun hovedløkke, betinget |
| 26 | `parcel_follow` | Følg kontrolleret forsendelse. JSON `{receiptID, trackingID, accountID}` skal matche en verificeret `parcel_status`-kvittering præcist. | **Ja** | W | Kun hovedløkke |
| 27 | `run_javascript` | Bearbejd data lokalt og gem som ny fil. JSON `{name ≤100, code ≤8.000 bytes, fileID?: UUID, input?: ≤2.000}`; `fileID` og `input` udelukker hinanden. | Nej | W | Begge løkker, samme motor men forskellige kald-id/gates |
| 28 | `follow_up` | Gem opfølgning + lokal notifikation. JSON `{date: ISO8601 i fremtiden, text ≤500}`. | **Ja** | W | Kun hovedløkke |
| 29 | `list_pages` | Find eksisterende Pages for denne AI. Tom tekst. | Nej | R | Kun hovedløkke, kun Page-opgaver og ikke-cloud |
| 30 | `get_page` | Læs Page med indhold + version. Side-id/slug som tekst. | Nej | R | Kun hovedløkke, betinget |
| 31 | `create_page` | Opret Page. JSON `Update{id, title, content{summary,kpis,charts,tables}, refresh_prompt?}`. | **Ja** | W | Kun hovedløkke, betinget |
| 32 | `update_page` | Opdatér Page og bevar historik. JSON med `id`, i praksis påkrævet `expected_version`, `content`, evt. `title`; aktuel version skal være læst først. | **Ja** | W | Kun hovedløkke, betinget |
| 33 | `set_page_schedule` | Skift Pages opdateringsplan. JSON `{id, expected_version, enabled, interval_minutes?, update_prompt?}` med betingede krav ved aktivering. | **Ja** | W | Kun hovedløkke, betinget |


### 2.3 System B — `AssistantToolCatalog` + `AssistantToolRuntime` (20)

Kilder: `App/AssistantToolCatalog.swift` (`ID`, `discover`, `instructions`, `AssistantToolGate.admit`), `App/AssistantToolRuntime.swift` (`execute`), `App/AssistantToolLoop.swift`.

System B har **intet approval-begreb og intet typet skema**. Input er én streng. Flere værktøjer ignorerer modellens input helt og bruger i stedet den oprindelige brugerbesked eller det aktuelle arbejdsvalg — markeret **input ignoreres**. `changesFiles` er kun sat på `save_note` og `run_javascript`; `create_song` og `watch_create` har reelle sideeffekter uden W-flag.

| # | Værktøj | Formål og input | W/sideeffekt | Nåbarhed |
|---:|---|---|:---:|---|
| 1 | `find_tools` | Find relevante værktøjer ud fra emne. Kører `discover` og **udvider `offered`-mængden i samme tur**. | Nej | Kun legacy; altid i basis |
| 2 | `working_context` | Læs aktuelt arbejdsvalg. **Input ignoreres.** | Nej | Kun legacy; altid i basis |
| 3 | `workspace_list` | Find filer; søgeord/tom. Maks. 6, sorteret efter opdatering. | Nej | Legacy kun ved arbejdsrumsbetingelser |
| 4 | `workspace_read` | Læs én fil via UUID; rangeret uddrag ≤650 tegn. | Nej | Legacy kun ved arbejdsrumsbetingelser |
| 5 | `workspace_read_many` | Læs 1–3 filer i ét kald. JSON-liste af distinkte UUID’er; input ≤150 bytes; ≤520 tegn pr. fil. | Nej | Kun legacy; kun ved automatisk arbejdsrumslæsning |
| 6 | `save_note` | Gem kort note i fast fil `Agentnote.md`. Ren tekst ≤2.400 UTF-8 bytes. | **W** | Kun legacy; kræver gemme-/artefaktord uden negation |
| 7 | `shortcut_list` | Vis registrerede genveje, maks. 8. **Input ignoreres.** | Nej | Kun legacy ved arbejdsrumsnøgleord |
| 8 | `open_song` | Klargør Sangstudiet med musikbeskrivelse. Handoff til UI; producerer intet resultat. | UI | Kun hvis kaldsstedets `actions` indeholder `.song` |
| 9 | `open_images` | Klargør Billedstudiet med beskrivelse. Handoff til UI. | UI | Kun hvis `.images` er i `actions` |
| 10 | `open_browser` | Åbn agentbrowser med opgavetekst. Handoff. | UI | Kun `AgentChatSending`; **altid filtreret fra i `ChatView.sharedToolbox`** |
| 11 | `open_workspace` | Åbn arbejdsrum med opgavetekst. Handoff. | UI | Kun `AgentChatSending`; filtreret fra i `sharedToolbox` |
| 12 | `web_search` | Søg offentligt på nettet; execute kræver 1–180 tegn og afviser private/mistænkelige mønstre. Kan gå via PC-API i legacy, mens A altid bruger telefonen. | Nej | Legacy ved `web == true` |
| 13 | `inspect_capabilities` | Mål modeller, PC, tjenester og iPhone-RAM. **Input ignoreres.** | Nej | Kun legacy; altid i basis |
| 14 | `create_song` | Start sang/remix. **Input ignoreres**; bruger oprindelig anmodning + valgt placering fra kontekst. | **Sideeffekt, ikke W-flagget** | Kun legacy ved sangbetingelser |
| 15 | `job_status` | Læs faktiske sangjobs/resultater, maks. 3 poster. **Input ignoreres.** | Nej | Kun legacy ved sangbetingelser |
| 16 | `run_javascript` | Beregn/sortér lokalt med samme `AssistantScriptRequest` som A. Legacy kræver desuden, at scriptet er listet i turen, og bruger fast script-id pr. runtime. | **W** | Legacy ved scriptnøgleord + note-skrivetilladelse |
| 17 | `analyze_music` | Mål valgt sangs tempo, niveau og puls. **Input ignoreres.** | Nej | Kun legacy ved sangbetingelser |
| 18 | `review_result` | Se valgt resultatbillede eller 3 videoframes mod krav. **Input ignoreres.** | Nej | Kun legacy ved billede/klip-kontekst |
| 19 | `watch_create` | Opret overvågning af HTTPS-link eller besked ved færdigt sangjob. Målet parses fra brugerens oprindelige besked, ikke model-input. | **Persistent sideeffekt, ikke W-flagget** | Kun legacy ved watch-/sangjobbetingelser |
| 20 | `watch_list` | Læs overvågninger + seneste hændelser, maks. 6 + 3. **Input ignoreres.** | Nej | Kun legacy ved watch-betingelser |

**Kaldsstedsforskel:** `ChatView.sharedToolbox` i `App/AssistantChatTools.swift` sætter kun `actions = [.song]` og evt. `.images`. Derfor kan hovedchattens legacy-sti aldrig tilbyde `open_browser` eller `open_workspace`, mens `AgentChatSending.swift` tilbyder alle fire handoffs.

### 2.4 System C — `AgentLocalTool` (3 navne uden for katalog B)

Kilde: `App/AgentConversationTools.swift` (`AgentLocalTool`) + `App/AgentReplyDriver.swift`.

| Navn | Forhold til System A | Nåbarhed |
|---|---|---|
| `calculator` | Samme hjælper og semantik som A | Tilbydes via legacy-instruktioner; udføres af `AgentLocalTool.answer`, ikke `AssistantToolRuntime` |
| `date` | Samme hjælper og semantik som A | Som ovenfor |
| `calendar` | Læser én dags kalender, men returnerer kun en tekstoversigt og kan ikke levere de destinationsdata, `calendar_create` kræver | **Fantomnavn:** Findes i intet katalog og ingen spec. Udføres kun, hvis `readCalendar`-closure er leveret under snævre betingelser i `AgentChatSending`; ellers bliver kaldet “unavailable” og udløser repair |

### 2.5 System D — `PhoneAgentMCP` / `PhoneToolArguments` (0 nye værktøjer)

Kilde: `App/PhoneAgentMCP.swift`; kaldested `App/PhoneAgentCoordinator.swift`.

MCP-laget transporterer de 33 A-værktøjer, men opretter en **ny in-process `MCP.Client` pr. kald**, kalder `listTools()` og derefter `CallTool`. `PhoneToolArguments` er et tredje skemalag, hvor hvert værktøj får præcis ét felt:

- Særlige felter: `days`, `expression`, `url`, `name`, `messageOrThreadID`, `statement`, `query`, `eventJSON`, `reminderJSON`, `document`, `fileID` — i alt 12 distinkte feltnavne.
- 16 værktøjer har et særskilt felt; **17 får kun generisk `input`**.
- `calendar_create`, `reminder_create` og `document_create` bærer deres indre JSON som en streng i `eventJSON`/`reminderJSON`/`document` — MCP-skemaet beskriver altså ikke de indre felter.
- `idempotentHint` sættes fra `replaySafe`; ingen produktions-spec sætter `replaySafe: false`, så selv skrivninger fremstår idempotente i MCP-metadata, selv om løkken heldigvis har sine egne checkpoints.

### 2.6 System E — `AgentBuiltTools` (dynamiske værktøjer)

Kilde: `App/AgentBuiltTools.swift`.

`AgentBuiltTool` er kun en `Decodable`-model med `id`, `title`, `description`, `checks` + SwiftUI-view. Værktøjerne bygges og køres på PC’en via `LiveAPI.moduleJSON("agent-tools")` og relaterede endpoints. De registreres **ikke** i `PhoneAgentTools.specs`, `AssistantToolCatalog`, `AgentToolPolicy` eller MCP-laget. Hverken hovedløkken eller legacy-løkkens `tool_help`/`find_tools` kan opdage eller kalde dem.

**Konsekvens:** Brugerbyggede værktøjer er i dag en UI-/PC-funktion, ikke en agentfunktion. Antallet kan ikke tælles fra repoet.

### 2.7 De vigtigste overlap og dubletter

1. **Samme navn, forskellig semantik:** `workspace_list` (A maks. 15 / B maks. 6 sorteret efter opdatering), `workspace_read` (A første 10.000 tegn / B rangeret uddrag ≤650 tegn), `web_search` (A telefon / B evt. PC), `run_javascript` (samme motor, men forskelligt kald-id og gates).
2. **Forskellige navne, samme handling:** `save_note` er en fattigere `document_create`; det bevises af, at `AssistantToolRuntime.isAllowed` tjekker `save_note` mod hovedløkkens tilladelse `"document_create"`.
3. **Tre “læs mere”-adresser:** `workspace_read` bruger fil-UUID, `source_read` bruger tegn-offset i delt materiale, og `receipt_read` bruger kvitterings-UUID + offset. Summary-teksterne bruger plads på at skelne dem, fordi navnene ikke gør det.
4. **`calendar` vs. `calendar_list`:** Samme læsehandling, men legacy-varianten kan ikke føde en oprettelse, fordi den ikke returnerer destinationer.
5. **To metaværktøjer med forskellig magt:** `tool_help` beskriver kun allerede tilladte værktøjer; `find_tools` udvider den tilbudte mængde midt i turen.
6. **Tre “senere”-værktøjer:** `follow_up`, `watch_create` og `parcel_follow` overlapper i tid/overvågning, men har forskellige kataloger, gates og backends.
7. **Farlig navnenærhed:** `open_song` klargør kun UI; `create_song` starter reelt et job. Begge findes kun i legacy-kataloget.
8. **`connected_read` overlapper direkte værktøjer:** Samme underliggende kalender/mail/kontakter/opgaver kan læses både via forbindelsestjenesten og via de dedikerede værktøjer, med forskellige konti og gates.
9. **Manglende app-handoffs i hovedkataloget:** Der findes intet hovedløkke-værktøj til at åbne Arkade/spil, og legacy-handoffs dækker kun sang/billeder/browser/arbejdsrum — ikke spil og ikke alle appfunktioner, brugeren forventer, at Young YN selv kan finde.

---

## 3. Sådan vælges et værktøj i dag — trin for trin
