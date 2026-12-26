# 08 — Integrationsopgaver til Codex

Hver opgave: fil, symbol, forventet adfærd, acceptkriterier. Numrene henviser til 03-fejl-og-mangler.md. Genbrug eksisterende komponenter; ingen parallelle systemer. Baseline: `07fbee5` på `codex/fadedai-dark-chat-review`.

## Kritisk

**K1 — Album- og kunstnerstruktur**
- Fil/symbol: `App/MusicTrack.swift` (modellen), `App/MusicCatalog.swift` (parser), ny visning i `App/MusicView.swift`-familien.
- Adfærd: Udvid `MusicTrack` med valgfrit `album`-felt (bagudkompatibel Codable med standardværdi, så eksisterende `library.json` stadig læses). Katalogparseren udfylder album, hvor kilden har det. Ny Album-side (sange i rækkefølge, stort cover) og Kunstner-side (sange + albummer grupperet), nåbar fra sangrækker og stor afspiller.
- Accept: Eksisterende gemte data indlæses uden tab; en sang med album kan åbnes til albumsiden på ≤2 tryk; kunstnersiden viser kun den kunstners sange; sange uden album opfører sig som i dag.

**K2 — Sangtekster til katalogmusik**
- Fil/symbol: `App/MusicPlayingView.swift` (`songWords`, `FollowLyrics`), ny lille tjeneste fx `App/MusicLyrics.swift`.
- Adfærd: Når `SongLibrary` ikke har en tekst, slås der op i LRClib (se 10) på titel+kunstner+varighed; tidsstyret tekst genbruger `FollowLyrics`, ellers ren tekst i samme panel. Resultatet caches lokalt pr. sang-id. Fejl/ingen træffer = ingen tekstsektion (ingen falsk tekst).
- Accept: En katalogsang med kendt tekst viser rullende tekst, der følger positionen; offline bruges cachen; egne studiosange opfører sig uændret.

**K3 — Cover på låseskærmen**
- Fil/symbol: `App/MusicPlayer.swift` (`updateNowPlaying`).
- Adfærd: Sæt `MPMediaItemPropertyArtwork` fra nummerets eksisterende cover (samme billede som `MusicCover` viser; indlæs én gang pr. sang-id, cache i hukommelsen). Behold vinyl-placeholderen som fald tilbage, så der aldrig vises et forkert cover.
- Accept: Låseskærmen viser det rigtige cover for både streams og downloads; coverskift følger sangskift uden forsinkelse af afspilningen.

**K4 — Musik i Dynamic Island / Live Activity**
- Fil/symbol: `Shared/RenderActivityAttributes.swift` (udvid eller ny musik-aktivitet), `App/MusicPlayer.swift` (start/stop ved play/pause/dismiss), widget-udvidelsen.
- Adfærd: Live Activity med titel/kunstner, spil/pause-tilstand og maskot-musikpose i kompakt ø-visning; opdateres ved sangskift og play/pause; afsluttes ved `dismissMiniPlayer`.
- Accept: Musik vises på øen og låseskærmen under afspilning på iPhone 17 Pro Max; ingen aktivitet hænger tilbage efter stop; render-aktiviteter påvirkes ikke.

**K5 — Katalogkilde som udskiftelig grænseflade**
- Fil/symbol: `App/MusicCatalog.swift`.
- Adfærd: Læg søgning/stream-resolver bag en protokol med den nuværende YouTube-implementation som én udbyder, så kilden kan skiftes uden at røre UI eller `MusicPlayer`. Log fejltype ved parsefejl (så et YouTube-layoutskift opdages som katalogfejl, ikke som "ingen sange").
- Accept: Al musik-UI kører uændret mod protokollen; en simuleret parsefejl giver en ærlig fejlbesked i søgning i stedet for tomme resultater.

## Mellem

**M1 — Ægte shuffle-tilstand** · `MusicPlayer.swift` (`shuffle()`, kø-modellen): Gem den oprindelige rækkefølge ved første shuffle; shuffle-knappen bliver en tilstand (til/fra) med visuel markering i begge afspillere. Accept: Til→fra gendanner nøjagtig den oprindelige kø og det aktuelle nummers plads.

**M2 — Gentag som tretrins-vælger i transporten** · `MusicPlayer.swift` (`repeatAll` → `repeatMode: off/all/one`), `MusicDarkTransport` i `MusicView.swift`, `MusicPlayingView.swift` (`queueOptions`): Gentag-ikon i hovedtransporten som på boardet; repeat-one gentager nummeret ved naturlig afslutning. Snapshot udvides bagudkompatibelt. Accept: Alle tre tilstande kan vælges begge steder, vises ens, og overlever genstart.

**M3 — Én mini-afspiller** · `MusicMiniPlayer.swift` beholdes som eneste implementation (den har skyder + delt position); `MusicPlaybackBar` i `MusicView.swift` slettes og erstattes af samme komponent. Accept: Samme udseende/adfærd i dock og på Musik-siden; spol virker begge steder.

**M4 — Lydindstillinger (lille, ærlig start)** · Ny sektion under Indstillinger + `MusicPlayer.swift`: Første skridt: krydsfald 0/3/6/12 sek. mellem numre og et kvalitetsvalg for streams, hvis resolveren understøtter det; ingen EQ, før motoren skiftes til en engine med EQ (se 10). Accept: Indstillingerne virker hørbart/målbart på enhed og gemmes; intet menupunkt uden effekt.

