# 05 · Implementerede forbedringer — Fase 2-punkterne i detaljer

**Fælles status for pkt. 1–8:** implementeret og statisk kontrolleret
(parentesbalance + diff-gennemlæsning på tværs af data-, spiller- og
UI-holdet + koordinator). **Intet er kompileret eller funktionstestet.**
Filer: `App/ArcadeCatalog.swift`, `App/ArcadeLibrary.swift` (dataholdet),
`App/ArcadePlayer.swift` (spillerholdet), `App/ArcadeView.swift` (UI-holdet).

Udgangspunktet er fase 1-planens 8 punkter (`00-sammendrag-og-plan.md`).
Punkt 5 og 8 er slået sammen med beslægtede leverancer nedenfor; FADED-
omslaget fra planens ånd er **ikke** bygget (se pkt. 9).

---

## 1. Arkade-indstillingsside — implementeret, statisk kontrolleret
`ArcadeSettingsView` i `ArcadeView.swift`, åbnet fra ny gearknap
("Arkadeindstillinger") ved siden af info-knappen på forsiden:
- **Controllerprofiler for alle 7 konsoller** (segmented picker bundet til
  `ArcadeConsoleProfiles.layout/set`, "Nulstil" pr. konsol) + ærlig tekst:
  profiler gælder eksterne controllere; spillenes egne valg bevares.
  **Forsidens konsol-profilkort er bevaret uændret** — siden samler, den
  flytter ikke.
- **Bibliotek:** antal spil; samlet målt spilletid (sum af
  `playedSeconds`, kun vist hvis > 0, ellers "Måles fra næste spil");
  lagerforbrug for Arkade-mappen, beregnet asynkront i `.task`
  (FileManager-ressourceværdier under `ArcadeStorage.shared.root`,
  `ByteCountFormatter`; fejl/manglende mappe → "ukendt").
- **Visning:** "Kun favoritter"-toggle på samme `@AppStorage`-nøgle
  (`fadedai.arcade.favoritesOnly`) som forsiden.
- **Om:** "Open source-licenser" → egen sheet med den eksisterende
  `ArcadeCredits`.

## 2. Navngivne gemmepladser med backups og promote — implementeret, statisk kontrolleret
Data: `ArcadeNamedSave` i `ArcadeCatalog.swift`; metadata i `slots.json`
i spillets mappe (atomisk `writeAsset`); state/miniature som
`slot-<id>.state` / `slot-<id>-thumbnail.json` med samme dato+størrelse-
binding som de faste pladser.
- **CRUD i detaljen:** opret sker i spilmenuen (se pkt. 3); i detaljen:
  omdøb (alert med tekstfelt; tomt navn → "Navnløs position"), lås/lås op,
  slet med præcis omfangstekst (confirmationDialog). `updatedAt` røres
  bevidst ikke af omdøb/lås — den betyder "state sidst skrevet" og styrer
  sorteringen.
- **Sletning (husregel om synlig, præcis sletning):**
  `deleteNamedSave` fjerner metadata-posten, state-filen, miniaturefilen
  og **alle** pladsens backups (ud over 1–3 scannes præfikset
  `slot-<id>-backup-` i mappen). Andre pladser, resume/checkpoint, ROM
  og klip røres ikke. Metadata persisteres først, filer fjernes derefter.
- **Roterende backups (3):** `ArcadeStorage.rotateBackups` kaldes af
  spilleren **før** overskrivning af en eksisterende plads-state og af
  checkpoint; nuværende state → backup 1, 1 → 2, 2 → 3, gammel 3 slettes.
  Alle backup-fejl ignoreres med `try?` — en backup-fejl blokerer aldrig
  en gemning. Resume roteres ikke.
