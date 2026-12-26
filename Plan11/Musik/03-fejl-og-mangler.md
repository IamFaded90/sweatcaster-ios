# 03 — Fejl og mangler (prioriteret)

I alt **26 fund: 5 kritiske, 14 mellem, 7 lave.** Alle er verificeret ved statisk kodegennemgang med fil:symbol. "Fejl" betyder her også funktioner, der findes i koden, men ikke kan nås, og løfter i designet, som koden ikke holder.

## Kritisk

**K1 — Albummer og kunstnere findes ikke.**
`MusicTrack.swift:3-8` har kun id/titel/kunstner/cover/varighed — intet album-felt. Søgning på `Album|Artist|Kunstner` i alle `Music*.swift` giver ingen visninger. To af Plan 11's kernelister (albummer/coverbilleder, kunstnere) har intet at hænge på; brugeren kan ikke bladre i et album eller se en kunstners sange.

**K2 — Sangtekster findes kun for egne studiosange.**
`MusicPlayingView.swift:283-300` (`songWords`) slår kun op i `SongLibrary` (sangstudiets jobs). `MusicTrack`/`MusicCatalog` har intet tekstfelt, og der findes ingen ekstern tekstkilde i App/. Al musik, brugeren søger frem og henter, har ingen sangtekst — hverken rullende eller som tekst.

**K3 — Låseskærmens Now Playing har intet cover.**
`MusicPlayer.swift:587-595` (`updateNowPlaying`) sætter kun titel, kunstner, varighed, position og hastighed. `MPMediaItemPropertyArtwork` har 0 træf i hele App/. Låseskærm og bilvisning viser anonym tekst, selv om nummeret har et cover i appen.

**K4 — Ingen Dynamic Island / Live Activity for musik.**
`App/RenderActivity.swift` og `Shared/RenderActivityAttributes.swift` indeholder 0 musik-referencer; Live Activity bruges kun til render-jobs. Musikken — appens mest oplagte baggrundsfunktion — er usynlig på øen og låseskærmen som FadedAI-flade, og maskottens musiktilstand findes kun inde i appen.

**K5 — Hele kataloget afhænger af YouTube-scraping.**
`MusicCatalog.swift:16-90`: søgning parser `ytInitialData` fra youtube.coms resultatside, og lyd hentes via en uofficiel stream-resolver, der kræver 11-tegns YouTube-ID'er. Søgning, streaming og downloads står og falder med en udokumenteret grænseflade, som kan ændre sig uden varsel, og som er et vilkårs-risiko (koden er ærlig om ophavet — `Dependencies/Spotube/NOTICE.md` — men risikoen er strukturel, ikke kosmetisk).

## Mellem

**M1 — Shuffle har ingen tilstand.** `MusicPlayer.swift:236-241` (`shuffle()`) er en engangs-omrokering: køen blandes permanent, der er intet `isShuffled`-flag, og den oprindelige rækkefølge kan ikke gendannes.

**M2 — Ingen repeat-one, og gentag mangler i hovedtransporten.** Motoren har kun `repeatAll: Bool` (`MusicPlayer.swift:18,164-166`). Boardets transport (og enhver musikbrugers forventning) har gentag som ikon ved siden af shuffle; `MusicDarkTransport` (`MusicView.swift`) har slet ikke gentag, og i den store afspiller er det en tekst-Toggle ("Gentag kø") i en options-række.

**M3 — To parallelle mini-afspillere.** `MusicMiniPlayer.swift` (dock, med spol-skyder) og `MusicPlaybackBar` i `MusicView.swift` (Musik-siden, med progresslinje) implementerer samme funktion to gange med forskellig adfærd og udtryk. Brud på genbrug-først.

**M4 — Ingen lydindstillinger.** Søgning på `AVAudioUnitEQ|equalizer|crossfade|normalize` i hele App/ giver 0 relevante træf. Ingen EQ, ingen crossfade, ingen lydstyrke-normalisering, intet kvalitetsvalg — og ingen musik-sektion i Indstillinger.

**M5 — Ingen import af egne musikfiler.** Ingen `fileImporter`/`MPMediaPicker` til lyd i musikområdet (kun `DocumentPicker` til dokumenter andre steder). Brugerens egne mp3/m4a-filer kan ikke komme ind i biblioteket; eneste vej ind er YouTube-hentning eller sangstudiet.

**M6 — Ingen eksport eller deling.** Ingen `ShareLink`/`UIActivityViewController` i musikfilerne. Playlister og sange kan ikke deles eller eksporteres.

