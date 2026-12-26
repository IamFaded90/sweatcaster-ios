# Plan 11 — Runde 05: Videostudiet

Dokumentation for videodelen af FadedAI/SweatCaster (`IamFaded90/sweatcaster-ios`).

| Fil | Indhold |
|---|---|
| 01-komplet-kortlaegning.md | Alle videofunktioner, motorer og slutsteder |
| 02-designanalyse-side-for-side.md | Design pr. side mod Dark-boardet, inkl. maskot-reglen |
| 03-fejl-og-mangler.md | Fejl, mangler og vildledende tekster |
| 04-visuelle-sammenligninger.md | Før/efter-skitser (ligger lokalt hos koordinatoren) |
| 05-implementerede-forbedringer.md | Hvad V1/V2 implementerer i denne runde |
| 06-model-og-kompatibilitetsmatrix.md | Alle videomotorer: opgaver, platform, indstillinger, status |
| 07-testlog.md | Ærlig teststatus + konkrete iPhone-testscenarier |
| 08-integration-codex.md | Præcise opgaver til Codex med fil/symbol |
| 09-kvalitetsvurdering.md | 0–100 pr. side, før/efter, konservativt |
| 10-qol-og-research.md | 50+ QoL-punkter fra research + kortlægning |
| 11-selvkitik.md | Selvkitik — struktur + dokumentationsholdets fund + koordinatorens endelige afsnit |

Commits i runden på grenen `muse/video` (oven på base `07fbee5ba455715f52304fca99501b99425f0500`):

1. `03d6961776f36620cb9ba7f8af8c10868e95ae8b` — dokumentation 01–11 + README
2. `7abd629f9272579b6f8c91d52f99303cddb64cae` — V1: kamera-presets, seed på iPhone-resultat, færdig-/fejl-notifikationer, ærlig V0-underteksttekst
3. `644fb0846e3fa8a6da9306fd68e6825d05c5dcff` — V2: Veo i »Gemte videoer«, favoritter, Gem i Fotos, ærlige gem/del-tekster
4. Selvkritik-rettelser (HEAD): kamera-preset match/fjern kun som selvstændig sætning, »Gem eller del video« → »Del video« på de sidste tre ShareLinks, endelig dokumentation. Commit-besked: »Plan 11 Runde 05: selvkritik-rettelser — kamera-sætningsform, ærlig ShareLink-tekst, endelig dokumentation«.

Status-betegnelser brugt overalt: **Verificeret i kode** (læst i træet `~/workspace/fadedai-plan11/`),
**Statisk kontrolleret** (implementeret, ikke enhedstestet), **Ikke testet** (kræver fysisk iPhone/PC).
Intet i denne runde er enhedstestet.