**M5 — Import af egne filer** · `MusicLibrary.swift` + `MusicView.swift` (bibliotek): `fileImporter` til lyd (mp3/m4a/wav) kopierer til `FadedMusic` med metadata (titel/kunstner/cover fra AVAsset), så filerne indgår som downloads med samme sletteforløb. Accept: En importeret fil kan afspilles offline, favoritmarkeres, sættes i playliste og slettes med samme dialog som downloads.

**M6 — Deling/eksport** · `MusicView.swift` (sangmenu + playliste i `libraryContent`): ShareLink på sangens lokale fil (hvis den findes) og eksport af playliste som .m3u-tekstfil. Accept: En downloadet sang kan deles til Filer/Beskeder; en playliste kan eksporteres og genåbnes som tekst.

**M7 — Musik i lageroversigten** · `PhoneStorageView.swift` + `MusicLibrary.swift`: Vis samlet størrelse af `FadedMusic` (filer + bibliotek) med gennemsyn til downloads-listen i Musik-biblioteket. Accept: Tallet matcher det reelle forbrug på enheden; sletning sker stadig ved elementet.

**M8 — Kø-redigering fuldendt** · `MusicPlayingView.swift` (`queueList`), `MusicPlayer.swift`: `.onMove` på kø-rækker, "Spil næste" i sangmenuen (indsæt efter index), og "Ryd kø" med bekræftelse (bevarer aktuelt nummer). Accept: Omrokeret kø afspilles i den nye rækkefølge og overlever snapshot-genstart.

**M9 — Fremdrift på downloads** · `MusicLibrary.swift` (`downloading` → fremdrifts-dictionary), `YouTubeSongDownload.swift`, `MusicView.swift` (trackRow): Vis procent eller MB/total, hvor kilden kender størrelsen; ellers behold spinner med tekst "Henter …". Accept: Lange hentninger viser tal, der bevæger sig; annullér virker stadig.

**M10 — Forældreløse filer** · `MusicLibrary.swift` (`init`, `localURL`, `deleteDownload`): Filer i `FadedMusic`, som ikke matcher ID-mønsteret, listes som "Ukendte musikfiler" i biblioteket med sletteknap, i stedet for at blive ignoreret. Accept: En manuelt placeret .m4a kan ses og slettes fra appen.

**M11 — Ingen tavs kø-trunkering** · `MusicPlayer.swift` (`savePlayback`), `MusicPlaybackSnapshot.swift`: Enten hæv loftet og gem hele køen, eller vis en besked ("Kun de 200 sange omkring den aktuelle blev gemt"). Accept: En kø på 210 sange gendannes fuldt — eller brugeren får ærligt besked.

**M12 — Søg i eget bibliotek** · `MusicView.swift` (`performSearch`, `searchContent`): Søg først lokalt (favoritter, downloads, playlister, seneste) og vis en "I dit bibliotek"-gruppe over katalogresultater. Accept: En titel, der kun findes i favoritter, findes ved søgning.

**M13 — Ærligt radionavn** · `MusicView.swift` (`musicShortcuts`), board-opfølgning: Genvejen omdøbes fra "Min radio" til "Dit mix" (sidens egen titel), medmindre der bygges rigtige stationer. Accept: Ingen steder i musikken lover "radio" stationer, der ikke findes.

**M14 — Stor afspiller: én flade, ingen serif i Dark** · `MusicPlayingView.swift`: Kø-rækker uden individuel glaskasse (én samlet listeflade med skilletegn), "Kø" i palettens standardsans i Dark (serif kun som bevidst Normal/Light-valg), og transport + gentag samlet som på skitsen i 04. Accept: Siden matcher skitsen i 04; rulafstanden til køen er markant kortere; ingen dobbelte kasser.

## Lav

**L1** · `MusicView.swift` (`genre`): Erstat SF-symbolerne på genrefliserne med `MuseTool`-illustrationer som genvejene. Accept: Ingen generiske ikoner som billedfyld på hovedsiden.
**L2** · `MusicPlayingView.swift`/`MusicMiniPlayer.swift`: Genbrug `MusicAirPlayPicker` i mini-afspilleren (og vis aktuel udgang som tekst ved siden af, når den ikke er telefonen). Accept: Lydudgang kan skiftes uden at åbne den store afspiller.
**L3** · `MusicPlayer.swift` (`configureCommands`): Tilføj `skipForward/skipBackward` (15 sek.) og favorit-kommando, hvor systemet viser den. Accept: Låseskærm/bil viser spring-knapper; kommandoerne virker.
**L4** · `MusicPlayer.swift` (`previous()`): Ved index 0 + repeatAll: gå til sidste nummer, som `next()` gør omvendt. Accept: Symmetrisk adfærd i begge retninger.
**L5** · `MusicPlayer.swift`: Tilføj `setActive(false)` ved endelig stop og en teardown-sti til observatører. Accept: Ingen ændret adfærd i brug; koden har en komplet livscyklus.
**L6** · `MusicView.swift` (`recentTracks`): Vis 6 seneste i Dark som kompakt liste (som boardet) i stedet for 2 kort. Accept: 6 sange synlige uden "Vis alle".
**L7** · `MusicWorkbenchView.swift`: Tilføj sletning af færdige stems ved elementet (samme dialogmønster som musik-sletning) og ret den forældede kommentar over `songWords` i `MusicPlayingView.swift`. Accept: Stems kan slettes, hvor de vises; kommentaren beskriver den faktiske adfærd.
