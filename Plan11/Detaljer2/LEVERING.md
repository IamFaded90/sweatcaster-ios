# Detaljer 2 — Muse's andel af Det store detalje-tjek (29. dec 2026)

Gren: `muse/qol-ret` · Baseline: `fee4491` · Kun app-lag, kirurgiske ændringer, eksisterende mønstre genbrugt. **Kun statisk kontrol** — intet kompileret eller enhedstestet.

Arbejdsdeling (mod dobbeltarbejde): Codex tager via issue #7 VoiceOver i videoværktøjerne, ChatView-labels/lineLimit, plads-tjek i download-motoren, fælles fejlvisnings-hjælper og evt. bekræftelsesflow i CastBrowser. Punkterne 9 (hjælp til nye brugere) og 10 (navigations-gendannelse) er droppet efter brugerens ønske og er **ikke** rørt.

## Punkt 1 — Succes-haptik flere steder ✅ (commit `b77cb8a`)

Den delte `FadedHaptics.success()` (UIFeedbackViews.swift, styret af `qolHaptics`) kaldes nu også ved:

- **Arkade — gem/lås af navngiven plads:** `ArcadeView.runMutation` har fået en valgfri `onSuccess`-krog, der kun kaldes, når mutationen lykkedes. Den bruges ved "Gem navn" (omdøb plads) og ved lås/lås-op af en plads. Øvrige mutationer (slet, gendan, fortsæt-position) er bevidst ikke koblet på.
- **Lydværksted — mix gemt:** "Gem i Mit bibliotek" går nu gennem visningens `saveMixFromView()`, som kun giver haptik, når modellen bagefter melder "Gemt i Mit bibliotek." — altså ikke ved fejl.

## Punkt 2 — Rå fejl i RoomWorksView ✅ (commit `6d458d2`)

De to steder i `RoomWorkHub`, hvor `notice = error.localizedDescription` blev vist helt råt, har fået dansk ramme efter appens mønster:

- `load`: "Rummet kunne ikke indlæses. " + detaljen
- `change`: "Ændringen kunne ikke gemmes. " + detaljen

## Punkt 3 — Advarsel ved ugemt mix i lydværkstedet ✅ (commit `740a6ac`)

Valgt løsning (den enkleste ærlige, koden bærer):

- **Dirty-definition:** Et færdigt mix (`bench.result != nil`), der ikke er gemt i Mit bibliotek. Om et resultat er gemt, afgøres af to signaler: modellens egen gem-besked ("Gemt i Mit bibliotek.") og visningens `savedMixResult`-stempel, som sættes ved vellykket gem fra visningen. Skyder-værdierne selv bor i den delte model og overlever, at arket lukkes — det er det færdige mix som arbejdsfil, der er ugemt, så advarslen gælder præcis det.
- **Luk-knappen** spørger først ved ugemt mix: dialogen "Gem mixet først?" med **Gem i Mit bibliotek** (gemmer og lukker kun ved succes), **Luk alligevel** (destruktiv) og **Bliv** (annullér).
- **`.interactiveDismissDisabled(unsavedMix)`** spærrer swipe-lukning, mens mixet er ugemt.
- Selve mix-/gemmelogikken i modellen er ikke ændret.

## Punkt 4 — Tom tilstand i CastBrowser ✅ (commit `26faab7`)

Pakken havde allerede sit eget tom-tilstand-mønster, `EmptyCard` (FilmSurface-sprog), brugt ved tomme favoritter og tom videoliste. Det tydeligste sted uden nogen tilstand var **Overblikkets historik**: ved tom `recentCasts` forsvandt begge hylder ("Se videre"/"Senest på TV") tavst. Nu vises samme `EmptyCard` dér: "Din historik starter her" med vejledende tekst. Rent visuelt, ingen dataændringer, ingen App-komponenter importeret.

## Punkt 5 — "Låst"-knappen på Cast-fjernbetjeningen ✅ (commit `26faab7`)

`RemoteScreen`s "Låst"-knap (AppScreens.swift) havde tom handling; kun langt tryk låste op. Nu sætter et almindeligt tryk `showUnlockHint`, som viser pakkens dialogmønster (`.alert` som i CastBrowserScreen): "Betjening låst — Hold knappen nede for at låse op". Langt-tryk-oplåsningen er uændret.

## Forbehold

- Kun statisk kontrol: klamme-/parentesbalance er verificeret i alle ændrede filer, og API'er er kun dem, filerne/pakken allerede bruger. Intet er bygget eller prøvet på enhed.
- **Punkt 5 bør ses efter ved første build/enhedstest:** samspillet mellem knappens nye tryk-handling og `.onLongPressGesture` på samme knap. Mønsteret (tryk = handling, langt tryk = gestus) er standard SwiftUI, men hvis tryk-handlingen mod forventning også udløses efter et langt tryk, vil dialogen poppe op lige efter oplåsning — så skal feedbacken i stedet lægges på en separat gestus.
- **Punkt 3:** `unsavedMix` er visningstilstand + modellens beskedtekst. Gemmer brugeren mixet fra et andet sted end denne visnings knap, eller ændrer en anden handling `notice` bagefter, kan dialogen i værste fald spørge én gang for meget — den sletter aldrig noget og blokerer ikke gemning.
- L03 er foran grenen; der var ingen konflikttegn i de ændrede filer, men Codex bør vente eventuelle flettekonflikter ved integration, især i `AppScreens.swift` og `MusicWorkbenchView.swift`.