- **Gendannelse:** `restoreNamedSaveBackup` / `restoreCheckpointBackup`
  validerer, at `backupFile` er præcis én af `backupFileName(1...3)`
  (ellers `ArcadeError.invalidFile`). Rækkefølgen er bevidst: den valgte
  backup lægges **først i staging**, så roteres den nuværende state til
  backups (gendannelsen kan fortrydes — den gamle state er ny backup 1),
  og til sidst skrives staging-kopien over state-filen via
  `replaceViaStaging`. Miniaturefilen slettes efter gendannelse.
  Baggrunden for rækkefølgen står i `11-selvkitik.md` (b).
- **"Brug som fortsæt-position" (promote):** `promoteNamedSaveToResume`
  kaster `missingFile`, hvis pladsen ingen gyldig state har. State
  kopieres til `resume.state` via staging + `replaceItemAt`; derefter
  skrives resume-miniaturekvitteringen ud fra pladsens gyldige billede —
  eller fjernes, hvis pladsen intet gyldigt billede har. Pladsens egne
  filer bevares uændrede.
- **Lås-håndhævelse:** i spilmenuen (pkt. 3). I lageret håndhæves låsen
  ikke — dokumenteret valg, se `11-selvkitik.md` (c).

## 3. Spilmenu: pladser, hastighed, snydekoder, skærmbillede, Spørg Young YN — implementeret, statisk kontrolleret
Alt i `ArcadePlayer.swift` oven på den bevarede menu (Fortsæt, checkpoint,
highlights, Gem og luk):
- **Gem i en plads …:** undermenu med "Ny plads …" (alert med tekstfelt →
  `createNamedSave` → gem) + alle pladser; låste vises med " · låst" og
  afvises med beskeden "Pladsen er låst. Lås den op under spillets
  oplysninger i biblioteket." Ny `saveState(toNamedSave:)` spejler
  `saveState(in:)`: rotation før overskrivning, staging → replace/move,
  `core.saveSaveState(to:)`, `core.save()`, miniature via den filbaserede
  `recordThumbnail`, derefter `markNamedSaveUpdated` + cache-genindlæsning.
- **Indlæs en plads …:** kun pladser med en state (`date != nil`); tom
  tilstand som deaktiveret "Ingen gemte pladser endnu". Indlæsning via
  `emulatorCore?.load(SaveState(fileURL:gameType:))`; fejl → ærlig
  `showFailure`.
- **Hastighed:** se pkt. 4. **Snydekoder live:** se pkt. 5.
  **Skærmbillede:** se pkt. 6. **Spørg Young YN:** se pkt. 8.
- Caches (`namedSaveInfos`, `cheatRecords`) indlæses i `viewDidLoad` via
  `reloadPlayerCaches()` og genindlæses efter ændringer; ved læsefejl
  beholdes den nuværende cache i stedet for at tømme den.

## 4. Hastighed via verificeret DeltaCore-API — implementeret, statisk kontrolleret
- Menupunktet viser aktuel værdi ("Hastighed · 1×", dansk kommaformat,
  fx "0,5×"). Undermenu: Langsom (0,5×), Normal (1×), 1,5×, 2×, 3× +
  Fortsæt. Sætter `emulatorCore?.rate`; værdien huskes i `emulationRate`
  og genanvendes ved start i `viewDidAppear`.
- Undermenuens besked er den ærlige note: **"Højere hastighed ændrer også
  lydens tonehøjde."**
- API'et er verificeret mod DeltaCore-kilden på GitHub 2026-12-27; den
  pinnede revision bekræftes først ved build (se `08` og `11`).

## 5. Snydekoder pr. spil — implementeret, statisk kontrolleret
- **Data:** `ArcadeCheat` (id, navn, kode, `typeRaw`, `isEnabled`) i
  `cheats.json` i spillets mappe; `cheats(_:)`/`setCheats(_:_:)`
  (atomisk skrivning, beskåret til 50; hele listen slettes ved at gemme
  `[]`). Manglende fil → tom liste.
