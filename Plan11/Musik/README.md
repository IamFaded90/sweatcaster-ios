# Plan 11 · Runde 1 — MUSIK

Uafhængig gennemgang af hele musikoplevelsen i FadedAI, udført af Muse (Young YN) mod det godkendte design (Dark-boardet som facit; Normal og Light bevaret). Udgangspunkt: commit `07fbee5` på `codex/fadedai-dark-chat-review`. Denne mappe ligger på branchen `muse/musik`; Codex står for den videre integration.

## Indhold

- `01-kortlaegning-musik.md` — kortlægning af hele musikoplevelsen (sider, filer, symboler, datakilder)
- `02-designanalyse-side-for-side.md` — side-for-side designanalyse mod det godkendte design
- `03-fejl-og-mangler.md` — 26 fund: 5 kritiske, 14 mellem, 7 lave, hver med fil:symbol
- `05-06-status.md` — status for ændrede kildefiler og diff (ligger som commit på denne branche)
- `07-testlog.md` — testlog og reproducerbare testscenarier (statisk kontrol adskilt fra enhedstest)
- `08-integration-codex.md` — integrationsopgaver til Codex: fil, symbol, forventet adfærd, acceptkriterier
- `09-kvalitetsvurdering.md` — kvalitetsvurdering før (og mål for efter)
- `10-forbedringsforslag.md` — forslag til yderligere forbedringer

## Billeder (04 — før/efter)

Før/efter-skitserne ligger **ikke** på GitHub. De ligger i den samlede leveringspakke `FadedAI-Plan11-Runde1-Musik.zip` (mappe `04-foer-efter/`): efter-skitser for musikkens hovedside, den store musikafspiller og mini-afspilleren i det godkendte Dark-design. »Før« er beskrevet i tekst i 02 ud fra koden — der findes ingen screenshots fra enheden.

## Hvad der er rettet i kode på denne branche

Fire små, selvstændige rettelser (detaljer i `05-06-status.md`):

1. `App/MusicView.swift` — slet-dialogens tekst siger nu sandheden: ved sletning af en hentet sang fjernes den også fra kø, seneste, favoritter og playlister (det gør `MusicLibrary.deleteDownload` allerede; teksten lovede det modsatte).
2. `App/MusicView.swift` — »Min radio«/»Radio og mix« omdøbt til »Dit mix« (fund M13): appen har ingen radiostationer, kun brugerens eget mix.
3. `App/MusicPlayer.swift` — `previous()` respekterer nu `repeatAll` ved køstart (fund L4).
4. `App/MusicPlayingView.swift` — forældet kommentar over `songWords` rettet (fund L7, kommentardelen).

## Hvad der bevidst IKKE er rettet

Alt større ligger som Codex-opgaver i `08-integration-codex.md` og er ikke rørt: album- og kunstnervisninger (K1), sangtekster til katalogmusik (K2), cover på låseskærmen (K3), musik i Dynamic Island/Live Activity (K4), katalogmotoren bag en udskiftelig grænseflade (K5), ægte shuffle og gentag-tilstande (M1–M2), én samlet mini-afspiller (M3), lydindstillinger (M4), import/eksport (M5–M6), lageroversigt (M7), kø-redigering (M8), download-fremdrift (M9), forældreløse filer (M10), kø-trunkering (M11), søgning i eget bibliotek (M12), den store afspillers visuelle ombygning (M14) samt L1–L3, L5, L6 og stems-delen af L7.

## Verifikation

Intet er bygget (ingen builds), intet er merget, og intet er testet på en fysisk iPhone. Rettelserne er verificeret ved statisk gennemlæsning og linje-diff mod `07fbee5`. Hvad der kræver enhedstest, er markeret i 02, 07 og 09.
