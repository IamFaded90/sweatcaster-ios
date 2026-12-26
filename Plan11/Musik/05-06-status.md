# 05/06 — Ændrede og nye kildefiler + samlet diff

Plan 11 beder om (05) ændrede og nye kildefiler og (06) en samlet kode-diff. Diffen er commit-historikken på branchen `muse/musik` mod udgangspunktet `07fbee5`:

- `21762ee` — "Plan 11 Musik: gennemgang + små rettelser" (runde 1: 4 små rettelser + disse dokumenter)
- `f55b905` — "Plan 11 Musik: album- og kunstnersider, ombygget stor afspiller, cover på låseskærm, ægte shuffle- og gentag-tilstande, én samlet mini-afspiller, søgning i eget bibliotek" (implementeringsrunden)

**Projektstruktur (tjekket først):** Ingen af de to Xcode-projekter (`SweatCaster.xcodeproj`, `FadedEngine.xcodeproj`) bruger `PBXFileSystemSynchronizedRootGroup` (0 træf i begge `project.pbxproj`). Derfor er der **ingen nye filer** i implementeringen — alle nye visninger ligger i eksisterende filer, og `project.pbxproj` er ikke rørt.

**Intet er bygget, og intet er testet på en fysisk iPhone.** Alt nedenfor er verificeret ved statisk gennemlæsning og linje-diff mod den foregående version på branchen. Ingen eksisterende funktioner eller modeller er fjernet; eneste slettede kode er den parallelle `MusicPlaybackBar` (M3), hvis funktion er overtaget af `MusicMiniPlayer` samme sted.

## Runde 2 — Implementering (commit `f55b905`)

### `App/MusicTrack.swift` (+9 linjer)
- **K1:** Nyt valgfrit felt `album: String? = nil`. Bagudkompatibelt: syntetiseret Codable læser gamle `library.json`/`recent.json`/snapshots uden nøglen som `nil`. Ingen nuværende kilde udfylder feltet endnu — se backend-rest i 08 (K1-rest). Der gættes aldrig album ud fra titlen.

### `App/MusicPlaybackSnapshot.swift` (+4 linjer)
- **M2:** Nyt felt `repeatsOne = false`, læst med `decodeIfPresent` efter samme mønster som `miniPlayerDismissed`/`playlistID`. Gamle snapshots læses uændret.

### `App/MusicPlayer.swift` (+~110 linjer)
- **K3 — Cover på låseskærmen:** `updateNowPlaying` sætter nu `MPMediaItemPropertyArtwork` fra `track.artwork` (samme billede som appen viser) samt `MPMediaItemPropertyAlbumTitle`, når album kendes. Billedet hentes én gang pr. sang-id (`fetchNowPlayingArtwork`), caches i hukommelsen, og Now Playing opdateres igen, når det er klar — afspilningen venter aldrig på det. Fejler hentningen, udelades coveret; der vises aldrig et forkert cover.
- **M1 — Ægte shuffle-tilstand:** `shuffle()` er nu en til/fra-tilstand (`isShuffled`). Første tryk gemmer den oprindelige kø (`queueBeforeShuffle`) og blander resten efter det aktuelle nummer; næste tryk gendanner rækkefølgen (numre fjernet under blandingen udelades, tilkomne beholdes til sidst). Ny kø via `play`/`playMix` nulstiller tilstanden (`resetShuffle`).
- **M2 — Gentag i tre trin:** `repeatOne`-flag + `setRepeatOne` + `cycleRepeat()` (fra → kø → sang → fra). `repeatAll` og `repeatOne` udelukker hinanden. Ved naturlig afslutning starter `playbackDidEnd` samme nummer forfra via den eksisterende `seek(0)`-sti, når `repeatOne` er aktiv (sovetimerens "stop efter nummeret" har fortsat forrang). Begge flag gemmes i snapshot.

### `App/MusicPlayingView.swift` (+~120 / −~40 linjer)
- **Maskottens musiktilstand:** I Dark vises `FadedStatusBubble` med tone `.music` (musik-pose/klip) øverst i afspilleren, som på boardet; ved pause tone `.waiting` med teksten "Musik på pause".
- **K1:** Kunstnernavnet under titlen er nu en knap til `MusicArtistPage`; albumtitel vises som knap til `MusicAlbumPage`, når `track.album` kendes. Begge destinationer er registreret på afspillerens egen NavigationStack.
- **M14 — Én flade, ingen kasser på kasser:** Køen er nu én samlet glasflade med skilletegn, cover-miniaturer og kunstner under titlen i stedet for en glaskasse pr. række. "Kø"-overskriften bruger serif kun i Normal/Light — aldrig i Dark.
- **M2:** Tekst-Togglen "Gentag kø" er fjernet. I Normal/Light har options-kortet nu en tretrins gentag-knap (`repeat`/`repeat.1` med tilstandstekst) og en shuffle-knap, der viser sin tilstand; i Dark bor begge i `MusicDarkTransport` som før — nu med gentag inkluderet. AirPlay er uændret i kortet.
- **K2 — Sangtekst på én flade:** Den tidsstyrede tekst (`FollowLyrics`) vises nu i ét glaspanel med overskriften "Sangtekst" i stedet for løs tekst på siden. Adfærden er uændret (kun egne sange fra `SongLibrary`); til katalogsange vises fortsat ingen sektion — se K2-rest i 08.
- Alle eksisterende handlinger er bevaret: bølgeform/spoling, kø-valg/fjern/forryd, sovetimer (inkl. stop-efter-nummer), favorit, mix-genvej, AirPlay, fejlbeskeder med "Prøv igen".

