# Plan 11 · Runde 06 — Arkade: Leverancedokumentation (Fase 2)

**Resumé:** Runde 2 af Arkade-runden. Fase 1 kortlagde Arkaden statisk
(baseline `07fbee5`) og lagde en plan i 8 punkter. Fase 2 har implementeret
hovedparten af planen i fire filer — `App/ArcadeCatalog.swift`,
`App/ArcadeLibrary.swift`, `App/ArcadePlayer.swift`, `App/ArcadeView.swift` —
fordelt på tre hold (data, spiller, UI) og samlet af koordinatoren.

Leveret i denne runde: en samlet Arkade-indstillingsside, navngivne
gemmepladser med miniaturer, lås og roterende backups (3) plus gendannelse
og "Brug som fortsæt-position", hastighed og snydekoder i spilmenuen via
verificerede DeltaCore-API'er, snydekoder pr. spil, målt spilletid pr. spil
(kun aktiv emuleringstid), skærmbillede-knap til Fotos, et designløft med
konsol-accentfarver i Dark, samt to AI-indgange: assistentarket i Arkaden
og "Spørg Young YN" i spilmenuen (kun pause-stillbillede, aldrig live).

Bevidst IKKE bygget: FADED-omslag-knap (kræver `HomeView`-ændring),
hold button (intet verificeret offentligt DeltaCore-API), tidslinje-rewind
og løbende highlight-detektion (prototyper/Codex), RetroAchievements
(separat beslutning). Se `03-fejl-og-mangler.md` og `08-integration-codex.md`.

## Status — ærligt

| Markering | Betydning i denne levering |
|---|---|
| **Implementeret** | Koden er skrevet og ligger i de fire filer på grenen |
| **Statisk kontrolleret** | Parentes-/klammebalance + diff-gennemlæsning på tværs af de tre hold + koordinator. **Det er det eneste tjek, der er kørt.** |
| **Funktionstestet** | **Intet.** Der er ingen Swift-compiler på maskinen, intet er kompileret, og intet er kørt på en iPhone. 0 tests kørt — se `07-testlog.md` |
| **Mangler** | Markeret pr. punkt i `03-fejl-og-mangler.md` |

DeltaCore-signaturerne (`emulatorCore.rate`, `activate`/`deactivate`,
`Cheat(code:type:)`, `CheatType`) er verificeret mod DeltaCore- og
kerne-repoernes kilder på GitHub 2026-12-27, men den **pinnede**
submodule-revision i Delta @ `8d768919` bekræftes først ved Codex' build.
DS-BIOS/firmware-spørgsmålet er fortsat **ubevist** (Codex, se `08`).

## Gren og base

- **Gren:** `muse/arkade`
- **Base:** `07fbee5`
- **Endelig commit (kode + dokumentation):** 774a1502b5a7ed88bf2540b909952da4cddf1074

## Filoversigt

| Fil | Indhold |
|---|---|
| `01-kortlaegning.md` | Hvad Arkaden var før runden (fase 1), og hvad der findes nu — side for side |
| `02-designanalyse.md` | Designløftet mod Dark-facit og skitserne; hvad der er bevaret, og hvad der bevidst ikke er tilføjet |
| `03-fejl-og-mangler.md` | Fase 1-fund (M1–M9 m.fl.) med status efter runden + det, der bevidst ikke er bygget |
| `04-visuelle-sammenligninger.md` | Fase 1-skitserne vs. det byggede — pr. skitse: som tegnet / afvigelse |
| `05-implementerede-forbedringer.md` | De 8 leverede punkter i detaljer, med status pr. punkt |
| `06-kompatibilitetsmatrix.md` | Konsol × kerne × funktioner, med ærlig status pr. celle + licensnote |
| `07-testlog.md` | 0 tests kørt + 16 konkrete iPhone-scenarier til første enhedstest |
| `08-integration-codex.md` | Alt, der kræver Codex: DS-BIOS, pinnet API-bekræftelse, kerneflags, værktøjer, prototyper |
| `09-kvalitetsvurdering.md` | Scores FØR → EFTER pr. side med begrundelse og ærlig afstand til 95 |
| `10-qol-og-research.md` | Fase 1's research/QoL: hvilke punkter runden lukkede, og hvilke der står åbne |
| `11-selvkitik.md` | Selvkitik: den rettede snydekode-fejl, gendannelsesrækkefølgen, kendte begrænsninger, metoden |

## Kilder til denne dokumentation

- Fase 1 (i leveringsmappen): `00-sammendrag-og-plan.md`,
  `01-kortlægning.md`, `02-delta-tjek.md`, `05-ai-i-arkaden.md`,
  `06-research-og-qol.md`, skitser i `04-foer-efter/`.
- Fase 2: `stage2/data/CHANGES.md` + `data-diff.txt`,
  `stage2/player/CHANGES.md`, `stage2/ui/CHANGES.md`.
- Koden på vej til grenen: `stage2/push/App/ArcadeCatalog.swift`,
  `ArcadeLibrary.swift`, `ArcadePlayer.swift`, `ArcadeView.swift`
  (identiske med holdenes staging-kopier — verificeret med `diff`).
