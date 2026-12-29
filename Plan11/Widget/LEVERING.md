# Plan 11 — Hjemmeskærms-widget (levering fra Muse, 29. dec 2026)

Bygget efter den godkendte spec (den rolige udgave: cover i centrum, ingen
kasser i kasser, én primær handling pr. række). Gren: `muse/qol-ret`.
**Kun statisk kontrol — intet er bygget eller enhedstestet.**

## Commits

1. **Grundlag:** `Shared/WidgetSnapshot.swift` (snapshot + delt store +
   intents) og pbxproj-ledning til alle nye filer.
2. **App-skriver:** `App/WidgetSnapshotPublisher.swift` + kroge i
   MusicPlayer, RenderActivityMonitor, HomeDashboard og MusicView.
3. **Visninger:** `Widgets/FadedHomeWidget.swift`, registrering i
   widget-bundtet og `Widgets/FadedAIWidgets.entitlements`.
4. Denne note.

## Hvad der er bygget

**Snapshot + store (`Shared/WidgetSnapshot.swift`, kompileres i app + widget):**
`WidgetSnapshot` (sangtitel/kunstner, cover-id, fremdrift, spiller, pcOnline,
pcLastSeen, afventerAntal, øverste afventende titel/kilde/tid, seneste
aktivitet + sang-id, updatedAt) og `WidgetSnapshotStore`, som læser/skriver
JSON i App Group **`group.dk.sweatcaster.ios.share`** — den gruppe, appen og
ShareExtension allerede har i deres entitlements. Coveret ligger som fil
(`fadedai-widget-artwork.jpg`) i gruppens container ved siden af.

**App-siden skriver fra ægte kilder:**
- Musik: `WidgetSnapshotPublisher.publishMusic` kaldes fra
  `MusicPlayer.refreshIsland()` (samme steder som Dynamic Island allerede
  opdateres: sangskift, play/pause, hvert 90. sek. under afspilning) og når
  Now Playing-coveret er hentet. Coveret er spillerens eget hentede billede
  (`widgetArtwork` i MusicPlayer, 240×240 JPEG) og skiftes kun, når det
  hører til den aktuelle sang — aldrig et forkert cover.
- Status: `publishStatus` kaldes fra `RenderActivityMonitor` lige efter
  Live Activity-sync (kun når monitoren er `enabled`). PC online fra
  `model.connected`; "sidst set" er appens egen sidst observerede
  online-tid (falder tilbage til `SongStudioSession.lastPCUpdate`).
  Afventer-tal + øverste punkt fra `PhoneAgentCoordinator.records` med
  samme filter/sortering som arbejdsdocken (`FadedWorkDockEntry.current` +
  `AgentWorkProjection.ordered`); titel = det ventende kalds overskrift,
  kilde = botnavn (hovedbotten vises som "FadedAI"). Seneste aktivitet =
  nyeste afsluttede sang på tværs af telefon- og PC-sangjobs (samme
  sammenlægning som SongActivityLink).
- Hver skrivning kalder `WidgetCenter.reloadAllTimelines()`; tidslinjen
  har desuden en 30-minutters sikkerhedsplan, og widgetten viser altid
  snapshotets "Opdateret kl.".

**Visninger (`Widgets/FadedHomeWidget.swift`, ét widget med 5 familier):**
- **Mellem:** cover i fuld højde (~40 %, radius 20) til venstre; højre
  spalte: PC-status øverst, "KØRER NU", titel 17 fed, kunstner,
  fremdriftslinje, nederst transportknapper + cyan pille "N afventer dig"
  (Link til `fadedai://assistant-work`). Ingen sang → "Ingen sang kører".
- **Stor:** musikrække (cover 58) med kontroller; tynd skillelinje;
  "AFVENTER DIG" + tal-badge og øverste punkt som én række; seneste
  aktivitet med "Afspil"-link til `fadedai://song/<id>`; skillelinje;
  hurtig start som 3 enkle ikon+tekst-kolonner (Ny sang / Spørg Young YN /
  Morgenoverblik); bund: PC-status + "Opdateret kl.".
- **Lille:** PC-status, stort afventer-tal (eller "Alt er klart"),
  sanglinje nederst.
- **Låseskærm:** accessoryRectangular (sang + PC-status) og
  accessoryCircular (afventer-tal), monokrom-venlige; titler er
  `.privacySensitive()` (også på mellem/stor).
