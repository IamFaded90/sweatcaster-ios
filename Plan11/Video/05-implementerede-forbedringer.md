# 05 — Implementerede forbedringer (Runde 05, hold V1/V2)

Status for alle punkter: **implementeret — statisk kontrolleret, ikke kompileret/enhedstestet**.
Intet er verificeret på en fysisk iPhone eller PC.
Verificeret mod grenen `muse/video` af koordinatoren i det endelige
selvkritik-gennemsyn (se 11-selvkitik.md, endeligt afsnit).

Commits på `muse/video` oven på base `07fbee5`:
- Punkterne 1–4 (V1): `7abd629f9272579b6f8c91d52f99303cddb64cae`
- Punkterne 5–8 (V2): `644fb0846e3fa8a6da9306fd68e6825d05c5dcff`
- Dokumentation 01–11 + README: `03d6961776f36620cb9ba7f8af8c10868e95ae8b`
- Selvkritik-rettelser + disse doc-opdateringer: HEAD-committen oven på
  `644fb08` med beskeden »Plan 11 Runde 05: selvkritik-rettelser — kamera-sætningsform, ærlig ShareLink-tekst, endelig dokumentation«.

| # | Forbedring | Hvad det løser (jf. 03) |
|---|---|---|
| 1 | Kamera-presets som prompt-chips på generering | Del af #12 — kamera bliver et valg i stedet for hårdkodet; formuleret som positiv prompttekst (Runway-mønster, se 10) | — `7abd629`
| 2 | Seed vist på iPhone-resultat | Del af #12 — resultatet bliver reproducerbart/dokumenterbart, selv om seed endnu ikke kan indtastes | — `7abd629`
| 3 | Færdig-notifikationer koblet på `JobNotifications` | #3 — generering bruger nu samme notifikationsvej som klipsporet | — `7abd629`
| 4 | Ærlig V0-underteksttekst | #11 — toggle lover ikke længere en funktion, der ikke findes | — `7abd629`
| 5 | Veo med i "Gemte videoer" | Del af #6 — cloud-resultater lander samme sted som de øvrige gemte | — `644fb08`
| 6 | Favoritter til gemte videoer | #14 (delvist) — markering findes nu; duplikering mangler stadig | — `644fb08`
| 7 | Reel "Gem i Fotos" for video | #15 + #18 — gemmer nu i Fotos, ikke kun app-intern mappe | — `644fb08`
| 8 | Ærlige del/gem-tekster | #17 + #18 — labels siger nu, hvad der faktisk sker | — `644fb08`; tre resterende »Gem eller del video«-ShareLinks rettet til »Del video« i selvkritik-committen

## Bevidst IKKE i denne runde (går til Codex, se 08)

PC cancel-endpoint, storyboard, Lumi-continue-kalder, editor-transskription via
lokal Whisper, montage-overgange + split ved playhead, autosave i editor,
ægte projektbibliotek, format-/opløsningsvælger, dansk→engelsk promptoversættelse.
