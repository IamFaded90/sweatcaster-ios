# Plan 11 · Runde 1 — MUSIK

Uafhængig gennemgang og implementering af hele musikoplevelsen i FadedAI, udført af Muse (Young YN) mod det godkendte design (Dark-boardet som facit; Normal og Light bevaret). Udgangspunkt: commit `07fbee5` på `codex/fadedai-dark-chat-review`. Denne mappe ligger på branchen `muse/musik`; Codex står for build, enhedstest og den videre integration.

Commits på `muse/musik`:
- `21762ee` — gennemgang + 4 små rettelser
- `f55b905` — implementeringsrunden: album- og kunstnersider, ombygget stor afspiller, låseskærms-cover, shuffle/gentag-tilstande, én mini-afspiller, søgning i eget bibliotek

## Indhold

- `01-kortlaegning-musik.md` — kortlægning af hele musikoplevelsen (sider, filer, symboler, datakilder)
- `02-designanalyse-side-for-side.md` — side-for-side designanalyse mod det godkendte design
- `03-fejl-og-mangler.md` — 26 fund: 5 kritiske, 14 mellem, 7 lave, hver med fil:symbol
- `05-06-status.md` — ændrede kildefiler og samlet diff (commit-historikken på denne branche)
- `07-testlog.md` — testlog og reproducerbare testscenarier (statisk kontrol adskilt fra enhedstest)
- `08-integration-codex.md` — det, der stadig mangler: backend-opgaver til Codex med fil, symbol, adfærd og acceptkriterier
- `09-kvalitetsvurdering.md` — kvalitetsvurdering før og efter (begge statiske, ikke enhedsmålinger)
- `10-forbedringsforslag.md` — forslag til yderligere forbedringer

## Billeder (04 — før/efter)

Før/efter-skitserne ligger **ikke** på GitHub. De ligger i den samlede leveringspakke (mappe `04-foer-efter/`): 6 skitser i det godkendte Dark-design — stor musikafspiller, musikkens hovedside (v1 + v2), mini-afspiller, albumsider og kunstnerside. "Før" er beskrevet i tekst i 02/04 ud fra koden — der findes ingen screenshots fra enheden.

## Hvad der er implementeret i kode på denne branche

**Runde 2 (f55b905)** — detaljer i `05-06-status.md`:
- **Album- og kunstnersider (K1):** `MusicTrack` har fået et valgfrit `album`-felt (bagudkompatibelt). Nye `MusicArtistPage`/`MusicAlbumPage` + `MusicCollection` bygger udelukkende på bibliotekets egne sange; indgange fra Mit bibliotek ("Kunstnere"/"Albummer"), hver sangs menu og den store afspiller. Ingen nye filer — projektet bruger ikke synkroniserede mapper i pbxproj, så alt ligger i eksisterende filer.
- **Stor afspiller (M14/M2):** Køen på én glasflade uden kasser på kasser, ingen serif i Dark, maskottens musiktilstand øverst i Dark, tretrins gentag-knap i stedet for tekst-Toggle, sangtekst på én flade.
- **Låseskærms-cover (K3):** `updateNowPlaying` sætter `MPMediaItemPropertyArtwork` fra sangens eget cover, cachet pr. sang-id.
- **Ægte shuffle + gentag-sang (M1/M2):** Shuffle er en tilstand, der kan slås fra med gendannelse af den oprindelige kø; gentag har tre trin (fra/kø/sang) i begge transporter; snapshot-formatet er udvidet bagudkompatibelt.
- **Én mini-afspiller (M3):** `MusicPlaybackBar` er slettet; `MusicMiniPlayer` bruges i dock og på Musik-siden. Cover 34 → 44 pt.
- **Søgning i eget bibliotek (M12),** 6 seneste-kort i Dark (L6), genre-illustrationer (L1), bibliotek uden dobbelt panel-indpakning.

**Runde 1 (21762ee):** Slet-dialogens tekst siger sandheden om favoritter/playlister · "Min radio" → "Dit mix" (M13) · `previous()` respekterer `repeatAll` (L4) · forældet `songWords`-kommentar rettet (L7).

## Hvad der stadig mangler (kun Codex-opgaver i 08)

- **K1-rest:** Album-metadata fra kilderne — ingen nuværende kilde udfylder `album`, så albumsiderne er tomme i praksis, indtil katalog/import leverer feltet ærligt.
- **K2-rest:** Sangtekstkilde til katalogmusik (fx LRClib) — visningen er klar og viser aldrig opdigtede tekster.
- **K4:** Musik i Dynamic Island/Live Activity — fuld specifikation i 08; kræver ny aktivitetstype på tværs af app- og widget-target.
- **K5, M4–M11, L2, L3, L5, L7 (stems):** Katalogprotokol, lydindstillinger, import/eksport, lageroversigt, kø-redigering, download-fremdrift, forældreløse filer, kø-trunkering, AirPlay i mini, fjernkommandoer, livscyklus, stems-sletning.

## Verifikation

Intet er bygget (ingen builds), intet er merget, og intet er testet på en fysisk iPhone. Koden er verificeret ved statisk gennemlæsning og linje-diff mod den foregående version på branchen, og branchens indhold er læst tilbage efter push. Scores i 09 er statiske vurderinger — hvad der står mellem resultatet og en dokumenteret 95/100, står præcist i 09.
