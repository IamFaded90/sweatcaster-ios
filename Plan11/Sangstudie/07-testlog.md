# 07 — Testlog (ærlig)

## Det korte svar

- **0 tests kørt.**
- **Intet er kompileret** — der findes ingen Swift-toolchain/Xcode i det
  miljø, koden og dokumentationen er skrevet i.
- **Intet er testet på en fysisk iPhone.**

Alt nedenfor er statisk kontrol. Enhver påstand om, at runden "virker",
kræver en build og enhedstest, som Codex/brugeren skal udføre.

## Statisk kontrol, der FAKTISK er udført

- **Diff gennemgået hunk for hunk** mod originalerne for alle leverede filer
  (Del B og Del C).
- **Balancetjek:** `{}`/`()`/`[]` talt efter strip af kommentarer/strenge —
  Del B: SongStudio.swift 205/205, 332/332, 50/50; SongStudioAPI.swift
  111/111, 220/220, 16/16; SongStudioSession.swift 86/86, 87/87, 13/13.
  Del C: krølleparentes-dybde 0 i alle 4 filer; `SongRevisionAudio.swift`
  byte-identisk med originalen (diff = 0 linjer).
- **Grep-verifikationer:**
  - `SongComparison`: eneste træf i hele repoet var definitionen +
    `Tests/SongStudioTests.swift:148-152` → 0 produktionskaldere.
  - Rim: 0 træffere på rhyme/rim i kodebasen (grundlaget for ikke at bygge
    rimforslag).
  - Ingen `undo`-API i SongStudio-filerne (fortryd er valg-skift-mekanikken
    i teksthistorikken + feltets egen undo i editoren).
  - `SongJob` har intet `language`-felt (grundlaget for `fromJob`-grænsen).
- **Grenkontrol før dokumentations-push:** `list_commits` på
  `muse/sangstudie` og læsning af grenens `SongStudioView.swift`
  (`advancedPanel`) — commitlisten i README/`05` er den faktiske på
  kontroltidspunktet.

## Kendt testkonsekvens (blokerer testmålet)

`Tests/SongStudioTests.swift:147-152`
(`testComparisonKeepsPositionWithinTheExcerptAndRejectsInvalidTimes`) tester
den fjernede `SongComparison`. **Test-ejeren skal slette testen, ellers
kompilerer testmålet ikke.** Eksisterende `SongRevisionTests` kalder
`SongRevisionPlan.draft` uden den nye parameter og er upåvirkede
(bagudkompatibel default).

## Konkrete enhedstest-scenarier til Codex/brugeren

1. **PC-versioner — fuld succes:** versionCount = 3 mod PC → 3 job i
   kataloget, version 1 med kladdens id og titel, version 2–3 med friske id'er
   og " · version N", besked "3 versioner er sendt til PC'en."
2. **PC-versioner — delvis succes:** afbryd efter version 1 → kun version 1
   findes, besked "1 af 3 versioner blev sendt til PC'en." + den underliggende
   notice; retry af en ventende kladde bruger stadig `submitPCSong` med samme
   id (ingen dubletter).
3. **Klonet stemme, ny:** opret ny stemme → `reference.wav` findes ved siden
   af modellen; `songReferenceData(for:)` returnerer data; stemmen kan vælges
   som sangstemme.
4. **Klonet stemme, gammel:** vælg en stemme fra før runden → ærlig
   nil-besked (ingen originaloptagelse gemt); ingen crash, ingen falsk
   "klar"-tilstand.
5. **BPM-metadata på begge ruter:** sæt BPM 120 + toneart → PC-job og
   telefon-job får begge prompten med metadatalinjen
   ("BPM: 120 · Toneart: …"); BPM 39 og 241 afvises med dansk besked.
6. **Duplikér uden dobbelt udvidelse:** duplikér et færdigt job → kladdens
   prompt er jobbets prompt ordret, `enhancePrompt=false`; generér igen →
   prompten udvides ikke to gange.
7. **Slettescopes:** slet en stemme fra forsiden → dialogen nævner model,
   sangreference og stemmebillede, og alle tre er væk bagefter; "Ryd gemte
   sangtekster" tømmer kun teksthistorikken (UserDefaults-nøglen fjernes).
8. **Editor: fortryd + historik på tværs af genstart:** redigér tekst, brug
   Fortryd; skift tekstvalg frem og tilbage; genstart appen → historikken er
   intakt; åbn studiet med en ny kladde → historikken er stadig intakt.
9. **Revision med ændret tekst:** ændr ét ord i revisionschatten → labelen
   siger "Ny generering" med vokal-konsekvensen før afsendelse; resultatet
   synges af ny stemme; med uændret tekst + "mere bas" → "Lokal rettelse ·
   bas" og den indspillede vokal bevares.
10. **30-sek.-lås med stemmeprøve:** start en stemmeprøve → låsen og dens
    forklaring vises som beskrevet de 3 steder; ingen handling omgår den
    tavst.

## Hvad der bevidst ikke er hævdet

Ingen build-tid, ingen IPA, ingen simulator-kørsel og ingen enhedsobservation
er rapporteret, fordi intet af det er sket i denne runde.
