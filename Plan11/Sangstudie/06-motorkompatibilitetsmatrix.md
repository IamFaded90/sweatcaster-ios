# 06 — Motorkompatibilitetsmatrix

Kun det, koden beviser. "Ikke understøttet" betyder: motoren/koden eksponerer
det ikke — og UI lover det derfor ikke. Der findes **ingen** Suno/Udio- eller
anden cloud-generering i repoet.

## Motorerne

| Motor | Hvor | Bevist adfærd |
|---|---|---|
| ACE-Step 1.5 Turbo — lokal Swift-port | iPhone (OfflineSongRuntime) | Varighed 10–180 s; sprog da/en ud af 51 mulige; instrumental ja; reference = klangfarve via 3×10-sek.-udsnit + cover via `remixAudio`; 8 trin fast; seed tilfældig og gemmes ikke; WAV 48 kHz, Q8; model-download 9,7 GB. |
| ACE-Step 1.5 — PC-API | Brugerens PC (backend `song_engine.py`) | Hovedruten. Varighed 10–180 s; da/en; instrumental ja; src/reference understøttet; seed sendes ikke. |
| WanGP-profil: ACE-Step 1.5 Turbo 2B | PC via WanGP/`wgp.py` | **Fast 30 s** — sprog og længde ignoreres af profilen. Vises med profilnavn via `SongEngineLabel.pcProfile`. |
| ACE Music V1 Flash | PC via `audio.cpp` (GGUF Q4) | **Fast 30 s.** |
| Demucs / BS-Roformer | PC (`song_stem_worker.py`) + telefonens vokal-remix | **Kun vokaladskillelse** til remix/bevaret vokal — ikke en genereringsmotor. |

## Parameter × motor

| Parameter | ACE-Step 1.5 · iPhone | ACE-Step 1.5 · PC-API | WanGP Turbo 2B | ACE Music V1 Flash |
|---|---|---|---|---|
| Varighed | 10–180 s | 10–180 s | Fast 30 s | Fast 30 s |
| BPM | Via metadatalinje i prompten (valideret 40–240) — ikke et motorfelt | Via metadatalinje i prompten (valideret 40–240) — ikke et motorfelt | Ikke understøttet som felt | Ikke understøttet som felt |
| Toneart / taktart | Via metadatalinje i prompten | Via metadatalinje i prompten | Ikke understøttet som felt | Ikke understøttet som felt |
| Sprog | da/en (ud af 51 mulige) | da/en | Ignoreres | Ikke bevist i koden |
| Instrumental | Ja | Ja | Ikke særskilt bevist | Ikke særskilt bevist |
| Vokal | Genereret sangstemme; klonet stemme kun som klangfarve-reference | Genereret sangstemme; src/reference | Profilafhængig, ikke særskilt bevist | Ikke særskilt bevist |
| Kreativitet (coverStrength) | 0,25–1,0 = **andelen af de 8 trin med cover-guide** — ikke en mix-balance | Samme kontrakt via reference/cover | Ikke understøttet | Ikke understøttet |
| Trin (steps) | 8, fast | Ikke eksponeret i app-payload | Ikke eksponeret | Ikke eksponeret |
| Seed | Tilfældig, gemmes ikke — **ikke understøttet som valg** | Sendes ikke — **ikke understøttet som valg** | Ikke understøttet | Ikke understøttet |
| Format / kvalitet | WAV 48 kHz, Q8 | Backendens output; ingen kvalitetsvælger i appen | Profilens output | GGUF Q4-model; ingen kvalitetsvælger i appen |
| Versioner (1–4) | **Kun én sang pr. kald** (begrænsning) | Ja — `submitPCSongVersions`, sekventielt | Via PC-jobflow, ikke særskilt bevist | Via PC-jobflow, ikke særskilt bevist |
| Reference | Ja — klangfarve via 3×10-sek.-udsnit; cover via `remixAudio` | Ja — src/reference | Ikke særskilt bevist | Ikke særskilt bevist |
| Status | Bygget i appen (telefonruten) | Bygget i appen (hovedruten) | Eksisterende PC-profiler, kun navngivet/stemplet i denne runde | Eksisterende PC-profil, kun navngivet/stemplet i denne runde |

## Tværgående fakta

- **Titlen når aldrig motoren** — den er kun job-metadata.
- **Motorstempel:** nye job får `engineLabel` ved oprettelse med kodens egne
  navne: "ACE-Step 1.5 · iPhone", "PC · ACE-Step" og WanGP-/Flash-profilnavnene
  fra `SongEngineLabel.pcProfile(model:)`. Gamle job har `nil` og vises som
  "Ukendt motor".
- **BPM/toneart/taktart/vokalstil er prompt-metadata, ikke motorfelter.**
  Den ærlige vej til ægte motorfelter er en Codex-opgave (se `08`).
- **Brugerens egen stemme som sangstemme** (ægte klon) understøttes ikke af
  nogen motor i repoet i dag. Den byggede `reference.wav`-vej giver
  klangfarve-reference; ægte konvertering er RVC-forslaget i `08`/`10`.
