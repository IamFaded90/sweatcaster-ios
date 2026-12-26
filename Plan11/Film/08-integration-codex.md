# 08 — Resterende integrationsopgaver til Codex

**Tillæg:** Cinejoy-fasen har sine egne Codex-opgaver i 11 §7 (enhedstest af
webview-udtrækket, TMDB-vejen med nøgle, collage til alle bibliotekskort,
detalje-dybde, sektionsnavne fra logo-alt-tekst).

Alt her kræver backend, fælles arkitektur, pakkeintegration eller områder uden
for Film-rundens arbejdsområde. Format: fil/symbol · forventet adfærd · acceptkriterier.

## 1. Serie-model i pakken (K1)
- **Hvor:** `Dependencies/CastBrowser` — ny model ved siden af `VideoCandidate`;
  forbrugere: `HomeScreen` ("Se videre"), `VideosScreen`, historik.
- **Adfærd:** Sæson/episode-gruppering af "Se videre" og historik; auto-næste
  episode med nedtælling ved episode-afslutning; serie-aggregerede kort.
- **Accept:** En serie med 3 sete episoder viser én seriepost med næste episode;
  nedtælling kan annulleres; film påvirkes ikke.

## 2. Én fælles fremdriftskilde (M2, inkl. M6-rest)
- **Hvor:** Se-listens set-markering (`EntertainmentView`), `PhoneFilmResume`,
  pakkens `resumePositions`/`savedCastPosition`, Fortsæt-køen.
- **Adfærd:** Én sandhed for "hvor langt er jeg?" på tværs af App og pakke;
  auto-"set" ved ≥90 %; `FilmViewingShelfStore` deles som én instans
  (fjern den løse anden instans i `PhoneFilmCompanionView:459`).
- **Accept:** Samme titel viser samme position i Fortsæt, Min liste og pakken;
  ingen dobbelt-store kan overskrive hinanden.

## 3. Live Activity / Dynamic Island til film og cast
- **Hvor:** `RenderActivityAttributes` (fælles) + widget-target + `MusicPlayer`-analog i `CastAppModel`.
- **Adfærd:** Ny `Kind` for film/cast: titel, afspil/pause, castingstatus,
  maskottens filmtilstand (popcorn/3D-briller) sat fra selve filmområdet —
  kun én maskot og ingen dobbelt statusboble.
- **Accept:** Under casting viser Dynamic Island filmen; ved stop forsvinder
  aktiviteten; musikaktiviteten påvirkes ikke.

## 4. Delt designsystem (M5)
- **Hvor:** Pakkens `Style`/`FilmTone` (`FilmDesign.swift`/`FilmAppearance.swift`)
  løftes til fælles palet med værten.
- **Adfærd:** Film følger værtens palet ved skift (Dark/Normal/Light) i stedet
  for to AppStorage-strenge; gradient-dubletter (`FadedMediaActionFill` vs
  `FilmPrimaryButton`) og `.cyan`-tint i `RecentCastTile` samles ét sted.
- **Accept:** Palet-skift i værten ændrer Film øjeblikkeligt uden genstart.

## 5. Genforbindelse (M4)
- **Hvor:** `WebCastiPhone.swift` — `GCKSessionManagerListener`.
- **Adfærd:** Implementér `didEnd`/`didFail` ud over `didResume`; persister
  enhedskontekst, så genforbindelse virker efter app-genstart; ved tabt
  forbindelse tilbydes "Fortsæt på telefonen" i fejlbeskeden.
- **Accept:** TV slukkes midt i en film → appen melder tabt forbindelse og
  tilbyder telefon-fortsættelse fra gemt position.

## 6. Kvalitetsvalg og skip intro (M3-rest)
- **Hvor:** `PhoneStreamProxy` (HLS-master-omskrivning) hhv. ny markørkilde.
- **Adfærd:** Kvalitetsvalg i afspiller/fjernbetjening; "Spring intro over"
  kun hvor reelle segmentmarkører findes — aldrig gættede tider.
- **Accept:** Kvalitetsskift ændrer den leverede HLS-variant; skip-knap vises
  kun med markørdata.

## 7. Seek/position på telefonen (K5-rest)
- **Hvor:** Telefonafspilningen (WKWebView/HTML5 i dag).
- **Adfærd:** Ægte seek-bar og positionsvisning på iPhone kræver en beslutning
  om afspilningsarkitektur (udvidet JS-bro eller AVPlayer til direkte filer).
- **Accept:** Direkte filer kan spoles på telefonen med synlig position.

## 8. Tests og oprydning (M9 + M7-rest)
- Tests til `FilmLaunchController` og JS-skraberne (i dag 0; 60 tests dækker kun ren logik).
- Slet/omdøb `DemoMovie.swift` (testvideo-generator; eneste kalder `MockAPI`).
- Fjern død én-arg.-overload `PhoneFilmResume.latest(filmID:)` (0 kaldere).
- Fjern `FilmLaunchPanel`s tavse 6-grænse eller tilføj "vis flere" (QoL 26).
