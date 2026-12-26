# 11 — Cinejoy og biblioteksprofiler

Brugerbeslutning under runden: Film-oplevelsen bygges op omkring **Cinejoy**,
biblioteksoversigten får premium-kort i stedet for site-screenshots, og hvert
tilknyttet bibliotek får sin egen levende "profil"-forside i det godkendte design.
Cinejoy-skitsen i 04 er brugerens godkendte designreference.

Kode-commit: `eaea083` på `muse/film` (oven på `0e86f5f`).
FMHY-opfølgning: kode-commit `2177e4a` på `muse/film` (se §9).

## 1. Bibliotekerne i koden (fuld liste)

Fundet i `CastAppModel.init` (`WebCastiPhone.swift:384-404`) — standardbogmærke
plus startpakken `castbrowser.fmhyStarterBookmarksV1`:

| Bibliotek | URL | Type | Profil-status |
|---|---|---|---|
| Cinejoy | https://cinejoy.pk/ | Titelkatalog | ✅ Fuld profil (se §3) |
| Movy | https://www.movy.sx/ | Titelkatalog | 🔶 Generisk profil aktiveret (§4) |
| PopcornMovies | https://popcornmovies.ac/ | Titelkatalog | 🔶 Generisk profil aktiveret (§4) |
| 7Movies | https://7movies.ac/ | Titelkatalog | 🔶 Generisk profil aktiveret (§4) |
| Atlantic | https://atlantic.st/ | Titelkatalog | 🔶 Generisk profil aktiveret (§4) |
| FMHY Video | https://fmhy.net/video | Linkregister, intet titelkatalog | ✅ Register-profil (se §9) — egen form til et register: kategorier + funktionsmærker, hentet levende |
| P-Stream Forks | https://fmhy.net/video#p-stream-forks | Anker på FMHY, samme side | ✅ Åbner samme register-profil (P-Stream Forks er en kategori på siden) |
| Vidora | vidora.ac (embed-ruter) | Afspiller, ikke et bibliotek | ⛔ Ingen profil — bruges via "Åbn filmlink" som i dag |

## 2. Den genbrugelige profil-skabelon

Ny fil: `Dependencies/CastBrowser/Sources/CastBrowserFeature/LibraryProfile.swift`
(835 linjer; pakkens target er mappebaseret i Package.swift, så filen er med
automatisk — ingen manifestændring).

- **`LibrarySite`** — de fem katalogbiblioteker med hjem-URL og accentfarve.
  FMHY/P-Stream/Vidora er bevidst udeladt (se tabellen).
- **`LibraryProfileStore`** — henter bibliotekets forside LEVENDE ved brug i en
  skjult WKWebView med ikke-persisterende datalager. Det er præcis
  `FavoritePreviewStore`s eksisterende mønster, udvidet med: afventning af
  JS-rendering (polling i op til ~14 forsøg), rulning gennem siden undervejs
  (siderne bygger rækker dovent), og strukturbaseret udtræk via JavaScript:
  katalogkort = ankre med plakatbillede, grupperet under nærmeste forudgående
  overskrift. Timeout 30 sek.; bedste resultat beholdes.
- **Validering i Swift, aldrig i JS alene:** Cinejoy-titler skal bestå den
  eksisterende `FilmSiteSearch.canLinkPage` (kun ægte `/movie/`- og
  `/series/`-ruter); øvrige biblioteker skal bestå `canUsePage` + mindst to
  stisegmenter. Rating/år parses kun fra kortets egen tekst; titel fra
  billedets alt-tekst eller kortets første tekstlinje. Et kort uden ægte
  titel udelades — der opfindes intet.
- **Visning:** `LibraryProfileContent` (hero med sitets eget baggrundsbillede
  og egen "#N på Cinejoy i dag"-label, sektionsrækker med plakater + rating/år,
  Top 10-række med store rangtal), `LibraryProfileView` (profil-sheet pr.
  bibliotek), `LibraryDetailView` (detaljer, se §3), `LibraryBrandCard`
  (oversigtskort, se §5).

## 3. Cinejoy-profilen (fuld)

- **Forsiden** (`HomeScreen`) viser nu under "Se videre"/"Senest på TV":
  Cinejoy-hero, provider-chips, genre-chips og alle hentede sektionsrækker
  (Top 10, Trending Movies, Trending Series, temasamlinger — som sitet selv
  navngiver dem). Indholdet er sitets eget og skifter med sitet.