**M7 — Ingen lageroversigt for musik.** Downloads fylder `<id>.m4a` i `FadedMusic`-mappen, men ingen side viser samlet størrelse eller oprydning ét sted. `PhoneStorageView.swift` dækker modeller/film/stemmer/billeder — ikke musik.

**M8 — Køen kan ikke omrokeres.** `MusicPlayingView.swift:314-341` (`queueList`) har vælg og fjern (+fortryd), men ingen `onMove`/drag. Ingen "Spil næste"-prioritering og ingen "Ryd kø" i motoren.

**M9 — Downloads viser ingen fremdrift.** `MusicLibrary.downloading` er et `Set<String>` uden byte-tal; UI viser kun en spinner (`MusicView.swift` trackRow). Brugeren kan ikke se, hvor langt en hentning er, eller hvor stor den bliver.

**M10 — Forældreløse musikfiler kan ikke slettes.** `MusicLibrary.swift:57-66` genopretter kun `.m4a`-filer, hvis filnavn matcher et 11-tegns ID-mønster, og `downloadURL` kræver samme mønster. Filer uden for mønsteret vises aldrig og kan ikke slettes fra appen — de fylder tavst. (De normale sletteforløb er til gengæld forbilledlige med forklarende dialoger.)

**M11 — Køer over 200 sange trunkeres tavst.** `MusicPlayer.swift:577-585` (`savePlayback`) gemmer kun et 200-vindue omkring det aktuelle index; `MusicPlaybackSnapshot.swift:35` afviser snapshots over 200. Resten af køen forsvinder ved genstart uden besked.

**M12 — Søgning søger ikke i eget bibliotek.** `MusicView.swift` (`performSearch`) kalder kun `MusicCatalog.search`. Favoritter, downloads og egne playlister kan ikke fremsøges.

**M13 — "Radio" lover stationer, der ikke findes.** `MusicRadioCatalog.swift` er en genre→søgeord-tabel; `MusicRadioSession` bygger et AI-mix af brugerens egne sange. Der er ingen stationer, ingen streams, ingen stationsliste. Genvejen "Min radio" og boardets "Radio" skaber en forventning, appen ikke indfrier — indholdet (Dit mix) er godt, navnet er forkert.

**M14 — Den store afspiller er bygget af stablede kasser og en serif-rest.** Hver kø-række har egen `fadedGlassSurface`, options er et kort, tekster er paneler (`MusicPlayingView.swift` passim). "Kø"-overskriften bruger `design: .serif` uanset tema, mens Dark-designet bruger afrundet sans. Siden er den visuelt fjerneste fra boardet (se 02 pkt. 2).

## Lav

**L1 — Genrefliser bruger generiske ikoner.** `MusicView.swift` (`genre`) bruger SF-symboler (sparkles, mic.fill, bolt.fill, waveform) i stedet for illustrationer som resten af siden.

**L2 — AirPlay og volumen bor kun i den store afspiller.** `MusicAirPlayPicker` (AVRoutePickerView) findes kun i `MusicPlayingView.queueOptions`. Ingen volumenkontrol i appen (`MPVolumeView` = 0 træf), ingen visning af aktuel lydudgang i mini-afspilleren eller på hovedsiden.

**L3 — Fjernkommandoer er minimale.** `MusicPlayer.swift:596-618` registrerer 6 kommandoer (play, pause, toggle, næste, forrige, position). Ingen skip ±15 sek., ingen favorit/like-kommando til låseskærm/bil.

**L4 — `previous()` ignorerer repeatAll.** `MusicPlayer.swift:326-330`: ved køstart går `previous()` kun til 0:00, selv om gentag-kø er slået til — inkonsekvent med `next()`s adfærd.

**L5 — Ingen nedlukning af lydsession eller observatører.** `MusicPlayer` har ingen `deinit`/`removeObserver` og kalder aldrig `setActive(false)`. Praktisk risiko er lav (singleton), men mønstret er ufærdigt.

**L6 — Senest spillet viser kun 2 sange i Dark.** `MusicView.swift` (`recentTracks`) begrænser til 2 illustrerede kort (3 i andre temaer), selv om historikken gemmer 16 og boardet viser ca. 6.

**L7 — Småting:** Stems-resultater kan kun slettes via den generelle lageradministration, ikke i selve værktøjet (`MusicWorkbenchView` har kun annullér). Kommentaren over `songWords` i `MusicPlayingView.swift:284-286` siger, at tekster er uden tidskoder, mens koden først bruger `timedLyrics` — forældet kommentar.