- **Typer verificeret mod kernenes egne Types-filer** (`ArcadeCheatSupport`):
  GB/GBC: GameGenie + GameShark · GBA: ActionReplay + GameShark +
  CodeBreaker · NES: GameGenie6 + GameGenie8 · SNES: ActionReplay +
  GameGenie · N64: GameShark · DS: ActionReplay. Systemer/typer uden for
  tabellen tilbydes ikke.
- **Detaljen:** tilføj-formular (navn, kode, type-picker fra
  `types(for:)`; ikke-tom kode kræves), toggle pr. kode (persisteres
  straks), slet pr. række. Er `types(for:)` tom, skjules formularen med
  ærlig tekst. Fodnote om aktivering ved spilstart og kernens afvisning.
- **Aktivering ved spilstart:** efter vellykket `startEmulation` og
  resume-indlæsning aktiveres alle `isEnabled`-koder med
  `try core.activate(Cheat(code:type:))` (offentligt API) — beskyttet af
  `didActivateCheats` + det koordinator-rettede `cachesLoaded`-flag, så
  aktivering først sker, når cachen er landet (se `11-selvkitik.md` (a)).
  Fejl ved start ignoreres lydløst (spillet skal ikke blokeres af en kode).
- **Live til/fra i menuen:** Fra → `try core.activate`; ved succes
  persisteres `isEnabled = true`; ved afvisning vises "Kernen afviste
  snydekoden. Tjek at kode og type passer til spillet.", og **intet
  persisteres**. Til → `core.deactivate` + persister `false`.
  Ingen koder: menuen viser i stedet, hvor de tilføjes (detaljen).

## 6. Skærmbillede-knap til Fotos — implementeret, statisk kontrolleret
- Menupunkt "Gem skærmbillede i Fotos": `core.videoManager.snapshot()` →
  appens eksisterende PHPhotoLibrary-mønster med **addOnly**:
  `authorizationStatus(for: .addOnly)`, `requestAuthorization` ved
  `.notDetermined`, `performChanges` med
  `PHAssetChangeRequest.creationRequestForAsset(from:)`.
- **Succes meldes først efter gennemført `performChanges`.** Afvist
  tilladelse/fejl → ærlig `showFailure`. Intet snapshot → "Der var intet
  spilbillede at gemme."

## 7. Spilletid pr. spil — implementeret, statisk kontrolleret
- **Model:** nyt felt `playedSeconds` på `ArcadeGame` med eksplicitte
  `CodingKeys` og custom `init(from:)` i en extension (memberwise-init
  bevaret), hvor alle felter dekodes med `decodeIfPresent`;
  `playedSeconds ?? 0`, negative værdier klemmes til 0. **Gamle
  `library.json` uden feltet læses videre.** Lager: `addPlayTime(_:seconds:)`
  lægger kun positive bidrag til og persisterer kun da.
- **Måling (kun AKTIV emuleringstid i forgrunden):** spillerens ur
  (`playClockStart`/`pendingSeconds`) startes efter vellykket start +
  resume-indlæsning i `viewDidAppear` (kun når menuen ikke er åben) og i
  `resumeGame()`; det pauses i spilmenuen, fejldialoger,
  highlight-alertstien og ved luk. Menutid og baggrundstid tæller ikke.
  Flush ved menuåbning, `saveOnBackground`, `exitGame` og `finish()`:
  ved `pendingSeconds >= 5` afleveres tiden; rester under 5 sek. ved
  sessionsafslutning afleveres ikke.
- **Visning:** kort (≥ 60 sek.), detalje ("Spilletid (målt)") og
  indstillinger (sum). **Historik før runden findes ikke og er ikke
  opfundet** — alle eksisterende spil starter på 0, og UI siger "Måles
  fra næste spil", hvor tiden er 0.
- Kendt begrænsning: uret genstarter ikke automatisk efter
  baggrund → forgrund (se `11` (c)).

