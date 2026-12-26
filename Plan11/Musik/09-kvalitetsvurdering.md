# 09 — Kvalitetsvurdering før og efter

Skala 0-100 pr. kriterium. **Både "før" og "efter" er statiske vurderinger** af koden mod det godkendte board — ikke enhedsmålinger. "Efter" bedømmer koden på branchen `muse/musik` efter implementeringsrunden (commit `f55b905`), læst linje for linje mod boardet og skitserne i 04. Kriterierne Animation (7) og Hastighed/ressourcer (9) er markeret *foreløbig* i begge kolonner, fordi de kun kan bedømmes endeligt på en fysisk iPhone. **Ingen karakter i denne fil er en måling af kørende kode.**

Kriterier: 1 Visuel lighed · 2 Billedkvalitet/fylde · 3 Proportioner · 4 Brugervenlighed · 5 Funktionalitet · 6 Navigation · 7 Animation* · 8 Tilgængelighed · 9 Hastighed/ressourcer* · 10 Sammenhæng

## Musikkens hovedside (`MusicView.overview`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Snit efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 94 | 88 | 88 | 90 | 90 | 86 | 75 | 90 | 72 | 93 | **78** | **87** |

Begrundelse efter: Transporten i spiller-nu-kortet er nu komplet som boardets skærm 11 (shuffle med tilstand, forrige, cyan spil, næste, tretrins gentag, hjerte). Senest spillet viser 6 kompakte kort. Genrefliserne bærer `MuseTool`-illustrationer. Mini-afspilleren er den samme som i docken. Trækker stadig: kriterium 7/9 kan ikke verificeres uden enhed, og genvejen hedder ærligt "Dit mix" i stedet for boardets "Radio" (bevidst afvigelse — der findes ingen stationer).

## Stor musikafspiller (`MusicPlayingView`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Snit efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 92 | 85 | 88 | 90 | 88 | 88 | 78 | 90 | 70 | 92 | **67** | **86** |

Begrundelse efter: Én samlet kø-flade uden kasser på kasser, ingen serif i Dark, maskottens musiktilstand øverst (Dark), gentag og shuffle som tilstandsknapper i transporten, sangtekst på én glasflade, kunstner/album som udgange fra titlen. Trækker stadig: sangtekster kun til egne sange (5) indtil K2-rest, og rulafstanden til køen er kortere, men siden er stadig én rulleside.

## Mini-afspiller (`MusicMiniPlayer`, nu også på Musik-siden)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Snit efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 90 | 75 | 85 | 88 | 82 | 85 | 78 | 88 | 84 | 92 | **75** | **85** |

Begrundelse efter: Sammenhængen (10) er rettet — én implementation begge steder med samme skyder og lukke-gestus. Coveret er større (44 pt). Boardets bølgeform i mini-afspilleren mangler stadig (kun ægte bølgeform findes for lokale filer, og den bor i den store afspiller).

## Søgning (`MusicView.search`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Snit efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 72 | 60 | 75 | 85 | 82 | 80 | 62 | 82 | 68 | 80 | **69** | **75** |

Begrundelse efter: Funktionaliteten (5) er løftet af "I dit bibliotek"-gruppen — egne sange findes nu ved søgning. Udseendet er næsten uændret, og katalogets skrøbelighed (K5) står ved magt.

## Mit bibliotek (`MusicView.libraryContent`)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit før | Snit efter |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 88 | 80 | 82 | 86 | 88 | 88 | 60 | 84 | 80 | 88 | **64** | **82** |

Begrundelse efter: Biblioteket har fået den struktur, der manglede: Kunstnere-liste med covers og antal, Albummer-gitter (når data findes), og den dobbelte panel-indpakning er fjernet. Navigationen (6) går nu fra bibliotek → kunstner → album → sang. Albummer-delen er tom i praksis, indtil K1-rest leverer metadata — det er en datamangel, ikke en visningsmangel.

## Kunstnerside (`MusicArtistPage`, ny)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit efter |
|---|---|---|---|---|---|---|---|---|---|---|
| 95 | 90 | 90 | 90 | 85 | 92 | 70 | 90 | 80 | 94 | **88** |

Begrundelse: Bygget direkte i boardets sprog (stort headerbillede fra eget covermateriale, glas, cyan CTA'er) og kun med rigtige data — antal hedder "i dit bibliotek", fordi siden kun kender bibliotekets sange. Ingen sletning i rækkerne (bor i biblioteket med dialoger, jf. projektets sletteregel).

## Albumsider (`MusicAlbumPage` + gitter, ny)
| 1 | 2 | 3 | 4 | 5 | 6 | 7* | 8 | 9* | 10 | Snit efter |
|---|---|---|---|---|---|---|---|---|---|---|
| 95 | 90 | 92 | 90 | 70 | 92 | 70 | 90 | 80 | 94 | **86** |

Begrundelse: Visuelt på boardniveau (stort cover, nummereret sporliste, ærlig oversigt uden opdigtede årstal/genre). Funktionaliteten (5) holdes nede af én ting: ingen nuværende kilde udfylder `MusicTrack.album`, så siderne er tomme i praksis, indtil K1-rest er løst af Codex.

## Låseskærm / Now Playing (flade, ikke side)
Før: kun tekst (K3). Efter: cover (`MPMediaItemPropertyArtwork`) og albumtitel sættes fra sangens egne data, cachet pr. sang. Kan først bedømmes reelt på låseskærmen på enheden. Dynamic Island/Live Activity findes fortsat ikke (K4 står i 08 med fuld specifikation).

## Uændrede områder
| Side | Før | Efter | Note |
|---|---|---|---|
| Dit mix | 72 | 72 | Ikke rørt i denne runde (kun navnet, runde 1) |
| Stems | 66 | 66 | Ikke rørt; sletning ved elementet står i 08 (L7) |

## Samlet billede

| Side | Før | Efter (statisk) |
|---|---|---|
| Hovedside | 78 | 87 |
| Stor afspiller | 67 | 86 |
| Mini-afspiller | 75 | 85 |
| Søgning | 69 | 75 |
| Bibliotek | 64 | 82 |
| Kunstnerside | — (fandtes ikke) | 88 |
| Albumsider | — (fandtes ikke) | 86 |
| Dit mix | 72 | 72 |
| Stems | 66 | 66 |
| **Gennemsnit (de 7 oprindelige)** | **70** | **81** |

## Om målet 95/100 i designoverensstemmelse

På kriterium 1 (visuel lighed med boardet) ligger de ombyggede flader statisk vurderet på 90-95: hovedside 94, stor afspiller 92, kunstnerside 95, albumsider 95, mini-afspiller 90, bibliotek 88. Det er en **kodelæsnings-vurdering, ikke en måling**. Der står præcis fire ting mellem dette og en ægte, dokumenteret 95:

1. **Build + enhedstest.** Intet er kompileret eller set på en iPhone. Proportioner, animationer (kriterium 7) og hastighed (9) kan først bedømmes der — og en kompileringsfejl kan stadig gemme sig i de nye filer.
2. **K1-rest (album-metadata).** Albumsiderne er bygget, men tomme, indtil kataloget/importen leverer albumfelter.
3. **K2-rest (tekstkilde).** Sangtekstvisningen er klar, men katalogsange har ingen kilde endnu.
4. **K4 (Live Activity).** Musik på Dynamic Island/låseskærm som aktivitet mangler helt; specifikationen ligger klar i 08.
