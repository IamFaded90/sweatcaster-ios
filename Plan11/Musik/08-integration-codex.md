# 08 — Integrationsopgaver til Codex

Hver opgave: fil, symbol, forventet adfærd, acceptkriterier. Numrene henviser til 03-fejl-og-mangler.md. Genbrug eksisterende komponenter; ingen parallelle systemer.

## Status efter implementeringsrunden (branche `muse/musik`, commit `f55b905`)

Disse punkter fra den oprindelige liste er **implementeret i kode** på branchen og står ikke længere som opgaver — de mangler kun Codex' build + enhedstest:

| Fund | Hvad der er gjort | Hvor |
|---|---|---|
| K1 (visninger) | `MusicTrack.album` (valgfrit, bagudkompatibelt), `MusicCollection`, `MusicArtistPage`, `MusicAlbumPage`, indgange fra bibliotek, sangmenuer og stor afspiller | `MusicTrack.swift`, `MusicView.swift`, `MusicPlayingView.swift` |
| K2 (visning) | Sangtekst samlet på én glasflade med `FollowLyrics` til egne sange | `MusicPlayingView.swift` (`songWords`) |
| K3 | `MPMediaItemPropertyArtwork` + albumtitel i Now Playing, cachet pr. sang-id | `MusicPlayer.swift` (`updateNowPlaying`, `fetchNowPlayingArtwork`) |
| M1 | Shuffle som tilstand med gendannelse af oprindelig kø | `MusicPlayer.swift` (`shuffle`, `restoreQueueOrder`, `isShuffled`) |
| M2 | Tretrins gentag (fra/kø/sang) i begge transporter + options-kort; snapshot udvidet bagudkompatibelt | `MusicPlayer.swift`, `MusicPlaybackSnapshot.swift`, `MusicView.swift` (`MusicDarkTransport`), `MusicPlayingView.swift` (`queueOptions`) |
| M3 | `MusicPlaybackBar` slettet; `MusicMiniPlayer` bruges begge steder | `MusicView.swift` |
| M12 | Søgning viser "I dit bibliotek" over katalogresultater | `MusicView.swift` (`performSearch`, `searchContent`) |
| M13 | "Dit mix" overalt (runde 1) | `MusicView.swift` |
| M14 | Køen på én flade, ingen serif i Dark, transport samlet | `MusicPlayingView.swift` |
| L1 | Genrefliser med `MuseTool`-illustrationer | `MusicView.swift` (`genre`) |
| L4 | `previous()` + `repeatAll` (runde 1) | `MusicPlayer.swift` |
| L6 | 6 seneste-kort i Dark | `MusicView.swift` (`recentTracks`) |
| L7 (kommentar) | Rettet (runde 1) | `MusicPlayingView.swift` |

Tilbage står nedenstående. K1-rest og K2-rest er de to, der låser mest designværdi op: uden dem er albumsiderne tomme i praksis, og katalogsange har ingen tekst.

## Kritisk — rester

**K1-rest — Album-metadata fra kilderne**
- Fil/symbol: `App/MusicCatalog.swift` (`tracks(in:)`), `App/MusicTrack.swift` (`album`), `App/MusicLibrary.swift` (gendannede downloads).
- Adfærd: Udfyld `MusicTrack.album`, hvor kilden reelt kender det. YouTubes søgeresultater (`videoRenderer`) har intet albumfelt — der må IKKE parses album ud af videotitler. Realistiske kilder: (a) et opslag mod en metadatatjeneste (fx MusicBrainz/Discogs på titel+kunstner, med cache og uden gæt ved tvetydighed), eller (b) ID3/metadata fra lokale filer ved import (M5). Sange uden sikkert album beholder `album = nil` og opfører sig som i dag.
- Accept: En kendt sang med entydigt album viser albumtitel i stor afspiller og kan åbnes til albumsiden på ≤2 tryk; ved tvivl eller offline forbliver feltet tomt; eksisterende `library.json` indlæses uden tab.

**K2-rest — Sangtekster til katalogmusik**
- Fil/symbol: `App/MusicPlayingView.swift` (`songWords`), ny lille tjeneste fx `App/MusicLyrics.swift`.
- Adfærd: Når `SongLibrary` ikke har en tekst, slås der op i LRClib (gratis, uden nøgle) på titel+kunstner+varighed; tidsstyret tekst genbruger `FollowLyrics`, ellers ren tekst i samme panel som egne sange bruger nu. Resultatet caches lokalt pr. sang-id. Fejl/ingen træffer = ingen tekstsektion (ingen falsk tekst).
- Accept: En katalogsang med kendt tekst viser rullende tekst, der følger positionen; offline bruges cachen; egne studiosange opfører sig uændret.

**K4 — Musik i Dynamic Island / Live Activity (vurderet, bevidst ikke implementeret her)**
- Vurdering af den eksisterende infrastruktur: `Shared/RenderActivityAttributes.swift` er én delt aktivitet til render-/chatstatus (`Kind`: video/code; `Surface` inkl. `.song` = sangstudie-jobs), styret af `App/RenderActivity.swift`/`ChatIslandStatus` og vist af widget-targetet `Widgets/FadedAIWidgets.swift`. Musik er en anden livscyklus (afspilningssession, ikke et job), og en ny `ActivityAttributes`-type skal registreres i både app- og widget-target med egen ø-/låseskærmsvisning. Det er et tværgående indgreb, som ikke kan verificeres uden build på enhed — derfor er det ikke gjort i denne runde.
- Fil/symbol: Ny `Shared/MusicActivityAttributes.swift`, `App/MusicPlayer.swift` (start/opdatér/slut ved play, sangskift, pause og `dismissMiniPlayer`), `Widgets/FadedAIWidgets.swift` (ny `ActivityConfiguration`).
- Adfærd: Live Activity med titel/kunstner, spil/pause-tilstand og maskot-musikpose (samme figurvalg som `FadedStatusBubble` tone `.music`) i kompakt ø-visning; opdateres ved sangskift og play/pause; afsluttes ved `dismissMiniPlayer` og når køen lukkes. Render-aktiviteten må ikke fortrænges eller afsluttes af musikken.
- Accept: Musik vises på øen og låseskærmen under afspilning på iPhone 17 Pro Max; ingen aktivitet hænger tilbage efter stop; render-aktiviteter påvirkes ikke; funktionen kan slås fra i Indstillinger.