- **Udbydere:** chips med TMDB watch-provider-ID'er verificeret på det levende
  site 2026-12-26: Netflix 8, Prime Video 9, Apple TV+ 350, Hulu 15,
  HBO Max 1899, Paramount+ 2303, Peacock 386, Starz 43, MGM+ 34, Pluto TV 300.
  Åbner `cinejoy.pk/provider/{id}` via den eksisterende `model.open`.
- **Genrer:** chips efter sitets eget mønster `cinejoy.pk/movies?genre={slug}`
  (Action, Comedy, Horror, Thriller, Drama; mønsteret er verificeret for
  action/comedy, de øvrige følger samme form — se selvkritik).
- **Detaljesiden:** tryk på en titel åbner `LibraryDetailView`: stort
  baggrundsbillede, titel, rating/år/spilletid, genre-chips og beskrivelse —
  beriget LEVENDE fra titlens egen Cinejoy-side (og-meta + sidens genre-links,
  samme skjulte webview-mønster). "Afspil på Cinejoy" åbner titlens side via
  `model.open`, hvor den eksisterende video-finding og casting overtager.
  Ingen titel kan åbne en forkert side: kortets URL er titlens egen href fra
  forsiden, valideret mod `canLinkPage`.
- **Søgning** er uændret: den eksisterende Cinejoy-søgning
  (`FilmSiteSearch.directURL` → `/search/[query]`) viser allerede resultater.

### Hvad det levende site viste (kortlægning 2026-12-26)

Forsiden har ~19 sektioner (hero, Browse by Provider med 21 udbydere, Top 10,
Christmas Movies, Trending Movies/Series à 20, Movies/TV Series on [provider],
Award Winning, Top Rated, Oscar Nominees, tema-lister). ID'er i
`/movie/{id}-…` er TMDB-ID'er; plakater/baggrunde kommer fra image.tmdb.org.
Sitet er en SvelteKit-app: rå server-fetch returnerer kun en tom skal —
derfor er webview-udtræk (som appen allerede bruger til videofinding og
favorit-previews) den eneste pålidelige vej uden ny backend. Detaljesider
indeholder genrer, år, spilletid, rating, beskrivelse, cast m.m.

## 4. De øvrige katalogbiblioteker (generisk profil)

Movy, PopcornMovies, 7Movies og Atlantic er aktiveret i samme skabelon med
det generiske udtræk (ankre med plakat + overskriftsgruppering, `canUsePage`-
validering). Ærlig status:

- Deres DOM kunne **ikke verificeres herfra** (levende fetch af movy.sx
  fejlede på resolver-niveau; tekstfetch kan ikke vise JS-renderet DOM).
- Mekanismen er sikker i begge retninger: finder udtrækket ægte katalogkort,
  vises de; finder det ingen, viser profilen en ærlig tom tilstand med
  "Åbn i browser" — aldrig opdigtet indhold.
- Om deres rækker reelt fyldes, afgøres først af en enhedstest (Codex-opgave §7).

## 5. Biblioteksoversigten (Overblik)

Bogmærke-gitteret på `HomeScreen` bruger ikke længere site-screenshots til
bibliotekerne: `FavoriteTile` (med `FavoritePreviewStore`-screenshots —
Cinejoy blank/hvid, 7Movies/Atlantic sorte) er for de fem katalogbiblioteker
erstattet af `LibraryBrandCard`:

- Bibliotekets egen accentgradient + monogram, eller — når Cinejoy-feed'et
  allerede er hentet — en collage af de første plakater fra sitets egen forside.
- Tryk åbner bibliotekets profil; contextMenu bevarer "Åbn i browser" og
  "Fjern favoritside" (samme handlinger som før).
- Øvrige bogmærker (inkl. FMHY) beholder `FavoriteTile` uændret.

Brugeren har set og godkendt den nye oversigt ("Det ser så meget bedre ud").

## 6. Scores (tillæg til 03)

| Side | Før Cinejoy-fasen | Efter | Note |
|---|---:|---:|---|
| Overblik / filmforside | 72 | **84** | Levende Cinejoy-hero + rækker, provider/genre-chips, nye bibliotekskort. Ikke enhedstestet; udtrækkets dækning på enheden er den åbne risiko. |
| Biblioteksprofil (ny) | fandtes ikke | **80** | Skabelon + Cinejoy fuld; øvrige biblioteker generiske (uafklaret DOM). |
| Cinejoy-detalje (ny) | fandtes ikke | **78** | Berigelse fra og-meta/genre-links; cast og spilletid struktureret tekst er ikke med i denne version. |

