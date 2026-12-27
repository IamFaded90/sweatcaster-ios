# 03 · Fejl og mangler — status efter Fase 2

**Markeringer:** LØST (implementeret, statisk kontrolleret) ·
DELVIST LØST · ÅBEN (ikke bygget) · UBEVIST (kan ikke afgøres fra koden).
Intet i denne runde er funktionstestet; "løst" betyder, at koden er
skrevet og gennemlæst, ikke at adfærden er bekræftet på enhed.

## Fase 1-fund fra Delta-tjekket (02-delta-tjek.md, M1–M9)

| # | Fund | Status efter Fase 2 |
|---|---|---|
| M1 | Delta-kilderne er ikke i repoet; uden `prepare_arcade.py` kan projektet ikke bygges/valideres, og kerneadfærd kan ikke efterprøves i kopien | **ÅBEN (proces)** — uændret. Det er også grunden til, at denne levering kun er statisk kontrolleret |
| M2 | DS-BIOS/firmware: ingen vej i appen (intet bundlet, ingen import, ingen indstilling, ingen fejltekst). Hvis den pinnede MelonDSDeltaCore kræver BIOS, starter DS-spil ikke | **UBEVIST/ÅBEN** — ikke håndteret i denne runde. Gået til Codex (`08`). Største ubekræftede punkt |
| M3 | Ingen controller-skins i appen (ingen `.deltaskin`, intet valg) | **ÅBEN** — ikke bygget |
| M4 | Controllerprofil når kun eksterne controllere og kun A/B | **DELVIST LØST** — profilerne er nu samlet på indstillingssiden for alle 7 konsoller, men rækkevidden er den samme: kun eksterne controllere, kun A/B. Teksten i UI siger det fortsat ærligt |
| M5 | Svag importvalidering for GBA/SNES/DS/GB (kun størrelse + endelse; fejl opdages først ved start) | **ÅBEN** — import er urørt i denne runde |
| M6 | Ingen kerneindstillinger når kernen (fast forward, rewind, cheats m.m. ikke eksponeret) | **DELVIST LØST** — hastighed (`rate`) og snydekoder er nu eksponeret i spilmenuen via verificeret DeltaCore-API. Rewind og hold button er ikke (se nedenfor). Skins/core-options fortsat ikke |
| M7 | ROMsGames-browseren er ubekræftet ende-til-ende | **ÅBEN/UBEVIST** — browseren er urørt |
| M8 | Enkelt-save-model: kun resume + ét checkpoint, ingen navngivne slots, ingen eksport | **LØST (slots-delen)** — navngivne pladser med miniaturer, lås, backups og promote er bygget. **Eksport/deling af saves er fortsat åben** (QoL 10) |
| M9 | Ingen døde kerner fundet (positivt) | Uændret positivt |

## Fase 1-fund fra kortlægningen (§1.6, §1.8, §2, §5)

| Fund | Status efter Fase 2 |
|---|---|
| Ingen spilletid eller sessionshistorik — kun `lastPlayed`-dato | **LØST (spilletid)** — `playedSeconds` måles som aktiv emuleringstid og vises på kort/detalje/indstillinger. **Sessionshistorik findes fortsat ikke**, og historik fra før runden findes ikke og er ikke opfundet: gamle spil starter på 0 |
| Ingen samlet indstillingsside (score 38) | **LØST** — `ArcadeSettingsView` samler profiler, biblioteksinfo, favoritfilter og licenser. Forsidens profilkort bevaret |
| Checkpoint kunne ikke vælges fra detaljen; kun 2 pladser i listen | **LØST** — detaljen har "Mine pladser" + checkpoint-backups med gendan, og pladser kan gøres til fortsæt-position herfra; øvrige pladser indlæses i spilmenuen |
| Ingen screenshot-knap til brugeren (kun interne save-miniaturer) | **LØST** — "Gem skærmbillede i Fotos" i spilmenuen (addOnly; succes meldes først efter `performChanges`) |
| Ingen fast forward / hastighed i FadedAI-laget | **LØST** — 0,5×–3× via `emulatorCore.rate` |
| Ingen snydekoder | **LØST** — pr.-spil-koder med kernens egne typer, live til/fra i menuen |
| Ingen haptik i Arkaden | **ÅBEN** — ikke bygget |
| Ingen skærmfiltre/retroeffekter i FadedAI-laget | **ÅBEN** — ikke bygget |
| Orientering ikke styret af FadedAI | **ÅBEN** — uændret; afgøres fortsat af Delta + `Info.plist` |
| Ingen AirPlay/ekstern skærm, ingen multiplayer (kun spiller 1) | **ÅBEN** — ikke bygget |
| Ingen præstationer/statistik | **DELVIST** — spilletidsstatistik findes nu; præstationer (RetroAchievements) er en separat beslutning, se nedenfor |
| Header-identitet tom for NES/SNES/N64 | **ÅBEN** — uændret (Delta-/header-begrænsning fra fase 1) |
| `ArcadeLibrary.peekImport(_:)` uden kalder (død bro) | **ÅBEN** — ikke ryddet op i denne runde; broen er ikke brugt af det nye kode |
| Film-fanen i TabView er en tom pladsholder | **ÅBEN** — uden for Arkade-rundens filer; ikke rørt |

