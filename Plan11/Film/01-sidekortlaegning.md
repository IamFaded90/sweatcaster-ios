# 01 — Komplet sidekortlægning: Film og TV

Baseline `07fbee5`, gren `muse/film`. Kun statisk læsning.

## Struktur (det vigtigste fund)

Film er **ikke en rigtig fane**. `HomeView` vikler `EntertainmentView` (App)
om hele appens `TabView`; Film-fanen er en `Color.clear`-pladsholder, og
pakkeskærmen `CastBrowserScreen` lægges ovenpå med opacity/hit-testing.

- **Pakken** `Dependencies/CastBrowser` — 33 Swift-filer, ~7.900 linjer.
  Ejes af `CastAppModel` (`WebCastiPhone.swift`). 4 faner: Overblik, Browser,
  Videoer, TV.
- **App-siden** rummer se-listen ("Min liste"), detaljer, tilføjelse,
  filmven og Fortsæt-fladen.

## Sider og flader

| Side | Fil / symbol | Datakilde |
|---|---|---|
| Overblik (filmforside) | Pakken: `HomeScreen` i `AppScreens.swift` — søgning, `historyShelf("Se videre")`, `historyShelf("Senest på TV")`, favoritter, forbindelseskort | Modellens historik, `recentCasts`, `savedCastPosition(for:)` |
| Browser | Pakken: `BrowserScreen` + `CastBrowserPage.swift` + `CastBrowserWebView.swift` (WKWebView) | Brugerens egne filmsider/bogmærker |
| Videoer | Pakken: `VideosScreen` + `VideoCard` i `AppScreens.swift` | Fundne videokandidater (`VideoCandidate`) |
| TV (fjernbetjening) | Pakken: `RemoteScreen`, `RemoteTransport`, `RemoteVolume`, `RemoteArtworkCard` i `AppScreens.swift`; logik i `CastRemoteControls.swift` | Google Cast SDK 4.8.6 (`GoogleCastDynamic`) |
| Start-film-panel | Pakken: `FilmLaunchPanel` + `FilmLaunchController` (tilstandsmaskine, 341 linjer) | Sitesøgning (`FilmSiteSearch`) |
| Min liste | App: `FilmViewingShelfView` i `EntertainmentView.swift` | `FilmViewingShelfStore` (optimistisk låsning) |
| Filmdetaljer | App: `FilmViewingDetails.movieSection` i `EntertainmentView.swift` | `PhoneFilmLibrary.Entry`, Wikipedia (spilletid) |
| Seriedetaljer | App: `FilmViewingDetails.seriesSection` | TVmaze (episoder, sæsoner, set-markering) |
| Tilføj titel | App: `FilmViewingAdd` i `EntertainmentView.swift` | Manuel indtastning + gemte sider |
| Filmven | Pakken: `FilmCompanionView`; App: `PhoneFilmCompanionView` | `CastLibraryBridge.nowPlaying`, `PhoneFilmResume` |
| Film-AI/rådgiver | App: `FilmAdvisorView.swift` | Appens chatmotor |
| Indstillinger | Pakken: `FilmSettingsView.swift` | `CastAppModel` |
| Fortsæt | App: `ContinueView.swift` (genbruger filmkomponenterne) | `CastLibraryBridge.Playback`, `PhoneFilmResume` |

## Afspilningsmotorer (bevist i kode)

- **På telefonen:** ingen AVPlayer til film (0 træf på `AVPlayerViewController`
  i hele repoet). Film spiller i **sidens egen HTML5-afspiller i WKWebView** —
  appen ejer ingen transport-UI der.
- **På TV:** Google Cast SDK 4.8.6, Default Media Receiver, tre ruter:
  direkte, via PC-relay, via iPhone-proxy (`PhoneStreamProxy`).

## Datakilder

- Brugerens egne gemte filmsider/bogmærker — **ingen katalog-API**.
  TMDB findes kun som link-input til Vidora.
- TVmaze: kun serier/episoder. En-Wikipedia: spilletid og rolleliste.
- Fremdrift findes i **fire usynkroniserede systemer**: se-listens manuelle
  set-markering, `PhoneFilmResume` (UserDefaults), pakkens
  `savedCastPosition`/`resumePositions`, Fortsæt-kø/skjul-lister.

## Maskot og Dynamic Island

- Filmtilstand findes: `FadedStatusBubble.Tone.film`, `MusePose.cinema`,
  `film.mp4` hos alle tre maskotter — men udløses kun fra hjemmestriben
  (`HomeView:814`), når `CastLibraryBridge.nowPlaying` spiller.
- Live Activity kender kun jobtyperne `video`/`code` — ingen film/cast-type.