**K5 — Katalogkilde som udskiftelig grænseflade**
- Fil/symbol: `App/MusicCatalog.swift`.
- Adfærd: Læg søgning/stream-resolver bag en protokol med den nuværende YouTube-implementation som én udbyder, så kilden kan skiftes uden at røre UI eller `MusicPlayer`. Log fejltype ved parsefejl (så et YouTube-layoutskift opdages som katalogfejl, ikke som "ingen sange").
- Accept: Al musik-UI kører uændret mod protokollen; en simuleret parsefejl giver en ærlig fejlbesked i søgning i stedet for tomme resultater.

## Mellem

**M4 — Lydindstillinger (lille, ærlig start)** · Ny sektion under Indstillinger + `MusicPlayer.swift`: Første skridt: krydsfald 0/3/6/12 sek. mellem numre og et kvalitetsvalg for streams, hvis resolveren understøtter det; ingen EQ, før motoren skiftes til en engine med EQ (se 10). Accept: Indstillingerne virker hørbart/målbart på enhed og gemmes; intet menupunkt uden effekt.

**M5 — Import af egne filer** · `MusicLibrary.swift` + `MusicView.swift` (bibliotek): `fileImporter` til lyd (mp3/m4a/wav) kopierer til `FadedMusic` med metadata (titel/kunstner/cover — og album, som udfylder K1-rest — fra AVAsset), så filerne indgår som downloads med samme sletteforløb. Accept: En importeret fil kan afspilles offline, favoritmarkeres, sættes i playliste og slettes med samme dialog som downloads.

**M6 — Deling/eksport** · `MusicView.swift` (sangmenu + playliste i `libraryContent`): ShareLink på sangens lokale fil (hvis den findes) og eksport af playliste som .m3u-tekstfil. Accept: En downloadet sang kan deles til Filer/Beskeder; en playliste kan eksporteres og genåbnes som tekst.

**M7 — Musik i lageroversigten** · `PhoneStorageView.swift` + `MusicLibrary.swift`: Vis samlet størrelse af `FadedMusic` (filer + bibliotek) med gennemsyn til downloads-listen i Musik-biblioteket. Accept: Tallet matcher det reelle forbrug på enheden; sletning sker stadig ved elementet.

**M8 — Kø-redigering fuldendt** · `MusicPlayingView.swift` (`queueList`), `MusicPlayer.swift`: `.onMove` på kø-rækker (kræver List i stedet for den nuværende VStack-flade — afvej mod M14's ene flade), "Spil næste" i sangmenuen (indsæt efter index), og "Ryd kø" med bekræftelse (bevarer aktuelt nummer). Accept: Omrokeret kø afspilles i den nye rækkefølge og overlever snapshot-genstart.

**M9 — Fremdrift på downloads** · `MusicLibrary.swift` (`downloading` → fremdrifts-dictionary), `YouTubeSongDownload.swift`, `MusicView.swift` (trackRow): Vis procent eller MB/total, hvor kilden kender størrelsen; ellers behold spinner med tekst "Henter …". Accept: Lange hentninger viser tal, der bevæger sig; annullér virker stadig.

**M10 — Forældreløse filer** · `MusicLibrary.swift` (`init`, `localURL`, `deleteDownload`): Filer i `FadedMusic`, som ikke matcher ID-mønsteret, listes som "Ukendte musikfiler" i biblioteket med sletteknap, i stedet for at blive ignoreret. Accept: En manuelt placeret .m4a kan ses og slettes fra appen.

**M11 — Ingen tavs kø-trunkering** · `MusicPlayer.swift` (`savePlayback`), `MusicPlaybackSnapshot.swift`: Enten hæv loftet og gem hele køen, eller vis en besked ("Kun de 200 sange omkring den aktuelle blev gemt"). Accept: En kø på 210 sange gendannes fuldt — eller brugeren får ærligt besked.

## Lav

**L2** · `MusicPlayingView.swift`/`MusicMiniPlayer.swift`: Genbrug `MusicAirPlayPicker` i mini-afspilleren (og vis aktuel udgang som tekst ved siden af, når den ikke er telefonen). Accept: Lydudgang kan skiftes uden at åbne den store afspiller.
**L3** · `MusicPlayer.swift` (`configureCommands`): Tilføj `skipForward/skipBackward` (15 sek.) og favorit-kommando, hvor systemet viser den. Accept: Låseskærm/bil viser spring-knapper; kommandoerne virker.
**L5** · `MusicPlayer.swift`: Tilføj `setActive(false)` ved endelig stop og en teardown-sti til observatører. Accept: Ingen ændret adfærd i brug; koden har en komplet livscyklus.
**L7 (stems-delen)** · `MusicWorkbenchView.swift`: Tilføj sletning af færdige stems ved elementet (samme dialogmønster som musik-sletning). Accept: Stems kan slettes, hvor de vises.