- Farver præcis efter spec: gradient #20265C → #37297A → #552A84,
  cyan #39D5F0, grøn #35E0A1.

**Interaktion:**
- Play/pause + næste/forrige: `FadedMusicControl` (AppIntent i Shared,
  samme handler-mønster som `FadedCastControl`). Hovedappen installerer
  `handle` fra `WidgetMusicCommandReceiver` (kaldes i `MusicPlayer.init`),
  som kalder `MusicPlayer.toggle()/next()/previous()` direkte, når
  intentet udføres i appens proces. Udføres det i widget-udvidelsen,
  lægger det i stedet en tidsstemplet kommando i gruppen + en
  Darwin-notifikation; appen udfører kun kommandoer ≤ 15 sek. gamle
  (aldrig forsinket afspilning fra en gammel kommando). Ingen ny
  afspilningslogik nogen steder.
- Hurtig start: tre OpenIntents i Shared efter `OpenFadedAICamera`-
  mønsteret (sætter `spaces.shortcut`). "chat" og "morning-overview"
  fandtes i `Home.openShortcut` i forvejen. Til "song-studio" er der
  tilføjet én case i `HomeDashboard.openShortcut` (vælg Musik + sæt
  `fadedai.songStudio.request`) og én `onChange` i MusicView, som åbner
  det eksisterende Sangstudie-ark.
- **Godkend:** Knappen godkender bevidst IKKE fra widgetten. En widget-
  udvidelse kan ikke nå appens godkendelsesvej (koordinator/gateway lever
  i appens proces) uden at omgå den, og det må den ikke (T-1/T-2).
  I stedet er hele rækken et Link til `fadedai://assistant-work`, som
  åbner appen ved godkendelsen — pillen viser "Godkend", og det sidste
  tryk sker i appen gennem den normale godkendelsesvej.

## Codex-opgaver (projektopsætning — bevidst ikke gjort her)

1. **App Group på widget-target (påkrævet, før widgetten viser data):**
   `FadedAIWidgets`-target har i dag INGEN entitlements. Filen
   `Widgets/FadedAIWidgets.entitlements` er leveret med gruppen
   `group.dk.sweatcaster.ios.share` og lagt i Widgets-gruppen i pbxproj.
   Der mangler kun: `CODE_SIGN_ENTITLEMENTS = Widgets/FadedAIWidgets.entitlements`
   i widget-targetets Debug + Release, og at App ID'et
   `dk.sweatcaster.ios.widgets` har App Group-kapabiliteten slået til.
   Uden det læser widgetten sin egen tomme suite og viser ærligt den
   tomme tilstand. Appen og ShareExtension har allerede gruppen.
2. **Verificér på enhed:** hvilken proces `FadedMusicControl` udføres i
   fra hjemmeskærmen (handler-vejen vs. kommando-vejen). Begge veje er
   bygget og ender i MusicPlayer; kommando-vejen kræver, at appen lever
   (gør den under afspilning pga. audio-baggrund). Er appen helt lukket,
   udløber kommandoen efter 15 sek. i stedet for at fyre forsinket.
3. Snapshot-status skrives kun, mens `RenderActivityMonitor` er enabled
   (samme port som Live Activity: demo/privat studie skriver aldrig).
   Hvis hjemmewidgetten skal leve uafhængigt af Live Activity-
   indstillingen, så giv `publishStatus` sin egen port i HomePresentation.

## Ærlige forbehold

- Statisk kontrol alene: afbalancerede klammer og API'er tjekket mod
  widget-filens egne mønstre (StaticConfiguration, containerBackground,
  AppEnum-parametre som FadedCastControl/FadedCameraTarget). Ikke bygget.
- Fremdriften i widgetten er positionen ved sidste publicering
  (sangskift/play-pause/90-sek.-tick), ikke et live ur — "Opdateret kl."
  på den store widget siger det ærligt.
- Øverste afventende titel er det ventende værktøjskalds overskrift
  (samme tekst som godkendelseskortet i appen). Den er markeret
  `.privacySensitive()`, så den skjules på låseskærmen.
- pbxproj er rettet i projektets eget sekventielle ID-mønster
  (nye objekter 5AA–5B1): WidgetSnapshot.swift i app + widget,
  WidgetSnapshotPublisher.swift i app, FadedHomeWidget.swift i widget.