Nyt samlet snit for området: **78/100** (før runden: 67). Forsiden kan først
komme over 90, når udtrækket er verificeret på en iPhone, og de strukturelle
Codex-opgaver (K1/M2/M5) er løst.

## 7. Codex-opgaver (tillæg til 08)

1. **Enhedstest af udtrækket:** Verificér på iPhone, hvilke sektioner
   Cinejoy-feed'et reelt får med (doven rendering under folden er den kendte
   risiko), og om de fire generiske biblioteker fylder deres profiler.
   Justér evt. ventetider/rulletrin i `LibraryProfileStore`.
2. **TMDB-vejen (den robuste fremtid):** Cinejoy-ID'er er TMDB-ID'er, og sitet
   selv bygger på TMDB API + egne lister (lists2.wing.st). En backend med
   TMDB-nøgle kan levere hero/Top 10/trending struktureret uden webview —
   kræver nøgleaftale og er derfor ikke bygget her.
3. **Collage til alle bibliotekskort:** I dag får kun Cinejoy plakater på
   oversigtskortet (dets feed hentes på forsiden). Øvrige biblioteker kan få
   collage, hvis deres profil-feed caches ved første åbning.
4. **Detalje-dybde:** Cast, instruktør og episodes for serier findes på
   Cinejoys detaljesider, men kræver DOM-kendskab fra en renderet side —
   udvid `LibraryDetailStore` efter enhedstest.
5. **Sektions-prioritering:** "Movies on [provider]"-rækker har udbydernavnet
   i et logo, ikke i overskriftsteksten; på enheden kan rækkenavne derfor være
   ufuldstændige. Løs evt. ved at læse logoets alt-tekst.
6. **Konvergér kortudtrækket:** Pakken har allerede et JS-kortudtræk til
   søgeresultater — `FilmSearchResults.js` (synlige `a[href]`, titel/plakat/år
   fra kort) med Swift-validering i `FilmSearchResult.validated(_:query:site:)`
   (`FilmPlaybackRequest.swift:109`). Profil-udtrækket i `LibraryProfileStore`
   er bygget som et søster-mønster (samme webview-teknik, men med sektioner,
   hero og rating ovenpå) i stedet for at udvide det eksisterende. Saml de to:
   ét delt kortudtræk + én validering, så søgning og forsider ikke driver fra
   hinanden, næste gang et site ændrer DOM.

## 8. Selvkritik — Cinejoy-delen

- **Ingen opdigtede data:** Gennemgået kort for kort i koden — titel, plakat,
  rating, år og hero-label kommer udelukkende fra sitets renderede DOM;
  provider-ID'er og genre-mønster er verificeret på det levende site i dag.
  Eneste skønsdel: genre-slugs for Horror/Thriller/Drama følger det
  verificerede action/comedy-mønster uden separat verifikation; en forkert
  slug åbner blot en katalogside i browseren, den viser aldrig falske data.
- **Alle kort åbner den konkrete titel:** Kortets handling bruger kortets egen
  validerede href — der konstrueres ingen URL'er ud fra titler eller ID'er.
- **Kendte svagheder:** (a) Udtrækket afhænger af sitets DOM-struktur
  (overskrifter + ankre med billeder); en site-redesign kan tømme feed'et —
  fejlen er synlig (tom tilstand), ikke tavs. (b) Overskriftsgruppering kan
  placere en titel i nabosektionen, hvis en sektion mangler overskrift.
  (c) Plakat-collagen på Cinejoy-kortet opdateres først ved næste render af
  forsiden, da `posterPreview` er en beregnet property, ikke `@Published`.
  (d) To skjulte webviews (forside + detalje) kan køre samtidig; begge er
  ikke-persisterende og frigives ved afslutning.
- **Balance/signaturer:** `LibraryProfile.swift` og `AppScreens.swift` har
  samme parentes-delta (0,0,0) som før; alle brugte symboler
  (`FilmSiteSearch.canLinkPage/canUsePage/host`, `model.open/removeBookmark`,
  `MediaArtwork`, `Style`, `filmSurface`, `filmPresentation`) er verificeret
  mod pakken. Ingen kompilering, ingen enhedstest — som resten af runden.
- **Parallel struktur (opdaget i efterfølgende kodekortlægning):**
  `FilmSearchResults.js` + `FilmSearchResult.validated` fandtes allerede som
  kortudtræk til søgning. Profil-udtrækket genbruger webview-mønsteret og
  `FilmSiteSearch`-valideringen, men ikke selve JS-udtrækket — det er en
  parallel struktur, som genbrugsreglen siger, man skal undgå. Funktionelt
  dækker det mere (sektioner/hero/rating), men konvergens er noteret som
  Codex-opgave §7.6 i stedet for at blive fortiet.