### `App/MusicView.swift` (+~430 / −~70 linjer)
- **K1 — Kunstner- og albumsider (nye visninger i samme fil):**
  - `MusicCollection`: grupperer bibliotekets egne sange (favoritter, downloads, playlister, seneste + navigations-frø) uden dubletter og udleder kunstnere og albummer. Albumgrupper opstår kun, hvor `MusicTrack.album` reelt er sat.
  - `MusicArtistPage`: stort headerbillede fra kunstnerens eget cover, navn, ærligt sangantal ("i dit bibliotek"), Afspil/Bland, albumhylde (når albummer kendes) og sangliste på én flade.
  - `MusicAlbumPage`: stort cover, titel, kunstnerlink til kunstnersiden, oversigt med antal sange og samlet tid (kun når alle varigheder kendes) og nummereret sporliste i gemt rækkefølge.
  - `MusicSongRow`: delt sangrække til begge sider (cover, titel, album/kunstner, favorit, menu med Afspil/Føj til kø/Føj til playliste). Sletning bor fortsat i biblioteket med de forklarende dialoger (projektets sletteregel).
  - Indgange: "Kunstnere"- og "Albummer"-sektioner i Mit bibliotek, "Mere fra …"/"Åbn albummet …" i hver sangs menu, og kunstner/album under titlen i den store afspiller. Ruterne (`MusicArtistRoute`/`MusicAlbumRoute`) bærer den sang, brugeren kom fra, så siderne også virker fra katalogresultater.
- **M3 — Én mini-afspiller:** `MusicPlaybackBar` (Musik-sidens egen implementation) er slettet; sidefoden bruger nu `MusicMiniPlayer` — samme komponent, skyder og lukke-gestus som i docken.
- **M12 — Søgning i eget bibliotek:** `performSearch` beregner lokale treff med det samme og viser dem under "I dit bibliotek" over katalogresultaterne ("Fra kataloget"). "Ingen sange fundet" vises kun, når begge er tomme.
- **L6 — Senest spillet:** Dark viser nu 6 kompakte kort (før 2), som boardets skærm 11; "Vis alle" opfører sig som før.
- **L1 — Genrefliser med illustrationer:** De fire genrefliser bruger nu `MuseTool`-illustrationer (`.vinyl`, `.mic`, `.pop`, `.headphones`) som fyld med farvevask ovenpå i stedet for SF-symboler alene; SF-symbolet står stadig lille ved titlen, og mangler arket, faldes der tilbage til den gamle farvevask.
- **M2 i hovedtransporten:** `MusicDarkTransport` har fået gentag-knappen fra boardet (tretrins, `repeat`/`repeat.1`, lyser ved aktiv tilstand) og shuffle viser sin tilstand. "Næste"-knappens deaktivering tager nu også `repeatOne` med (også i oversigtens menu og i stor afspiller).
- **Bibliotek uden dobbelt indpakning:** De to `MusePanel`-sektioner (Favoritter, Hentet) bar tidligere en ekstra `fadedGlassSurface` udenpå panelet; den er fjernet. Playliste-panelerne (DisclosureGroup) er uændrede.

### `App/MusicMiniPlayer.swift` (+3/−1 linjer)
- Cover 34 → 44 pt, så mini-afspilleren bærer billedet som resten af musikdesignet. Komponenten er nu den eneste mini-afspiller (dock + Musik-side).

## Runde 1 — Små rettelser (commit `21762ee`)

| Fil | Fund | Rettelse |
|---|---|---|
| `App/MusicView.swift` | Slet-dialog | Teksten siger nu sandheden: ved sletning af en hentet sang fjernes den også fra kø, seneste, favoritter og playlister. |
| `App/MusicView.swift` | M13 | "Min radio"/"Radio og mix" → "Dit mix" overalt i genveje og undertekst. |
| `App/MusicPlayer.swift` | L4 | `previous()` respekterer `repeatAll` ved køstart. |
| `App/MusicPlayingView.swift` | L7 (kommentar) | Forældet kommentar over `songWords` rettet. |

## Bevidst ikke implementeret i kode

Se 08: K1-rest (album-metadata fra kataloget), K2-rest (tekstkilde til katalogmusik), K4 (Live Activity/Dynamic Island — kræver ny aktivitetstype på tværs af app og widget-target), K5 (katalogprotokol), M4–M11, L2, L3, L5 og stems-delen af L7. Hver står med fil, symbol, forventet adfærd og acceptkriterier.
