# 11 · Selvkitik — Fase 2, ærligt

Denne fil samler det, holdene og koordinatoren selv fandt og rettede,
det der bevidst blev ændret undervejs, og de begrænsninger leveringen
stadig har. Intet her er pyntet: det er de punkter, en kritisk læser
alligevel ville finde i diffene.

## (a) Reel fejl — fundet af koordinatoren og rettet FØR push

**Snydekode-aktivering kunne blive sprunget over for hele sessionen.**
Spillerholdets første udkast aktiverede de slået-til-koder én gang ved
spilstart, beskyttet af engangsflaget `didActivateCheats`. Men spillernes
cache (`cheatRecords`) indlæses **asynkront** i `viewDidLoad` — landede
den først efter `viewDidAppear`, blev flaget sat på en **tom** cache, og
ingen kode blev nogensinde aktiveret i den session, selv om cachen
landede et øjeblik senere.

**Rettelsen:** et `cachesLoaded`-flag i `ArcadePlayer.swift`.
`activateEnabledCheatsIfNeeded()` kræver nu `!didActivateCheats &&
cachesLoaded && restored` og kaldes både fra `viewDidAppear` og fra
cache-indlæsningens afslutning — aktivering sker præcis én gang, og
først når cachen faktisk er landet. Fejlen nåede aldrig en build; den
blev fanget ved koordinatorens gennemlæsning af tværgående kald, ikke
af en test — der findes jo ingen testkørsel i denne runde.

**Dokumentationsrest (ærligt):** spillerholdets `CHANGES.md` beskriver
stadig den oprindelige race-forbeholdstekst uden `cachesLoaded`-flaget.
Koden på grenen (`stage2/push/App/ArcadePlayer.swift`, linje 65 og
236–238) er den rettede version og er facit; CHANGES-filen er holdets
arbejdsnote fra før rettelsen. Uoverensstemmelsen er noteret her i
stedet for at omskrive holdets note bagud.

## (b) Gendannelsesrækkefølge — bevidst ændret ift. første udkast

Dataholdets kontrakt lød bogstaveligt: "roter først, kopiér derefter
backup → state." En bogstavelig udførelse ville være en fejl: rotation
flytter indeksene (gammel 1 → 2, 2 → 3) og **sletter backup 3** — så
man ville gendanne det forkerte indhold, og backup 3 ville være væk,
før den kunne kopieres.

**Som bygget:** den valgte backup lægges først i en staging-kopi i
samme mappe; **så** roteres den nuværende state til backups (så
gendannelsen selv kan fortrydes); til sidst skrives staging-kopien over
state-filen via staging + `replaceItemAt` (`restoreBackup`/
`replaceViaStaging` i `ArcadeLibrary.swift`). Afvigelsen er fra
kontraktens bogstav, ikke dens hensigt, og den er dokumenteret både
her og i dataholdets `CHANGES.md`.

## (c) Kendte begrænsninger i det leverede

1. **Spilletidsuret genstarter ikke automatisk efter baggrund → forgrund.**
   Emuleringens genoptagelse ejes af Delta, og spilleren starter ikke
   uret igen ved tilbagevenden. Spilletid kan derfor **underdrives**
   efter et baggrundsskift. Scenarie 12 i `07-testlog.md` er skrevet
   til at afsløre præcis dette.
2. **Rester under 5 sekunder afleveres ikke.** Flush-grænsen er
   `pendingSeconds >= 5`; en afsluttende rest under 5 sek. går tabt.
   Det følger specifikationen bogstaveligt, men det er et bevidst
   afrundningstab, ikke en målefejl, man skal lede efter senere.
3. **Lås på pladser er vejledende i detaljevisningen.** Håndhævelsen
   findes i spilmenuen (overskrivning afvises). Lageret
   (`ArcadeStorage.deleteNamedSave` og skrivning til en plads) blokerer
   **ikke** for en låst plads — kontrakten bad kun lageret om at gemme
   flaget, og UI-beslutningen blev kun fuldt taget i menuen. En låst
   plads kan altså slettes fra detaljen. Det er et dokumenteret valg,
   men det er også det svageste led i låse-løftet, og det bør tages op
   igen, hvis låsen skal være en reel beskyttelse.
4. **DeltaCore-signaturer er verificeret mod GitHub-kilderne
   2026-12-27 — ikke mod den pinnede revision.** `rate`,
   `activate`/`deactivate`, `Cheat`/`CheatType` og kernenes cheat-typer
   er læst i DeltaCore- og kerne-repoerne, men Delta @ `8d768919`'s
   submodule-revision bekræftes først ved Codex' build. Særligt står
   `deactivate(_:)` uden `try` på en verifikation, der kan vise sig at
   være forkert for den pinnede revision (rettelsen er da ét ord ét
   sted, men den er ikke lavet endnu, fordi den ikke er bekræftet).
5. **`ArcadeAskView` oprettes med en midlertidig `rootView`, der straks
   udskiftes.** I `ArcadePlayer.swift` (linje 467–468) konstrueres
   `UIHostingController` først med en `ArcadeAskView`, hvis resume-closure
   er tom, og `rootView` erstattes umiddelbart efter med den rigtige
   closure. Det virker efter hensigten (den første closure kan ikke
   nå at blive kaldt), men det er kosmetisk grimt og et oplagt sted at
   rydde op ved næste berøring af filen.
6. **Assistentarkets åbning kan give en overgang, der skal bekræftes på
   enhed.** `onPlay` lukker sheetet og kalder `play(game)` i samme
   øjeblik; på nogle iOS-versioner kan sheet-lukning +
   fullScreenCover-præsentation oven i hinanden give en hakkende
   overgang. UI-holdet noterede det selv; det kan kun afgøres på enhed.
7. **Linjetal i holdenes noter er arbejdstal, ikke facit.**
   Spillerholdets CHANGES siger 237 → 673 linjer; push-filen er
   677 linjer (efter koordinatorens rettelse (a), som tilføjede linjer).
   UI-holdets CHANGES siger 1.556; push-filen tæller 1.555 linjer
   (afslutnings-newline-tælling). Indholdet er verificeret identisk med
   `diff`; tallene i noterne er ikke rettet bagud.

## (d) Metoden — den største begrænsning af alle

**Alt i fase 2 er kun statisk kontrolleret.** Parentes-/klammebalance
(python-tælling uden for strenge/kommentarer) og diff-gennemlæsning på
tværs af tre hold + koordinator. Der er **ingen Swift-compiler på
maskinen**, så intet er kompileret, og intet er enhedstestet. Det
betyder konkret:

- Syntaksfejl, typefejl og manglende imports kan stå i koden, uden at
  balancetjekket kan se dem.
- Kontrakterne mellem holdene (fx at `ArcadeCheat` har mutable felter i
  den rækkefølge, UI-holdet antager, og at `NamedSaveInfo`/`BackupInfo`
  er nestede typer i `ArcadeStorage`) er afstemt ved læsning, ikke af
  en compiler. Dataholdets leverede typer svarer til antagelserne ved
  gennemlæsning — det er en læsekonklusion, ikke et buildbevis.
- Adfærd på enhed (farver, overgange, timing, DS-start) er udokumenteret
  af gode grunde: den er ikke observeret.

Leveringen er derfor præcis det, den siger den er: **implementeret og
statisk kontrolleret, klar til Codex' build og de 16 scenarier i
`07-testlog.md`** — ikke "færdig" i nogen stærkere forstand. Første
build vil med stor sandsynlighed finde noget; denne fil er skrevet, så
det, den finder, kan skelnes fra det, vi allerede vidste.