## 9. FMHY-registerprofilen (opfølgning, kode-commit `2177e4a`)

Brugeren delte selv det officielle link (https://fmhy.net/video) og bad om,
at FMHY fik samme premium-behandling som de øvrige biblioteker. FMHY er
ikke et katalog med plakater — det er et kategoriseret linkregister over
streaming-sites med funktionsmærker. Derfor fik det ikke en plakatprofil i
runde 02, men nu sin egen form, der passer til indholdet:

- **`FMHYRegisterStore`** henter registeret LEVENDE ved åbning i en skjult
  WKWebView med ikke-persisterende datalager — samme mønster som
  `LibraryProfileStore`/`FavoritePreviewStore`. Polling i op til 10 forsøg,
  det fyldigste resultat beholdes, timeout 30 sek. Der gemmes intet.
- **Udtræk (JS, strukturbaseret):** H2/H3-overskrifter på siden er
  kategorierne (Stream Aggregators, P-Stream Forks, Dedicated-Server,
  Multi-Server m.fl.); hvert topniveau-`<li>` er én registerpost, hvis
  første links er sitet selv (plus navngivne spejle, der deler postens
  mærker, præcis som FMHY grupperer dem). Links til community-/statussider
  (Discord, Telegram, Reddit, GitHub, Rentry) afslutter sitets egne links;
  nummererede spejllinks springes over.
- **Validering og mærker i Swift, aldrig i JS alene:** vært ≠ fmhy.net,
  navn 2–60 tegn, og posten skal have mindst ét kendt mærke for at tælle
  som et site — prosa-links på siden bliver aldrig til sites. Mærkerne
  parses kun fra teksten efter postens første " - " og kun fra et fast
  ordforråd, som er FMHY's egne: opløsning (4K/1080p/720p/480p),
  "Dual Audio", "Undertekster" (External Subs), "Reklame til/fra"
  (Ad-Toggle), "Ingen popups" (Popup/Pop up + Redirect Free). Et mærke
  vises kun, når FMHY selv anfører det.
- **"Dine biblioteker" øverst:** Brugerens egne biblioteker fremhæves i en
  egen sektion, når registeret anfører dem. Genkendelsen sker på
  registerets egne sitenavne mod `LibrarySite.catalogs` — ikke på domæner,
  for FMHY anfører bl.a. Movy som movy.sc, PopcornMovies som
  popcornmovies.st og 7Movies som 7movies.mn. Favoritter åbner deres egen
  biblioteksprofil, uanset hvor i registeret de trykkes; alle øvrige sites
  åbner i Browser-fanen via `model.open`.
- **Oversigten:** fmhy.net-bogmærker (FMHY Video og P-Stream Forks) viser
  nu `FMHYRegisterCard` (accentgradient + monogram, samme form som
  `LibraryBrandCard`) i stedet for screenshot-flisen; contextMenu bevarer
  "Åbn i browser" og "Fjern favoritside".
- **Ærlig tom tilstand:** Kan registeret ikke læses, viser profilen
  "Registeret kunne ikke hentes" med "Prøv igen" og "Åbn i browser" —
  aldrig opdigtede sites eller mærker.

### Verifikation og selvkritik — FMHY-delen

- Sidens struktur er verificeret mod det levende site 2026-12-26:
  kategorierne og alle fem bruger-biblioteker står i Stream Aggregators
  med de mærker, profilen viser. Selve DOM-udtrækket (`.vp-doc`-container,
  overskrift + `<li>`-struktur) kan først bekræftes på en enhed — samme
  åbne risiko som katalogudtrækket i §7.1, og den hører med i Codex'
  enhedstest. Ingen kompilering, ingen enhedstest — som resten af runden.
- Kendte svagheder: (a) En registerpost helt uden kendte mærker (kun
  fritekst-note) udelades — fejlen er fravær, aldrig opfundet indhold.
  (b) Navngivne spejle i samme post deler postens mærker; det er FMHY's
  egen gruppering, men et spejl kan i praksis afvige. (c) Loft på
  14 kategorier og 60 poster pr. kategori holder profilen rolig; det
  fulde register er længere og læses i browseren.
- Sletning: Profilen opretter og gemmer intet (ikke-persisterende
  webview), så repoets sletteregel udløses ikke; den eksisterende
  "Fjern favoritside" på kortet er bevaret uændret.
