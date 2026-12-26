# 05 — Implementerede forbedringer (denne runde)

Kode-commit `0e86f5f` på `muse/film`. Alt er genbrug af eksisterende metoder,
modeller og mønstre — ingen nye afhængigheder, ingen nye filer i App/ eller pakken.

## Pakken (7 filer)

1. **K4 — Spor-menu på TV-fanen** (`AppScreens.swift`, `CastRemoteControls.swift`)
   Menuen "Lyd og undertekster" med tekstspor (inkl. "Fra") og lydspor og flueben
   på aktive spor. Nye `selectTextTrack(id:)`/`selectAudioTrack(id:)` bygger det
   aktive sporsæt om via `setActiveTrackIDs`, så den anden kategori bevares.
   Gamle toggle bevaret som fallback.
2. **K2 — Køen forbundet** (`AppScreens.swift`)
   "Tilføj til kø" i `VideoCard`s contextMenu; kø-sektion i `VideosScreen` med
   fjern-knapper og "Spil næste fra køen". Modellens eksisterende metoder
   (`addToQueue`, `removeFromQueue(at:)`, `castNextQueued`) genbrugt 1:1 —
   `addToQueue` dublet-sikrer allerede på URL, så kø-sektionens `ForEach`-id'er er unikke.
3. **K3 — `episodeID` skrives ved LOAD** (`CastLoading.swift`)
   `customData["episodeID"] = FilmSiteSearch.episodeLabel(for:)`, når siden er
   linkbar — samme label, som `CastLibraryBridge` selv bruger i `shelfTitle`.
4. **K5-del — Hastighed på telefonen** (`CastBrowserWebView.swift`, `CastBrowserPage.swift`)
   `BrowserController.setPlaybackRate(_:)` i JS efter `playFilmOnPhone`-mønsteret
   (samme frame-strategi og `callAsyncJavaScript`-form); menu 0,5–2× i
   browser-toolbaren ved PiP-knappen.
5. **Betjeningslås** (`AppScreens.swift`, `RemoteScreen`)
   Tryk låser (transport + volumen deaktiveres og nedtones), langt tryk låser op.
   VoiceOver-label og -hint på begge tilstande.
6. **Resttid på fjernbetjeningen** (`AppScreens.swift`, `RemoteTransport`)
   "−tid tilbage" + "Slutter kl. HH:mm" ud fra modellens position/varighed —
   ren visning, følger med under scrubbing via `draftPosition`.
7. **−10 sek. ved genoptag** (`CastLoading.swift`)
   Genoptag starter 10 sek. før den gemte position, når positionen er > 30 sek.
   Gemte positioner ændres ikke.
8. **M1 — Serif fjernet** (`AppScreens.swift`)
   `FilmPlaybackSpotlight`-titel: `.serif` → `.default`.
9. **M8 — Ryd filmdata** (`FilmSettingsView.swift`, `WebCastiPhone.swift`)
   Sektionen "Filmdata på denne iPhone" med "Ryd historik" og
   "Nulstil fortsæt-positioner", bekræftelses-alerts og scope-tekst efter
   repoets sletteregel. `clearResumePositions()` nulstiller også den interne
   checkpoint-tilstand, så en position ikke genskabes ved næste fremdrifts-tick.

## App-siden (2 filer)

10. **Serier: "Næste usete" som primær knap** (`EntertainmentView.swift`,
    `FilmViewingDetails.seriesSection`)
    `FadedPrimaryButton` "Afspil S… E… · titel" med den eksisterende
    `parentPlay(.open/.search)`-logik fra episoderækkerne. Den passive
    `LabeledContent`-række er fjernet.
11. **M6 — Automatisk berigelse ved tilføjelse** (`EntertainmentView.swift`,
    `FilmViewingAdd`)
    `add`-lukningen returnerer nu postens `UUID`; efter gem og dismiss kører
    `enrichAfterSave` asynkront: TVmaze-match (første træf, med årsvagt) +
    episoder til serier, Wikipedia-spilletid til film — samme kald og samme
    `store.update`-mønster som det manuelle detaljesheet brugte. Alle fejl
    sluges tavst; en post kan aldrig blokeres eller væltes af berigelsen.
    `FilmViewingAdd` har kun dette ene kaldssted, så signaturskiftet er sikkert.
12. **M7-del — `release(playerID:)` forbundet** (`PhoneFilmCompanionView.swift`)
    I `playbackChanged`-handlerens nil-gren frigives nu den afspiller, som
    `PhoneFilmResume.activePlayer()` har registreret, så aktiv-markeringen
    ikke bliver hængende efter stop.

## Bevidst sprunget over

- `FilmPrimaryButton` → genbrug af `FadedMediaActionFill`: tre adfærdsforskelle
  (form, Normal-farve, pressed-tilstand) gør det til et designvalg, ikke et
  mekanisk genbrug. Ligger som forslag i 08.
