# Plan 11 — Filmløft: filmhylderne i det godkendte Faded-look

**Gren:** `muse/qol-ret` (fortsættelse af QoL-/detaljerunden) · **Type:** Kun udseende — ingen adfærds-, data- eller tekstændringer · **Kontrol:** Statisk (klammebalance, ingen nye symboler/afhængigheder) — ikke kompileret eller enhedstestet.

Brugeren godkendte før/efter-skitsen (flade grå hylder → Faded Dark med blå→lilla glas, cyan accenter, hero og glaskort) den 29. dec.

## Kortlægning (hvor hylderne faktisk bygges)

Filmforsiden er pakken CastBrowsers `HomeScreen` ("Overblik"), som samler: afspilnings-spotlight, søgning, **"Min liste" + App'ens `FilmViewingStrip`** (hero + hylderne "Film"/"Serier" fra se-listen), historikhylderne **"Se videre"/"Senest på TV"** (`RecentCastTile`), Cinejoy-kataloget (`LibraryProfileContent` med egen hero + plakathylder), genveje og favoritter. Baggrunden er allerede pakkens `FilmBackground`/`FilmCanvas` (blå glasrøg) — det var kortenes og flisernes flade flader, der brød looket.

## Løftet (pr. visning)

### `App/EntertainmentView.swift`
- **`FilmViewingStrip.card(...)`** (se-listens hyldekort på forsiden): flad `palette.raised`-flade + kantstreg → **`.fadedGlassSurface(radius: 19)`** — designsystemets godkendte glas (glint-kant i mørk Faded, blød skygge i lyst tema, materialefallback før iOS 26, faste flader ved reduceret gennemsigtighed/OLED).
- **`FilmShelfProgress`**: serie-fremdriften (`ProgressView` med ægte set/afsnit-tal) har fået **`.tint(palette.cyan)`**, så fremdriftslinjen er cyan som på skitsen. Gælder under hero, på kort og i detalje-arket.
- **Film-arkene** (`FilmViewingShelfView` "Min se-liste", `FilmViewingAdd` "Tilføj titel", `FilmViewingDetails`): alle 16 `.museRowSurface()` → **`.listRowBackground(FadedContentMaterial(radius: 0, tint: palette.raised))`** (det godkendte Faded-materiale fra `FadedCard`/`fadedGlassSurface`; radius 0, fordi listen selv giver rækken sin form, som den gamle flade også gjorde), og alle 3 `.musePageSurface()` → den direkte Faded-sidebehandling **`.scrollContentBackground(.hidden)` + `FadedBackground(variant: .pages)` + `.tint(palette.cyan)`**. Det parallelle muse-overfladesystem bruges ikke længere nogen steder i filmområdet i App'en.

### `Dependencies/CastBrowser/Sources/CastBrowserFeature/AppScreens.swift`
- **`RecentCastTile`** ("Se videre"/"Senest på TV"): plakatfladens flade `Style.raised`-rektangel (radius 9) + tynde muted-kant → pakkens eget **`FilmSurface(radius: 12)`** (glas/materiale med gradientkant og tilgængelighedsfald tilbage) + **blød skygge**. Den ægte fremdriftslinje (gemt position/varighed, cyan på sort pille) var der allerede og er urørt.

### `Dependencies/CastBrowser/Sources/CastBrowserFeature/LibraryProfile.swift`
- **`LibraryHeroView`** (katalog-heroen): diskret hvid kantstreg (0,15) + blød skygge over den eksisterende radius-22-klipning — glasramme-følelse uden at røre indhold eller "Se mere"-affordance.
- **`LibraryPosterCard`**: plakatradius 10 → 12 + blød skygge, så kataloghyldernes kort løftes fra baggrunden som på skitsen.

## Bevidst ikke gjort (og hvorfor)

- **Ingen ny hero bygget:** Forsiden har allerede to ægte heroer i datavejen — `FilmViewingStrip`s cinematiske første titel (stor plakat, gradient, titel, FadedPrimaryButton) og pakkens `FilmPlaybackSpotlight`/`LibraryHeroView`. De er beholdt og kun poleret (cyan fremdrift hhv. kant/skygge). Ingen falsk hero med opfundet indhold.
- **Ingen fremdriftslinje på filmkort fra se-listen:** `PhoneFilmLibrary.Entry` har ingen varighed for film (kun `movieWatchedAt`), så en brøk kan ikke beregnes ærligt. Serier viser den ægte set/afsnit-fremdrift (nu cyan). Film viser fortsat kun "Set"-mærket. → **Codex-punkt:** kræver varighed i resume-data (samme M2-forudsætning som Film #20).
- **`FilmViewingStrip`s hero-billede og destinationsfliser** (Arkade/Gamingklip) er urørte — de bruger allerede artwork + gradient i Faded-sproget.
- **Søgefeltet og `ConnectionCard`/`FavoriteTile`/`EmptyCard`** bruger allerede `filmSurface` — urørte.
- Ingen tekster, trykflader, funktioner eller data er ændret; kun farver/flader, hjørner, skygger og fremdriftens tint.

## Forbehold

- **Kun statisk kontrol.** Intet er kompileret eller kørt på enhed. `fadedGlassSurface` sætter `contentShape` på kortcontaineren (de indre knapper beholder deres egne trykflader) — bør ses efter ved første build/enhedstest.
- **L03 på PC'en er 35 filer foran grenen.** De tre ændrede filer er læst fra grenen og er internt konsistente med grenens øvrige filmkode (bl.a. QoL-rundens Film #7-chips i `AppScreens.swift`); om L03 har nyere lokale versioner af netop disse tre filer, er ikke verificeret herfra — Codex bør vente eventuelle flettekonflikter ved integration, især i `AppScreens.swift`.
- Muse-fladerne findes stadig i resten af App'en (110+ steder) — dette løft fjerner dem kun fra filmområdet, som aftalt.
