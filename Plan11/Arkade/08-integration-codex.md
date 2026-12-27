# 08 · Integration — til Codex

Alt i denne fil er arbejde, der **ikke** kan eller skal gøres i
app-laget af Muse alene: det kræver motoren, backend'en, den pinnede
Delta-revision eller en produktbeslutning. Punkterne er sorteret efter,
hvad der blokerer mest først. Status for dem alle: **åbne**.

## 1. DS-BIOS/firmware-afklaring (+ evt. importvej) — højeste prioritet
- Spørgsmålet fra fase 1 (M2) er fortsat ubesvaret: kræver den pinnede
  MelonDSDeltaCore (Delta @ `8d768919`) bruger-BIOS/firmware for at
  starte `.nds`-spil, eller klarer den sig internt?
- I appen findes ingen BIOS-vej: intet bundlet, ingen import, ingen
  indstilling, ingen fejltekst — kun den generiske "Spillet kunne ikke
  starte."
- Bedes afklaret ved første build + DS-scenariet i `07-testlog.md` nr. 1.
- Hvis BIOS kræves: design en importvej efter appens egne regler
  (brugerens egen fil, import + slet samme sted, status på detaljesiden —
  jf. QoL 31 i `10`), ingen bundlet fil.

## 2. Bekræftelse af DeltaCore-API ved den pinnede revision — ved første build
Fase 2-koden bruger disse signaturer, verificeret mod DeltaCore- og
kerne-repoernes kilder på GitHub 2026-12-27, men **ikke** mod den
pinnede submodule-revision:
- `emulatorCore.rate` (hastighed 0,5×–3×)
- `EmulatorCore.activate(Cheat(code:type:))` — kaster ved ugyldig kode
- `EmulatorCore.deactivate(_:)` — kaldes **uden** `try` ud fra
  verifikationen af, at kun `activate` kaster. Skulle den pinnede
  revision kaste, er det ét ords rettelse ét sted (`toggleCheat` i
  `ArcadePlayer.swift`)
- `Cheat(code:type:)` og `CheatType(<rå type>)` med de rå værdier i
  `ArcadeCheatSupport` (GB/GBC: GameGenie/GameShark; GBA:
  ActionReplay/GameShark/CodeBreaker; NES: GameGenie6/GameGenie8;
  SNES: ActionReplay/GameGenie; N64: GameShark; DS: ActionReplay)
- `videoManager.snapshot()` (bevaret vej, bruges nu også til Fotos og
  Spørg Young YN)
Bed compile-udfaldet meldt tilbage pr. signatur, så dokumentationen kan
rettes fra "verificeret mod GitHub" til "bekræftet ved pinnet revision".

## 3. Kerneflags — rewind og memory-adgang (RetroAchievements-beslutning)
- Hvilke funktioner er de 10 pinnede frameworks bygget med?
  Konkret: (a) kan kernerne serialisere hurtigt nok til en
  tidslinje-rewind-ringbuffer, og (b) kan DeltaCore levere
  `read_memory`-adgang pr. kerne?
- (b) er forudsætningen for RetroAchievements (rcheevos, MIT — research
  i fase 1's `06-research-og-qol.md` §3). Uden verificeret RAM-adgang
  tages beslutningen ikke; med den tages den som separat beslutning
  (softcore-først, hardcore slået fra under udvikling).

## 4. Arkade-værktøj i AssistantToolCatalog (hovedchatten)
- Rundens assistent bor **i** Arkaden på den lokale model. Hvis Young YN
  skal kunne bruges fra hovedchatten ("start mit seneste spil", "vis
  mine SNES-favoritter"), kræver det et værktøj i motorens kaldflade:
  fx `open_arcade` / `list_games` i `App/AssistantToolCatalog.swift`.
- Fase 1 konstaterede, at der i baseline hverken findes et arkade-værktøj
  eller en arkade-intent i `AgentChatIntent`/`AgentChatActions`.

## 5. Ekstern spildatabase til automatisk genre/serie
- Automatisk genre/serie kræver opslag (titel/produktkode → metadata) i
  en ekstern tjeneste — en backend-/tjenestebeslutning. Nøglen findes
  allerede: `headerIdentity.productCode` (GB/GBA/DS; NES/SNES/N64 har
  ingen header-titel at slå op på).
- Indtil da: ingen genre-gæt fra modellen (samme "opfind ikke"-regel som
  i assistentarket), og dansk søgning kan kun matche konsol/favorit/
  titelord — ikke faktisk genre.

## 6. Løbende highlight-detektion under spil
- I dag: manuel ReplayKit-knap (15 sek.) + AI-highlight-forslag på klip
  i Klip-området. Ægte detektion **mens man spiller** (lydtoppe/
  billedændringer → automatiske bogmærker) kræver løbende analyse af
  emulatorens billede/lyd og rører Delta-integration og ydelse.
  Idéen er beskrevet som A3 i fase 1's research; den er en prototype,
  ikke et app-lags-punkt.

## 7. FADED-omslag via HomeView-navigation
- "Skab omslag i Billedstudiet" fra spildetaljen blev bevidst ikke
  bygget: `ArcadeView` får kun `onBack: goBack` fra `HomeView.swift`;
  der findes ingen tvær-navigation Arkade → Billedstudiet.
- En ren vej kræver en ændring i `HomeView.swift` (space-vælger/
  callback ind i `ArcadeView`). Når den findes, er knappen i detaljen
  en lille tilføjelse i `ArcadeView.swift` efter samme mønster som
  omslagsvalget fra Fotos.

## 8. Hold button — kun hvis et API verificeres
- Ikke bygget i fase 2: intet verificeret offentligt DeltaCore-API.
- Hvis den pinnede revision (eller en senere Delta-version) dokumenterer
  et hold-API, er UI-pladsen klar: et punkt i spilmenuen ved siden af
  hastighed/snydekoder. Indtil da: ingen gæt-API'er i koden.

## 9. Tidslinje-rewind-prototype (GB/GBA først)
- Fase 1-idé A4: kontinuerlig ringbuffer af save states (fx hvert
  10. sek., kun seneste 2 min.) med scrub-bar i pausemenuen.
- Prototype på GB/GBA først (mindste states, Gambatte/VBA-M), med ærlig
  stopklods pr. kerne, før DS/N64 overvejes. Afhænger af pkt. 3(a).

## Hvad Codex IKKE skal gøre ved denne levering
- Ikke ændre lagerformaterne: `library.json` (kun bagudkompatible
  felter), `slots.json`, `cheats.json`, filnavnene `game.<ext>`,
  `resume.state`, `checkpoint.state`, `slot-*.state`, `*-backup-N.state`,
  `*-thumbnail.json` er nu brugerdata på linje med fase 1's
  bevaringsliste (`01-kortlaegning.md`).
- Ikke markere noget som enhedstestet på baggrund af denne
  dokumentation — testen står i `07-testlog.md` og er ikke kørt.
