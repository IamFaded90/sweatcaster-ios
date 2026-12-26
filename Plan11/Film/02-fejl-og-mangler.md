# 02 — Fejl og mangler: Film og TV

Prioriteret. Status: ✅ rettet i denne runde · 🔶 delvist rettet · ➡️ Codex-opgave (se 08).

## Kritiske

### K1 — Ingen serie-model i pakken ➡️
Pakken `CastBrowser` har ingen `Season`/`Episode`-struktur, ingen gruppering og
ingen næste-episode-automatik, selv om forsiden sælger "Find en film eller serie"
(`AppScreens.swift:222`). Kun en URL-label (`FilmSiteSearch.episodeLabel(for:)`)
og Vidora-steppere findes. Serieoplevelsen bor udelukkende i App'ens se-liste.

### K2 — Køen var død kode ✅
`CastAppModel.queue` + `addToQueue/removeFromQueue/moveInQueue/clearQueue/castNextQueued`
(`WebCastiPhone.swift:19,472-538`) havde **0 kaldere**. "Føj til kø" fandtes ikke i UI.
**Rettet:** "Tilføj til kø" i `VideoCard`s contextMenu + kø-sektion i `VideosScreen`
med fjern-knap og "Spil næste fra køen" — modellens egne metoder genbrugt 1:1.

### K3 — `episodeID` blev læst, men aldrig skrevet ✅
`CastLibraryBridge.episodeKey(_:)` (`CastLibraryBridge.swift:88`) hasher
`customData["episodeID"]`, men pakkens egen LOAD satte kun `fadedaiAttempt`/
`fadedaiRoute` (`CastLoading.swift:166`) — værtens `Playback.episodeID` var derfor
altid `nil` for egen afspilning, og fortsæt-positioner kunne ikke adskilles pr. episode.
**Rettet:** LOAD sætter nu `episodeID = FilmSiteSearch.episodeLabel(for: pageURL)`,
når siden er linkbar. Fortolkningen er efterprøvet i selvkritikken (10).

### K4 — Undertekstvalg var kun "første spor til/fra" ✅
`CastSubtitleSelection.toggled` brugte `availableText.first` (`FilmDialogue.swift:5`).
Dansk frem for engelsk kunne ikke vælges, selv om motoren kan (`setActiveTrackIDs`
bruges allerede ved rute-handoff). Lydspor kunne slet ikke vælges i UI.
**Rettet:** Menuen "Lyd og undertekster" på TV-fanen med tekstspor (inkl. "Fra") og
lydspor, flueben på aktive, via nye `selectTextTrack(id:)`/`selectAudioTrack(id:)`
i `CastRemoteControls.swift`, som bevarer den anden kategoris aktive spor.
Den gamle toggle er bevaret som fallback, når ingen sporliste kan læses.

### K5 — Telefonafspilning var en motor uden instrumenter 🔶
Ingen seek, position eller hastighed på iPhone — kun start via JS
(`playFilmOnPhone`, `CastBrowserWebView.swift:33`) og global pause. Ingen
`playbackRate` fandtes nogen steder i filmkoden.
**Delvist rettet:** `BrowserController.setPlaybackRate(_:)` (JS efter
`playFilmOnPhone`-mønsteret) + hastighedsmenu (0,5–2×) i browser-toolbaren ved
PiP-knappen. Seek/position på telefonen kræver en anden afspilningsarkitektur ➡️.

## Mellem

### M1 — Serif i Dark ✅
`FilmPlaybackSpotlight` brugte `.system(.largeTitle, design: .serif)`
(`AppScreens.swift:419`) — brud med det godkendte designsprog.
**Rettet:** `.default`-design.

### M2 — Fire usynkroniserede fremdriftssystemer ➡️
Se-listens manuelle set-markering, `PhoneFilmResume` (UserDefaults), pakkens
`savedCastPosition`/`resumePositions` og Fortsæt-kø/skjul-lister kan give tre
forskellige svar på "hvor langt er jeg?". Kræver én fælles kilde (08).

### M3 — Ingen hastighed, intet kvalitetsvalg, ingen AirPlay i Film 🔶
AirPlay findes kun i Musik. Hastighed er rettet (K5). Kvalitetsvalg kræver
proxy-omskrivning af HLS; skip intro kræver segmentmarkører, som ingen kilde
leverer ➡️ (08).

### M4 — Genforbindelse hænger på ét callback + polling ➡️
Kun `sessionManager(_:didResume:)` er implementeret (`WebCastiPhone.swift:126`);
ingen `didEnd`/`didFail`, ingen gemt enhedskontekst efter app-genstart.

### M5 — Designsystemet er en ø ➡️
Pakkens `Style`/`FilmTone` følger kun værtens palet via to AppStorage-strenge
(`"Normal"`, `"OLED Sort"`); skifter værten palet, følger Film ikke med.
Hardcodede dubletter: gradienten `0.30/0.76/0.94` findes både i
`FadedMediaActionFill` og `FilmPrimaryButton`; `.cyan`-tint i `RecentCastTile`.

### M6 — Berigelse kun ad omveje ✅
Episoder/spilletid blev først hentet manuelt i detaljesheetet, ikke ved tilføjelse
i `FilmViewingAdd`. **Rettet:** automatisk berigelse efter gem — TVmaze-match
(med årsvagt) + episoder til serier, Wikipedia-spilletid til film; asynkront efter
dismiss, fejl sluges tavst, posten blokeres aldrig. (Den skrøbelige optimistiske
låsning i `FilmViewingShelfStore.commit` og den løse anden store-instans i
`PhoneFilmCompanionView:459` er ikke rørt ➡️ 08.)

### M7 — Død kode i historiklaget ✅ (delvist)
`PhoneFilmResume.release(playerID:)` (`PhoneFilmHistory.swift:106`) havde 0 kaldere;
aktiv-afspiller-markeringen blev aldrig ryddet. **Rettet:** kaldes nu i
`playbackChanged`-handlerens nil-gren med den registrerede aktive afspiller.
Én-arg.-overloaden `latest(filmID:)` er stadig død ➡️ (08, oprydning).

### M8 — Ingen samlet sletning af filmdata ✅
Historiklisten var bevidst ikke-sletbar (`CastBrowserPage.swift:142`,
`allowsDelete: false`); `recentCasts`/`resumePositions` kunne ikke ryddes fra UI —
i strid med repoets egen sletteregel (`AGENTS.md` + `docs/DELETION-UX.md`).
**Rettet:** "Filmdata på denne iPhone" i Indstillinger med "Ryd historik" og
"Nulstil fortsæt-positioner", bekræftelses-alerts og præcis scope-tekst +
modelmetoderne `clearHistoryAndRecentCasts()`/`clearResumePositions()`.

### M9 — Største tilstandsmaskine er utestet ➡️
`FilmLaunchController` (341 linjer) og begge JS-skrabere har ingen tests;
60 eksisterende tests dækker kun ren logik.

## Lave

- `FilmLaunchPanel` viser maks. 6 kandidater uden "vis flere".
- Søgning trunkerer tavst ved 20 resultater.
- `VideoCard`s disabled-tilstand for "Cast til TV" kan aldrig forekomme
  (listen er forfiltreret).
- `FilmAppSpeech` kapper PC-oplæsning tavst ved 450 tegn.
- `DemoMovie.swift` er en testvideo-generator med vildledende filmnavn
  (eneste kalder er `MockAPI`) ➡️ omdøbning/sletning i 08.