## Bevidst IKKE bygget i denne runde — med grund

| Punkt | Grund | Videre vej |
|---|---|---|
| **FADED-omslag-knap** i detaljen ("Skab omslag i Billedstudiet") | Der findes **ingen eksisterende tvær-navigation** Arkade → Billedstudiet: `ArcadeView` konstrueres i `HomeView.swift` kun med `onBack: goBack` — ingen space-vælger, environment eller callback ind. En ren vej kræver ændring i `HomeView.swift`, uden for rundens filer. Ingen falsk knap er sat ind | Codex/fremtid (`08`) |
| **Hold button** | Intet verificeret offentligt DeltaCore-API fundet. Opgaven forbød gæt på DeltaCore-API'er | Bygges kun, hvis et API verificeres (`08`) |
| **Tidslinje-rewind** + **løbende highlight-detektion** | Kræver kerne-serialisering i ringbuffer hhv. løbende analyse af emulatorens billede/lyd — rører Delta-integration og ydelse, ikke rent app-lag | Prototyper/Codex (`08`), jf. fase 1-idé A4 og `05-ai-i-arkaden.md` idé 7 |
| **RetroAchievements** | Separat beslutning. Kræver verificeret RAM-adgang (`read_memory`) i de pinnede kerner, hvilket ikke er bekræftet; forkert integration kan give fejlagtige unlocks | Beslutning + kerneafklaring hos Codex (`08`); research i fase 1's `06-research-og-qol.md` §3 |
| **Slow-motion som selvstændigt punkt** | Dækket delvist af hastighedsmenuens 0,5×. Markeres ikke som separat løst feature | — |

## Kendte begrænsninger i det byggede (ærligt)

Disse er ikke fejlrettelser, der mangler — de er dokumenterede egenskaber
ved leveringen, uddybet i `11-selvkitik.md`:

1. **Spilletidsuret genstarter ikke automatisk** efter baggrund → forgrund;
   emuleringens genoptagelse ejes af Delta. Spilletid kan derfor
   **underdrives** efter et baggrundsskift.
2. **Sessioner/resttid under 5 sekunder afleveres ikke** til
   `playedSeconds` (flush-grænsen i spilleren).
3. **Lås på pladser håndhæves i spilmenuen**, men er kun vejledende i
   detaljevisningen: lageret (`ArcadeStorage`) blokerer ikke sletning
   eller overskrivning af en låst plads — et dokumenteret valg i
   dataholdets kontrakt.
4. **DeltaCore-signaturer er verificeret mod GitHub-kilderne 2026-12-27**,
   men den pinnede revision (Delta @ `8d768919`) bekræftes først ved build.
   Særligt: `deactivate(_:)` kaldes uden `try` ud fra verifikationen af,
   at kun `activate(_:)` kaster.
5. **DS-BIOS er ubevist** (M2) — DS-rækken i kompatibilitetsmatrixen
   (`06`) bærer derfor UBEVIST på start, uanset at resten af DS-funktionerne
   går gennem samme fælleslag som de øvrige konsoller.
