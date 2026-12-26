# Plan 11 · Runde 02 — FILM OG TV

**Gren:** `muse/film` · **Udgangspunkt:** `07fbee5` · **Ingen build, ingen merge, ingen PR.**

## Status

| Del | Status |
|---|---|
| Kortlægning | ✅ Færdig (01) |
| Fejl og mangler | ✅ Færdig (02) — 5 kritiske, 9 mellem, 5 lave |
| Implementering | ✅ Færdig og pushet (05, 09) |
| Selvkritik | ✅ Udført, 2 rettelser før push (10) |
| Dokumentation | ✅ Denne mappe |
| Build / enhedstest | ❌ Ikke udført — alt er statisk kodekontrol |

**Kode-commit:** `0e86f5f2bf2398fc1a9d47d0142432eac3162d1b`
([se på GitHub](https://github.com/IamFaded90/sweatcaster-ios/commit/0e86f5f2bf2398fc1a9d47d0142432eac3162d1b))
**Dokumentations-commit:** denne commit (se grenens log oven på kode-committen).

## Læsevejledning

- **01** — alle sider, filer, datakilder og kaldere
- **02** — fejl og mangler med prioritet og fil:symbol
- **03** — score 0–100 pr. side, før/efter, med begrundelser
- **04** — visuelle sammenligninger (billederne ligger lokalt, ikke på GitHub)
- **05** — hvad der er implementeret i denne runde
- **06** — Quality of Life-katalog, 34 punkter
- **07** — testlog: kun statisk kontrol + scenarier til enhedstest
- **08** — resterende opgaver til Codex (backend, fælles arkitektur, pakker)
- **09** — komplet liste over ændrede filer
- **10** — selvkritik: egne fund, rettelser og ærlige forbehold

## Ærlig afstand til 95/100

Snit efter denne runde: **77/100** (før: 67), statisk vurderet. De ombyggede flader
(fjernbetjening, Videoer, seriedetaljer, indstillinger) ligger på 78–82.
Resten kræver: serie-model i pakken (K1), én fælles fremdriftskilde (M2),
Live Activity til film/cast (K4 i 08), delt designsystem (M5) — og frem for alt
et build og en fysisk iPhone-test hos Codex. Intet i denne runde er kompileret
eller set på en enhed.
