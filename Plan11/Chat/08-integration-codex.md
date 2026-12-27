# Plan 11 · Chat — 08 Integration og Codex-opgaver

Gren: `muse/chat` (fra 07fbee5). Codex integrerer; motoren (PhoneAgentLoop, kataloger, routere, MCP-lag) er Codex' ejerskab. App-laget fra fase 2 bygger kun på eksisterende data/veje.

## C-opgaver (motor) — opdateret efter fase 2

| # | Opgave | Status efter fase 2 |
|---|---|---|
| C-1 | Ét kanonisk værktøjskatalog: én `AgentToolSpec` pr. værktøj med `fields`-skema, domæne, kind, approval, kvitteringsberettigelse, tilgængelighed. `AssistantToolCatalog.ID` ophører som selvstændigt katalog; `PhoneToolArguments` som selvstændig kontrakt slettes. | Åben. Inventar i 06. |
| C-2 | Intent kun som hint: routing må ikke sætte `pending` eller tømme kataloget; seedet `web_search` bliver `requiredReads`-hint; hintkilder logges som events. | Åben. |
| C-3 | Afkobl `completionCheck`/`planGoal` fra review og færdig-gate (FEJL-1/FEJL-2). Bevis-fuldførelser bliver navngivne efter-betingelser med regel-ID. | Åben. |
| C-4 | Fuld beskrivelse til modellen — betinget af M0: ikke 33 fulde skemaer lokalt; lagdelte beskrivelser (navn + én linje i L0, fulde skemaer kun for valgt domæne). | Åben, afventer M0. |
| C-5 | Slå `ModelRouter` + `PhoneSpecialistRouter` sammen til én router, der persisterer beslutning + begrundelse som journal-event. | Åben. |
| C-6 | Synlig research-fallback: `AgentInternetRead` må ikke falde tavst PC→iPhone; kildeskift vises på kvitteringen/UI. | Åben. |
| C-7 | PC-status med udløb/heartbeat + feltet `lastSuccessfulPCCheck: Date?` (præcis spec fra Hold B): sættes ved hvert succesfuldt health-svar, persisteres pr. bot, og UI viser "sidst set for X min siden" i stedet for forældet status. LiveAPI er i dag stateless, og health-resultater kasseres — feltet findes ingen steder endnu, derfor byggede app-laget bevidst ingen "sidst set"-visning. | Åben. |
| C-8 | Fjern MCP-omvejen pr. kald: direkte lokal `execute`; MCP kun mod reelle eksterne servere. | Åben. |
| C-9 | Ærlig baggrundsforventning: BGTask eller tydelig forgrundsgrænse; baggrund annullerer i dag alt arbejde, genoptagelse kun i forgrund. | Åben. |
| C-10 | M0-måleprogrammet: kør testpakken i 07 (60 danske beskeder) med faktorerne fra 01d §7.4 (katalog 3/8/15/33 × beskrivelsesform × mekanisme × ≥3 lokale modelstørrelser + Apple Foundation Model). Vedtag portene FØR kørsel. Journaldata skal udvides med: korrekt-værktøj-facit, JSON-gyldig ved første forsøg, parameternøjagtighed pr. felt — først da kan en resultatvisning bygges i app-laget. | Åben. Testpakken er leveret i 07. |
| C-11 | Strukturerede fejl + tids-/rutedata (feltliste fra Hold F — app-lagets kort viser bevidst ingen af disse i dag): `AgentCall.createdAt`; `AgentReceipt.startedAtMilliseconds`, `durationMs`, `route`, `fallbackUsed`; struktureret `ToolError {code, messageDA, modelHint, retryable, retryScope}` på kvitteringen; `batchID` på kvitteringer; hint-/router-events; approval `decidedAt` + scope; TOOL_CALL_END-tidspunkt. | Åben. |
| C-12 | Domæneindeks + eskaleringspolitik: to-trins domænevalg lokalt (3–5 fulde skemaer; hård testgrænse 8), navngivne eskaleringstriggere (`catalogTooLarge`, `multiStepDependent`, `repeatedToolError`, `invalidReplyTwice`) med én-linjes forklaring og synligt pilleskift. | Åben, afventer M0. |
| C-13 | Parallelle uafhængige læsninger til sidst: kun replay-sikre læsninger, maks. 3; skrivninger og approvals forbliver serielle. | Åben. |
| C-14 | **Ny fra fase 2:** Én chatflade — konvertering af de 19 AgentPhoneChat-kaldesteder. Hold C beviste, at app-laget ikke kan rute dem ind i ChatView uden at bryde kalderne: ChatView mangler en bot-parameter og en entry-request til forvalgt bot, og historikmodellerne er forskellige. Kræver: entry-API på ChatView (bot + forvalgt kontekst), fælles historikmodel eller adapter, og gennemgang af alle 19 steder (liste med begrundelse i Hold C's rapport, opsummeret i 05 pkt. 4). | Åben. |
| C-15 | **Ny fra fase 2:** Sovende på Dynamic Island: tilføj maskot-tilstandsfelt til Live Activity `ContentState`, og lad `.offline`-tonen skrive til det. I dag har ContentState intet maskotfelt, og `.offline → .sovende` har kun én forbruger (SettingsOverview-note). App-laget har koblet tonen på ægte signaler (PC utilgængelig) og fjernet figuren fra app-fladerne. | Åben. |
| C-16 | **Ny fra fase 2:** `reminder_create`-inkonsistens: validate tillader titel ≤500 tegn, execute kræver ≤160. Én grænse ét sted. | Åben. |
| C-17 | **Ny fra fase 2:** Registrér `AgentBuiltTools` som dynamiske specs fra PC'en, så løkken kan opdage dem gennem katalogopslag (i dag 0 model-nåbare). | Åben. |
| C-18 | **Ny fra fase 2 (SK-9-rest):** Trinvisningen findes nu to steder (`PhoneRouteProgress` i detaljen + `ChatAgentPlanCard` i chatten) som parallelle kopier med samme datakilde. Træk de fælles dele (trinrække, kvitteringsdetaljer, dokumentlinje) ud i delte interne typer, når der kan kompileres — vurderet for risikabelt uden compiler i denne runde. Kendt drift er rettet (dokumentlinje + overskrift "Kilde ·"); resten er bevidst og navngivet her. | Åben. |

## Tillidsopgaver (højeste prioritet)

| # | Opgave | Bevis |
|---|---|---|
| T-1 | Kald `ClaudeSharingBook.decision(forContact:)` i sendestien, så delingsregler faktisk håndhæves før noget sendes til en kontakt. | Funktionen har **0 kaldere** i baseline og efter fase 2 (app-laget må ikke gætte sig ind i sendestien). |
| T-2 | Gør `ClaudeChatReviewGateway` til standard-gateway i stedet for `ClaudeUnavailableApprovalGateway`, som i dag er standard og kun overskrives ét sted (`AgentPhoneChat.swift:420`). | Efterprøvet i baseline. |

## Hvad app-laget allerede har leveret, som motoren kan bygge på

- Værktøjsaktivitet i tråden på `AgentRecord.workTimeline` (ikke `stages`): plankort, godkendelseskort med nøglefelter, fejlkort med sikker "Prøv igen" — alle gates respekterer `aiShowTools` og de eksisterende coordinator-veje (`stop`, `approve`, `reject`, `continueStep`).
- Private noter pakket ind i almindelig chat via app-lagets sendevej med registrering i `turn.memorySources` — motoren behøver ikke ændres for dette.
- Ét tonevalg skrevet igennem til begge personlighedslagre med kod-først-atomaritet i app-laget.
- M0-testpakken (07) klar til C-10.
