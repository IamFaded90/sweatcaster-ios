# 09 — Ændrede filer

Kode-commit: `0e86f5f2bf2398fc1a9d47d0142432eac3162d1b` på `muse/film`.
Udgangspunkt for alle filer: `07fbee5`. Ingen filer slettet, ingen nye kodefiler.

| Fil | Linjer før → efter | Indhold |
|---|---:|---|
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/AppScreens.swift` | 1056 → 1164 | M1 serif→default; K2 kø-sektion i `VideosScreen` + "Tilføj til kø" i `VideoCard`; betjeningslås i `RemoteScreen`; K4 spor-menu; resttid/"Slutter kl." i `RemoteTransport` |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/CastRemoteControls.swift` | 246 → 317 | K4: `availableTextTracks`/`availableAudioTracks`, `activeTextTrackID`/`activeAudioTrackID`, `trackLabel(_:)`, `selectTextTrack(id:)`, `selectAudioTrack(id:)` (+ selvkritik-rettelser, se 10) |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/CastBrowserWebView.swift` | 428 → 450 | K5-del: `BrowserController.setPlaybackRate(_:)` |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/CastBrowserPage.swift` | 178 → 197 | K5-del: hastighedsmenu i browser-toolbar |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/CastLoading.swift` | 245 → 251 | K3: `episodeID` i LOAD-customData; −10 sek. ved genoptag |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/FilmSettingsView.swift` | 90 → 112 | M8: sektionen "Filmdata på denne iPhone" + to bekræftelses-alerts |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/WebCastiPhone.swift` | 803 → 824 | M8: `clearHistoryAndRecentCasts()`, `clearResumePositions()` |
| `App/EntertainmentView.swift` | 1142 → 1187 | Serier: "Næste usete" som primær knap; M6: auto-berigelse i `FilmViewingAdd` (`add` returnerer `UUID`, ny `enrich`-lukning, `enrichAfterSave`) |
| `App/PhoneFilmCompanionView.swift` | 522 → 528 | M7-del: `PhoneFilmResume.release(playerID:)` kaldes i nil-grenen |

## Cinejoy-fasen (kode-commit `eaea083`)

| Fil | Linjer | Indhold |
|---|---:|---|
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/LibraryProfile.swift` | ny, 835 | Biblioteksprofiler: `LibrarySite` (5 katalogbiblioteker), `LibraryProfileStore` (levende webview-udtræk), `LibraryDetailStore` (Cinejoy-detaljeberigelse), `LibraryProfileContent`/`LibraryProfileView`, `LibraryHeroView`, `LibraryRow`, `LibraryPosterCard`, `LibraryDetailView`, `LibraryBrandCard` |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/AppScreens.swift` | 1164 → 1178 | `HomeScreen`: Cinejoy-indhold indsat efter historikken; profil-sheet; bibliotekskort (`LibraryBrandCard`) i stedet for screenshot-fliser for de fem katalogbiblioteker |

## FMHY-fasen (kode-commit `2177e4a`)

| Fil | Linjer | Indhold |
|---|---:|---|
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/LibraryProfile.swift` | 835 → 1300 | FMHY-registerprofil: `FMHYRegister` (genkendelse af fmhy.net-bogmærker), `FMHYRegisterStore` (levende webview-udtræk af fmhy.net/video, Swift-validering og mærke-parsing), `FMHYRegisterView` ("Dine biblioteker" + kategorisektioner i glas), `FMHYEntryRow` (mærker som chips), `FMHYRegisterCard` (oversigtskort i stedet for screenshot-flise) |
| `Dependencies/CastBrowser/Sources/CastBrowserFeature/AppScreens.swift` | 1178 → 1187 | `HomeScreen`: fmhy.net-bogmærker viser `FMHYRegisterCard` og åbner registerprofilen som sheet (`showFMHYRegister`) |

Dokumentation (denne mappe, `Plan11/Film/`): README + 01–11, tilføjet i
dokumentations-committene oven på kode-committene.