## 8. AI i Arkaden — implementeret, statisk kontrolleret
### 8a. Assistentarket i Arkaden (`ArcadeAssistantView`)
- Åbnes fra sparkles-knappen ("Spørg Young YN") i søgerækken. Indhold:
  ærlig intro om at assistenten **kun kender biblioteket**, tre
  hurtigknapper ("Hvad kan jeg fortsætte?", "Anbefal et spil", "Vis mine
  favoritter"), frit tekstfelt + Spørg, svarområde, resultatliste med
  validerede spil (omslag, titel, konsol, "Spil"-knap) og "Vis i
  biblioteket"-knap, når et filter foreslås.
- **Model:** lokal `PhoneModels`-model (`AppStorageKeys.phoneModel`,
  standard "apple"); `PhoneModels.isReady` tjekkes først — ikke klar →
  ærlig besked i arket. Kaldet bruger **strengt JSON-svar** efter
  FilmAdvisor-mønsteret (`ModelJSON.payload`, ellers første { … }-blok);
  prompten indeholder en kompakt biblioteksliste (id, titel, konsoltitel,
  favorit, sidst spillet eller "aldrig", spilletid i minutter).
- **Validering:** `gameIDs` valideres mod biblioteket — ugyldige id'er
  droppes lydløst; modellen kan altså ikke få appen til at vise spil,
  brugeren ikke har. Konsolstreng mappes via de stabile konsolnavne.
- **Dansk filter-søgning:** forslaget anvendes som konsol/favorit/
  titelord på det eksisterende filter via `onApplyFilter`.
- **Anbefalinger kun over egne spil** (rangeret med korte begrundelser).
- **Favoritter besvares deterministisk uden model** — også som fallback
  med ærlig note, når modellen ikke er klar.

### 8b. "Spørg Young YN" i spilmenuen (`ArcadeAskView`)
- Flow: pause → snapshot (`videoManager.snapshot()`) → `ArcadeAskView`
  præsenteres oven på det pausede spil; Luk genoptager via `resumeGame()`.
  Den gemte position røres ikke.
- **Billedvej:** findes et snapshot med `cgImage`, og er en lokal
  vision-model klar (`PhoneModels.preferredVisionModel`), bruges
  `PhoneModels.analyzeImage` med dansk **spoilerfri** instruktion
  (FilmAdvisor-ånden: ingen slutninger/overraskelser) og **3 hint-
  niveauer** (Lille hint / Større hint / Næsten løsningen), som brugeren
  selv åbner ét ad gangen, plus frit spørgsmålsfelt.
- **Tekstvej:** ellers `PhoneModels.reply` med spiltitel/konsol som
  kontekst og den ærlige instruktion, at modellen **ikke kan se
  skærmen** og skal sige det, hvis svaret kræver det. Ikke-klar model →
  besked om, at den lokale model ikke er klar på iPhone; fejl → ærlig
  fejltekst via `PhoneModels.replyFailureMessage`.
- **Hård grænse, sagt i UI:** assistenten ser **kun pause-stillbilledet,
  aldrig live**. Headeren i visningen siger det ordret. Der findes ingen
  løbende skærmstrøm til nogen model i appen (fase 1, idé 9d).

## 9. Designløft — implementeret, statisk kontrolleret
- Konsol-accentfarver pr. konsol på ikke-valgte konsolkort i Dark;
  spilletid på kort; rigere detaljeside (pkt. 2/5/7). Dark-facit og
  Normal/Light bevaret. **Ingen maskot-badge tilføjet** — statusboblen
  med Arkade-tone/controller findes allerede i `ArcadePlaySession`.
  Uddybet i `02-designanalyse.md` og `04-visuelle-sammenligninger.md`.

## Ikke en del af leveringen
FADED-omslag, hold button, tidslinje-rewind, løbende highlight-detektion
og RetroAchievements er **ikke** bygget — grunde og videre vej i
`03-fejl-og-mangler.md` og `08-integration-codex.md`.
