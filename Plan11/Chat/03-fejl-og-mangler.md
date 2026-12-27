# Plan 11 · Chat — 03 Fejl og mangler

Baseline: 07fbee5 (`codex/fadedai-dark-chat-review`). Alt er statisk efterprøvet i kode; intet er enhedstestet. Status pr. punkt: **Rettet i denne runde** / **Codex-opgave** (se 08) / **Åben**.

## Kritiske huller ved rundens start

| # | Fund | Status |
|---|---|---|
| F-1 | Enkelte samtaler kunne ikke slettes eller omdøbes i historikken — kun hele arkivet kunne ryddes. Brød repoets egen slette-regel. | **Rettet** (Hold A; slettevejen efterfølgende hærdet, se F-8) |
| F-2 | "Redigér" på en besked lagde kun teksten i kladden — historikken blev ikke afkortet, og der blev ikke sendt igen. "Regenerér" fandtes ikke som ægte handling. | **Rettet** (Hold A: `performTurnEdit` afkorter + sender igen; regenerér kører samme model/kilde og lægger nyt svar som ny tur) |
| F-3 | Delingsregler håndhæves ikke i sendestien: `ClaudeSharingBook.decision(forContact:)` har **0 kaldere**. | **Codex-opgave T-1** (motor/sendesti) |
| F-4 | Godkendelses-gateway er ikke standard: standard er `ClaudeUnavailableApprovalGateway`; den rigtige `ClaudeChatReviewGateway` sættes kun ét sted (`AgentPhoneChat.swift:420`). | **Codex-opgave T-2** |
| F-5 | FEJL-1/FEJL-2 bekræftet i aktuel kode: plan-fritekst (`completionCheck`) kan via `planGoal` deaktivere lokale færdig-tjek — en modelskrevet tekst kan altså svække bevisportene. | **Codex-opgave C-3** |
| F-6 | Tre samtaleflader (ChatView, AgentPhoneChat fra 19 kaldesteder, OfflineStudioChat) og tre værktøjssystemer (33 + 20 + 3 navne, `calendar` er et fantomnavn). | Delvist: app-laget samlet hvor muligt (Hold C); **0 af 19 kaldesteder konverteret — med bevis** (ChatView har ingen bot-parameter/entry-request til forvalgt bot; historikmodellerne er forskellige). Konvertering er **Codex-opgave C-14** med alle 19 steder listet i 08 |

## Motor-/datafejl og inkonsistenser (fra 01b/01d)

| # | Fund | Status |
|---|---|---|
| F-7 | `reminder_create`: validate tillader titel ≤500 tegn, execute kræver ≤160 — samme kald kan bestå validering og fejle i udførelse. | **Codex-opgave** (én grænse, i 08) |
| F-8 | Sletning af samtale (første version i denne runde) ryddede kun arkiv + åbne pladser + kladder under den aktive storageKey; samtalen kunne genopstå fra en anden gemt plads eller en scoped kladde. Fundet af rundens egen selvkritik (SK-1/SK-2/SK-13) og rettet før push: `ChatArchive.removeFromSlots` + oprydning under alle ejer-/storageKey-varianter + ærlig fejlmelding i stedet for falsk succes. | **Rettet** (selvkritik) |
| F-9 | PC-status har intet tidsstempel nogen steder: LiveAPI er stateless, health-resultater kasseres, kun booleans gemmes. "Sidst set"-alder kan ikke vises ærligt uden et nyt felt. | **Ikke bygget bevidst** — præcis spec til Codex (`lastSuccessfulPCCheck: Date?`) i 08 |
| F-10 | Live Activity/ContentState har intet maskot-tilstandsfelt; maskottens sovende-tilstand kan ikke nå Dynamic Island. `.offline → .sovende` har kun én forbruger (en note i SettingsOverview). | **Codex-opgave** (ContentState-felt) i 08 |
| F-11 | `AgentToolSpec` har intet typet parameterskema; MCP-laget er en in-process omvej pr. kald med nyt klientobjekt hver gang; kun ét værktøjskald pr. modeltur; ingen struktureret `ToolError`-kontrakt til modellen. | **Codex-opgaver C-1/C-8/C-11** |
| F-12 | Kataloget indsnævres deterministisk 33 → 27 → typisk 19–23 før modellen spørges; hardkodede ruter sætter `pending` direkte (fx seedet `web_search` ved vejr med sted = 0 valgfrihed i første kald). "Lav en sang" når aldrig løkken (0 værktøjer). Intet værktøj kan åbne et spil. | **Codex-opgaver C-2/C-12** + handoff-beslutning i 08 |
| F-13 | Brugerbyggede `AgentBuiltTools`: 0 model-nåbare (kun PC-runtime + UI). | **Codex-opgave** (registrér som dynamiske specs) i 08 |
| F-14 | `AgentInternetRead` falder tavst fra PC til iPhone — brugeren ser ikke, at kilden skiftede. | **Codex-opgave C-6** |
| F-15 | To modelroutere (`ModelRouter` + `PhoneSpecialistRouter`) og to intent-systemer træffer overlappende beslutninger uden fælles journal. | **Codex-opgave C-5** |

## Mindre fund fra selvkritikken (alle rettet før push, detaljer i 11-selvkitik)

- SK-3: virkningsløs `removeAll`-filterlinje i `performTurnEdit`.
- SK-4: redigér-arket lukkede også ved afvist redigering → rettet tekst gik tabt; nu Bool-retur + tegntæller (maks 2.000).
- SK-5: private noter blev pakket ind også ved vejrafklaring (`clarifyWeather`) — porten manglede det fradrag, de andre porte har.
- SK-6: AgentPhoneChat-menuen kaldte kladde-vejen "Redigér besked"; omdøbt til "Brug som kladde".
- SK-7: tone-gennemskrivning var ikke atomisk, og fejltekster påstod det modsatte; nu kodes begge lagre før nogen skrivning, og delvis fejl meldes ærligt som advarsel.
- SK-8: de nye opgavekort ignorerede indstillingen "Vis værktøjsaktivitet"; plankortet gates nu på `aiShowTools`.
- SK-9: plankortet er en parallel kopi af detaljens trinvisning med begyndende drift — dokumentlinje + overskrift rettet til detaljens ordlyd; fuld udtrækning til fælles typer er en navngiven rest (kræver compiler at gøre sikkert).
- SK-10: kommentarer overlovede "sovende-kobling" til Dynamic Island; rettet til den ærlige rækkevidde (kun tekst + zzz-ikon i appen).
- SK-11/SK-12/SK-14/SK-15: starttilstand på udfoldning, død swipe-blok, manglende `ownerNeedsSelection`-port på Regenerér, ubrugte palette-erklæringer.

## Bevidst ikke bygget i denne runde

- PC "sidst set" (F-9) — feltet findes ikke; ingen opfundne tider.
- Live Activity-maskot (F-10) — ingen tilstandskanal.
- Forløbet tid på opgavekort — intet varighedsfelt findes (`AgentReceipt` har kun `receivedAtMilliseconds`); felterne er Codex-opgaver (08, C-11).
- Resultat-/målevisning for M0 i appen — journaldata rummer ikke de nødvendige målefelter endnu; M0 leveres som testpakke-dokument (07) + Codex-opgave C-10.
