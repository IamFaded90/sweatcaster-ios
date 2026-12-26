# 09 — Kvalitetsvurdering før (og mål for efter)

Skala 0-100 pr. kriterium. **"Før" er en statisk vurdering** af koden mod det godkendte board — ikke en enhedstest. Kriterierne Animation (7) og Hastighed/ressourcer (9) er markeret *foreløbig*, fordi de kun kan bedømmes endeligt på en fysisk iPhone; der gives ingen endelig karakter for dem. "Efter" er udelukkende **måltal** for, hvad rettelserne i 08 skal løfte siden til — ikke opnåede resultater, da ingen kode er ændret i denne runde.

Kriterier: 1 Visuel lighed · 2 Billedkvalitet/fylde · 3 Proportioner · 4 Brugervenlighed · 5 Funktionalitet · 6 Navigation · 7 Animation* · 8 Tilgængelighed · 9 Hastighed/ressourcer* · 10 Sammenhæng

## Musikkens hovedside (`MusicView.overview`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Mål efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 78 | 80 | 75 | 78 | 82 | 80 | 70 | 82 | 72 | 85 | **78** | 88 |

Begrundelse: Tæt på boardets skærm 11 (spiller-nu-kort, illustrerede genveje, Stems). Trækkes ned af manglende gentag i transporten (1), kun 2 seneste-kort (1/3), genreflisernes SF-symboler (2) og den usynlige sektions-tilbagehistorik (6).

## Stor musikafspiller (`MusicPlayingView`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Mål efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 55 | 70 | 58 | 66 | 78 | 62 | 68 | 78 | 70 | 64 | **67** | 86 |

Begrundelse: Funktionelt stærk (ægte bølgeform, kø-redigering med fortryd, forbilledlig sovetimer), men visuelt længst fra boardet: lang rulleside af stablede glaskasser, serif-"Kø" i alle temaer, gentag som tekst-Toggle. Sangtekster kun for studiosange (5).

## Mini-afspiller (dock, `MusicMiniPlayer`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Mål efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 74 | 60 | 76 | 80 | 76 | 80 | 74 | 84 | 84 | 58 | **75** | 88 |

Begrundelse: Rolig og tilgængelig (44 pt-mål, swipe-luk med VoiceOver-alternativ, delt position med stor afspiller). Sammenhæng (10) trækkes hårdt ned af den parallelle `MusicPlaybackBar`-implementation på Musik-siden.

## Søgning (`MusicView.search`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Mål efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 70 | 55 | 72 | 74 | 62 | 76 | 60 | 78 | 66 | 74 | **69** | 84 |

Begrundelse: Rent felt og ærlige fejlbeskeder, men søger kun i det skrøbelige YouTube-katalog (5/9) og ikke i brugerens eget bibliotek.

## Mit bibliotek (`MusicView.libraryContent`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Mål efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 58 | 45 | 60 | 64 | 76 | 66 | 55 | 76 | 80 | 62 | **64** | 85 |

Begrundelse: Komplette CRUD- og sletteforløb med forklarende dialoger (5), men det mest kasse-tunge og billedfattige område (1/2): dobbeltindpakkede paneler, ingen album/kunstner-struktur.

## Dit mix (`MusicMixView`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Mål efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 74 | 76 | 70 | 72 | 80 | 72 | 60 | 76 | 62 | 78 | **72** | 85 |

Begrundelse: Billedbåret, ærlig og komplet (seed-sang, velkendt-slider, offline-filter, vært, gem som playliste, Mixtape-licens i appen). Navnet "radio" (10) og modelafhængig ventetid (9*) trækker ned.

## Adskil lyd / Stems (`MusicWorkbenchView`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Mål efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 66 | 55 | 68 | 70 | 74 | 70 | 55 | 72 | 58 | 70 | **66** | 82 |

Begrundelse: Reel funktion med MIT-runtime og ærlige statusser; sletning af resultater bor et andet sted (5), og tung lokal behandling kan ikke bedømmes uden enhed (9*).

## Samlet billede

| Side | Før | Mål efter |
|---|---|---|
| Hovedside | 78 | 88 |
| Mini-afspiller | 75 | 88 |
| Dit mix | 72 | 85 |
| Søgning | 69 | 84 |
| Stor afspiller | 67 | 86 |
| Stems | 66 | 82 |
| Bibliotek | 64 | 85 |
| **Gennemsnit** | **70** | **85** |

Låseskærm/Dynamic Island scores ikke som side her, fordi fladerne stort set ikke findes (K3/K4) — de indgår i stedet som kritiske fejl i 03.
