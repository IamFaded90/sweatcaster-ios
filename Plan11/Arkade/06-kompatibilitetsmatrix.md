# 06 · Kompatibilitetsmatrix — konsol × kerne × funktioner

**Sådan læses status:** OK = vejen findes i koden og går gennem det
dokumenterede fælleslag · **Statisk** = ny kode i denne runde, kun statisk
kontrolleret, ikke kompileret/enhedstestet · **UBEVIST** = kan ikke
afgøres fra koden · — = findes ikke.

**Vigtig fællesnote:** Hastighed (`emulatorCore.rate`) og snydekoder
(`activate`/`deactivate` med `Cheat(code:type:)`) går gennem
**DeltaCore-fælleslaget**, ikke gennem kerne-specifik kode i FadedAI.
Det er derfor, de kan tilbydes ens på tværs af konsoller — og derfor de
står og falder med den samme ene bekræftelse: at den **pinnede**
DeltaCore-revision (Delta @ `8d768919`) har de signaturer, der er
verificeret mod GitHub-kilderne 2026-12-27. Det bekræftes først ved
Codex' build (`08`). Save states, navngivne pladser og backups er
FadedAIs eget lag oven på DeltaCore `SaveState`-filen og er derfor
konsol-uafhængige i app-koden.

## Matrix

| Konsol (system) | Kerne | Save states (resume/checkpoint) | Navngivne pladser | Backups (3, roterende) | Hastighed / rate | Snydekodetyper | Batteri-gem | Highlights (15 sek.) |
|---|---|---|---|---|---|---|---|---|---|
| Game Boy (.gb) | Gambatte (GBCDeltaCore) | OK (bevaret) | Statisk | Statisk | Statisk — via DeltaCore | GameGenie, GameShark | OK — `emulatorCore.save()` ved luk/baggrund/checkpoint; filen ejes af DeltaCore | OK (bevaret) |
| Game Boy Color (.gbc) | Gambatte (GBCDeltaCore) — samme kerne som GB, adskilt kun af filendelsen | OK (bevaret) | Statisk | Statisk | Statisk — via DeltaCore | GameGenie, GameShark | OK — som GB | OK (bevaret) |
| Game Boy Advance (.gba) | VisualBoyAdvance-M (GBADeltaCore) | OK (bevaret) | Statisk | Statisk | Statisk — via DeltaCore | ActionReplay, GameShark, CodeBreaker | OK — som GB | OK (bevaret) |
| NES (.nes) | Nestopia (NESDeltaCore) | OK (bevaret) | Statisk | Statisk | Statisk — via DeltaCore | GameGenie6, GameGenie8 | OK — som GB | OK (bevaret) |
| Super Nintendo (.sfc/.smc) | Snes9x (SNESDeltaCore) | OK (bevaret) | Statisk | Statisk | Statisk — via DeltaCore | ActionReplay, GameGenie | OK — som GB | OK (bevaret) |
| Nintendo 64 (.z64/.n64/.v64) | Mupen64Plus + GLideN64 (N64DeltaCore, `_Video`, `_RSP`) | OK (bevaret) | Statisk | Statisk | Statisk — via DeltaCore | GameShark | OK — som GB | OK (bevaret) |
| Nintendo DS (.nds) | melonDS (MelonDSDeltaCore) | OK (bevaret) | Statisk | Statisk | Statisk — via DeltaCore | ActionReplay | OK — som GB | OK (bevaret) |

## Særlige celler — ærligt

- **DS-start / BIOS: UBEVIST på alle funktioner.** Tabellen siger, at
  app-lagets veje findes for DS som for de øvrige. Men om den pinnede
  MelonDSDeltaCore kræver bruger-BIOS/firmware, kan ikke afgøres fra
  app-koden (fase 1, M2): der er intet bundlet, ingen importvej og ingen
  fejltekst. Hvis BIOS kræves, starter DS-spil ikke, uanset matrixens
  øvrige celler. Afklaring er Codex' første Arkade-opgave (`08`).
- **Snydekodetyper** er verificeret mod kernenes egne Types-filer
  2026-12-27 (se `05`, pkt. 5). Om en konkret kode accepteres, afgør
  kernen ved `activate` — en ugyldig kode afvises med fejl i menuen og
  persisteres ikke som aktiv.
- **Hastighed** ændrer også lydens tonehøjde — det står i menuen, og det
  gælder alle konsoller ens, fordi det er DeltaCore-`rate`, ikke
  kerne-specifikke ure.
- **Batteri-gem:** FadedAI kalder kun `emulatorCore?.save()`; selve
  batterifilens navn/format fastlægges af DeltaCore og kunne ikke
  bekræftes i fase 1 og er ikke ændret af denne runde.
- **Highlights** er ReplayKit på app-niveau (kun app-lyd, ingen mikrofon)
  og derfor konsol-uafhængig; funktionen er urørt i denne runde.
- **Ikke i matrixen, fordi det ikke findes:** rewind, hold button,
  RetroAchievements, skærmfiltre, multiplayer, AirPlay — se `03`.

## Kerneflags — ubekræftede

Hvilke funktioner de pinnede kerner er **bygget med** (fx rewind-
serialisering, RAM-adgang til evt. RetroAchievements), kan ikke ses fra
app-koden og er ikke bekræftet i denne runde. Det er en Codex-afklaring
(`08`), ikke en matrix-celle, der må gættes grøn.

## Licensnote (kort, fra fase 1)

Delta/DeltaCore er **AGPLv3**; kernerne har egne vilkår oveni (bl.a.
Snes9x ikke-kommerciel, melonDS GPLv3, Gambatte/VBA-M/Nestopia GPL).
Den fulde tabel og research står i fase 1's `06-research-og-qol.md` §1.
Nuværende brug er dokumenteret i appen som **personlig brug**; lukket
distribution kræver licensrådgivning først. Denne runde ændrer intet ved
licensbilledet: ingen nye afhængigheder er tilføjet, og ingen spil, BIOS
eller katalog-artwork bundles.
