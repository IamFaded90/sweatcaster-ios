# 05 — Implementerede forbedringer (Runde 05, hold V1/V2)

Status for alle punkter: **under implementering / statisk kontrolleret**.
Intet er enhedstestet, og intet er verificeret på en fysisk iPhone.
Endelig status verificeres mod grenen `muse/video` af koordinatoren.

| # | Forbedring | Hvad det løser (jf. 03) |
|---|---|---|
| 1 | Kamera-presets som prompt-chips på generering | Del af #12 — kamera bliver et valg i stedet for hårdkodet; formuleret som positiv prompttekst (Runway-mønster, se 10) |
| 2 | Seed vist på iPhone-resultat | Del af #12 — resultatet bliver reproducerbart/dokumenterbart, selv om seed endnu ikke kan indtastes |
| 3 | Færdig-notifikationer koblet på `JobNotifications` | #3 — generering bruger nu samme notifikationsvej som klipsporet |
| 4 | Ærlig V0-underteksttekst | #11 — toggle lover ikke længere en funktion, der ikke findes |
| 5 | Veo med i "Gemte videoer" | Del af #6 — cloud-resultater lander samme sted som de øvrige gemte |
| 6 | Favoritter til gemte videoer | #14 (delvist) — markering findes nu; duplikering mangler stadig |
| 7 | Reel "Gem i Fotos" for video | #15 + #18 — gemmer nu i Fotos, ikke kun app-intern mappe |
| 8 | Ærlige del/gem-tekster | #17 + #18 — labels siger nu, hvad der faktisk sker |

## Bevidst IKKE i denne runde (går til Codex, se 08)

PC cancel-endpoint, storyboard, Lumi-continue-kalder, editor-transskription via
lokal Whisper, montage-overgange + split ved playhead, autosave i editor,
ægte projektbibliotek, format-/opløsningsvælger, dansk→engelsk promptoversættelse.
