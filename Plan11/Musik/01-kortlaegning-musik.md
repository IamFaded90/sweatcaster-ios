# 01 — Kortlægning af hele musikoplevelsen

Plan 11 · Runde 1: MUSIK · Gren `codex/fadedai-dark-chat-review`, baseline `07fbee5`
Metode: statisk kodegennemgang af en læst kopi. Intet er kørt, bygget eller enhedstestet i denne runde (se 07-testlog.md).

## Sådan kommer brugeren ind i musikken

| Indgang | Fil:symbol | Viser |
|---|---|---|
| Hovednavigation | `HomeNavigation.swift:77` | `MusicView` som fuld side |
| Kreativt hub | `CreativeHubView.swift:61-68` | `MusicView` som sheet |
| Agent-hub | `AgentHubView.swift:1149-1154` | `MusicView` + `MusicPlayingView` |
| App-skal (dock) | `SweatCasterApp.swift:1586` | `MusicMiniPlayer` over docken |
| Chat-pakken | `Dependencies/FadedChatUI/.../ChatRootView.swift:599` | `MusicPlayingView` som sheet |

Musiksiden har tre sektioner med egen tilbage-historik (`MusicView.Section`: Oversigt, Søg, Mit bibliotek). Tilbageknappen går først gennem sektionshistorikken (op til 30 trin), derefter til Oversigt, derefter ud (`MusicView.swift:56-90`). Det er ét naturligt trin ad gangen, men historikken er usynlig for brugeren.

## Sider og flader (11 gennemgået)

| # | Side/flade | Fil | Hvad den gør |
|---|---|---|---|
| 1 | Musikkens hovedside (Oversigt) | `MusicView.swift` (`overview`, `MusicOverviewPlayer`, `musicShortcuts`) | Spiller-nu-kort øverst, genveje (Bibliotek, Min radio, Lav sang, Remix), Stems-genvej, Senest spillet, Dit mix-hylde, Favoritter/Hentet-hylder, Gå på opdagelse-genrer |
| 2 | Søgning | `MusicView.swift` (`searchField`, `searchContent`, `performSearch`) | Søger KUN i kataloget via `MusicCatalog.search` — ikke i eget bibliotek |
| 3 | Mit bibliotek | `MusicView.swift` (`libraryContent`) | Tre paneler: Favoritter, Hentet, Playlister (DisclosureGroup pr. liste) + opret playliste |
| 4 | Stor musikafspiller | `MusicPlayingView.swift` | Cover, bølgeform (kun lokale filer), skyder, transport, kø-muligheder, sovetimer, sangtekst, kø-liste |
| 5 | Mini-afspiller (dock) | `MusicMiniPlayer.swift` | Cover 34 pt, titel/kunstner, play/pause, næste, spol-skyder, sovetimer-måne, swipe-ned-luk |
| 6 | Afspilningsbjælke i Musik | `MusicView.swift` (`MusicPlaybackBar`) | Anden implementation af samme mini-afspiller: progresslinje i stedet for skyder |
| 7 | Dit mix ("Min radio") | `MusicMixView.swift` + `MusicRadioSession.swift` | Lokal AI bygger et mix af brugerens egen musik efter ønske; vært med hentede stemmer; bygger på Mixtape (MIT, licens vises i appen) |
| 8 | Adskil lyd (Stems) | `MusicWorkbenchView.swift` + `MusicWorkbench.swift` | Vokal/instrument-adskillelse af egne sange via `MusicWorkbenchRuntime` (MIT) |
| 9 | Sangtekst | `MusicPlayingView.swift` (`songWords`, `FollowLyrics`) | Kun for egne studiosange (`SongLibrary`-jobs); tidsstyret eller ren tekst |
| 10 | Låseskærm / Now Playing | `MusicPlayer.swift` (`updateNowPlaying`, `configureCommands`) | Titel, kunstner, varighed, position, hastighed + 6 fjernkommandoer. Intet cover |
| 11 | Dynamic Island / Live Activity | — | Findes ikke for musik. `RenderActivity.swift`/`RenderActivityAttributes.swift` har 0 musik-referencer |

Naboområde (kortlagt, ikke bedømt): `GamingSoundtrackView.swift`/`GamingAudioMix.swift` er lydspors-redigering til spilklip og nås fra `GamingClipsView.swift:688` og `GamingClipChat.swift:76` — ikke en del af musikafspilningen. Sangstudiet (`SongStudio*`, `PhoneSongStudio`) er runde 03 og kun berørt, hvor musikken linker dertil ("Lav sang", "Remix").

## Motor og data (bag siderne)

| Del | Fil | Rolle |
|---|---|---|
| Afspillermotor | `MusicPlayer.swift` (634 linjer) | `AVPlayer`-singleton: kø, index, play/pause/næste/forrige, seek, sovetimer, snapshot-gendannelse, baggrundslyd, Now Playing |
| Datamodel | `MusicTrack.swift` | Kun `id, title, artist, artwork, duration` — **intet album-felt** |
| Bibliotek | `MusicLibrary.swift` | Favoritter, playlister, downloads, seneste (maks. 16) i `Application Support/FadedMusic/library.json` + `recent.json`; downloadede filer som `<id>.m4a` |
| Katalog/søgning | `MusicCatalog.swift` | Parser YouTube-søgesiden (`ytInitialData`) og henter lydstreams via en Spotube-inspireret resolver (`YouTubeAudio`). Ophav oplyses åbent i kommentarer + `Dependencies/Spotube/NOTICE.md` |
| Lokal afspilning først | `MusicPlayer.swift:453` (`load`) | Lokale filer (downloads + egne sange via `MusicLibrary.localURL`) afspilles altid før streaming |
| Radio-plan | `MusicRadioCatalog.swift`, `MusicRadioPlan.swift` | Genre→søgeord-mapping + lokal model laver søgefraser. **Ingen radiostationer/streams** |
| Vært | `MusicHost.swift` | Ducker musikken til 22 % under korte værtsindslag i mix |
| Snapshot | `MusicPlaybackSnapshot.swift` | Gemmer kø/vindue (maks. 200), position, gentag, sovetimer til genstart |

## Funktioner, der findes og virker i koden (med kaldere)

Afspilning (lokal før stream), kø med tilføj/fjern/fortryd, vælg nummer i kø, shuffle (engangs), gentag kø (til/fra), spol (skyder + bølgeform + mini-skyder), sovetimer (15/30/45/60 min, stop efter nummer, husket valg, synlig nedtælling), favoritter (hjerte alle relevante steder), playlister (opret/navngiv max 100 tegn, tilføj, fjern, slet med forklarende dialog), downloads til offline (pladstjek 100 MB-loft, annuller, slet med fuld oprydning i favoritter/playlister/seneste/kø), senest spillet (16), AirPlay-vælger (kun i stor afspiller), baggrundsafspilning med interruptions- og route-håndtering, maskot-musiktilstand (`HomeView` status → `FadedStatusBubble.Tone.music` ved `playing == true`).

## Funktioner, der ikke findes (verificeret ved søgning i hele App/)

Albummer og kunstnersider · sangtekster til katalogmusik · cover på låseskærm · Dynamic Island/Live Activity for musik · EQ/lydindstillinger · import af egne lydfiler til biblioteket · eksport/deling af sange og playlister · lageroversigt for musik · omrokering af kø · "spil næste" · repeat-one · søgning i eget bibliotek · volumenkontrol i appen (MPVolumeView = 0 træf).
