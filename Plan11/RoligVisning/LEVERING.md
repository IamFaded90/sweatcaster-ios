# Rolig visning i musikafspilleren — levering

**Gren:** `muse/qol-ret` · **Udgangspunkt:** head `93d3f9d` (verificeret via list_commits før arbejdet)
**Omfang:** Kun app-lag, kun musikafspilleren. Ingen afspilningslogik ændret, intet slettet.

## Hvad der er bygget

1. **Ny visningstilstand i `App/MusicPlayingView.swift`**
   - **Fuld** (standard): den eksisterende afspiller, fuldstændig uændret — statusboble, cover, bølgeform, tidslinje, transport, kø-valg, sovetimer, sangtekst, beskeder og køliste i samme ScrollView som før.
   - **Rolig** (ny): fast, centreret kolonne **uden rulning** med KUN:
     - stort cover med titel + kunstner (genbruger den eksisterende `artwork(...)`-visning),
     - tidslinje (genbruger eksisterende `seekControls(...)`),
     - transport med forrige / play-pause / næste (genbruger eksisterende `playbackControls(...)` med ny standardparameter `calm: true`, som kun skjuler favoritknappen i Rolig — shuffle/repeat findes som hidtil i Fuld via `MusicDarkTransport`/`queueOptions`).
   - Ingen bølgeform, kø-valg, sovetimer, sangtekst, køliste eller statusboble i Rolig.

2. **Fuld/Rolig-vælger øverst i afspilleren**
   - Lille segmenteret glaspille (`fadedGlassSurface` + kapsel-markering af det aktive valg, samme mønster som resten af appen), synlig i begge tilstande, så man altid kan skifte tilbage. VoiceOver: label "Afspillervisning", hver knap med `.isSelected` på det aktive valg.
   - Valget gemmes og huskes: ny nøgle `AppStorageKeys.qolMusicCalmView` (`"qol.musicCalmView"`, Bool, standard Fuld) i `App/AppStorageKeys.swift` — samme mønster som `qolReduceMotion`.

3. **Ro respekteres**
   - Rolig har ingen ScrollView og ingen nye animationer; coverets eksisterende skalering/overgang følger som hidtil `reduceMotion`/`calmMotion` (`qolReduceMotion`). Rummelige afstande (VStack spacing 30, luft over/under via Spacers).

## Bevidst ikke rørt

- `MusicPlayer` og al afspilningslogik — transportens knapper kalder de samme metoder som før (`previous()`, `toggle()`, `next()`), med samme disabled-betingelser.
- `MusicDarkTransport` (bruges fortsat i Fuld i Faded-temaet) og `MusicView.swift`.
- Ingen signaturer i delte typer er ændret; eneste signaturtilføjelse er en privat funktion i samme fil med standardparameter (`playbackControls(_:calm:)`), så alle eksisterende kald er uændrede.
- Kø-tom-tilstanden ("Køen er tom") er uændret; vælgeren vises kun, når et nummer spiller.

## Ærlige forbehold

- **Kun statisk kontrol:** klamme-/parentesbalance tjekket i begge ændrede filer, diff gennemlæst mod grenens original. Intet er kompileret eller enhedstestet.
- Modifierne `.task`/`.onChange`/navigation/sheet/toolbar hang før på ScrollView og hænger nu på den omgivende VStack (samme NavigationStack) — funktionelt ækvivalent, men bør ses efter ved første build.
- Grenens `MusicPlayingView.swift` stemmer i de læste afsnit med L03-kopien på PC'en; L03 er dog samlet set 35 filer foran grenen, så Codex bør vente eventuelle flettekonflikter ved integration, hvis L03 har nyere lokale rettelser i netop denne fil.
