# 01 · Kortlægning — før og efter Runde 06, Fase 2

**Grundlag:** Fase 1's kortlægning (`01-kortlægning.md` i leveringsmappen,
statisk kodelæsning af baseline `07fbee5`) sammenholdt med fase 2-koden i
`stage2/push/App/`. Statusmarkeringer: **implementeret** = koden findes i
leveringen · **statisk kontrolleret** = parentesbalance + diff-gennemlæsning
· **funktionstestet** = intet i denne runde · **mangler** = findes ikke.

> Alt i denne runde er implementeret og statisk kontrolleret. **Intet er
> kompileret eller funktionstestet** (ingen Swift-compiler på maskinen).

## Udgangspunktet (fase 1, baseline 07fbee5)

Arkaden bestod af én samlet scroll-skærm (`ArcadeView`, 957 linjer) med
hero/fortsæt, konsolhylde (7 konsoller: Game Boy, Game Boy Color, Game Boy
Advance, NES, Super Nintendo, Nintendo 64, Nintendo DS), søgning +
favoritfilter, import og spilgitter. Spilleren (`ArcadePlayer`,
`ArcadeGameController: GameViewController` fra DeltaCore) registrerede 6
kerner (GBC, GBA, NES, SNES, N64, MelonDS) og tilføjede kun Luk-,
Spilmenu- og Highlights-knapper oven på Delta. Gemmepladser: præcis **2**
(`resume` + `checkpoint`). Ingen spilletid, ingen indstillingsside, ingen
snydekoder, ingen hastighed, ingen skærmbillede-knap i FadedAI-laget.
Bevaring: `Application Support/Arkade/` med `library.json` + pr.-spil-mapper
(`game.<ext>`, `resume.state`, `checkpoint.state`, `*-thumbnail.json`,
`cover-*.jpg`); klip separat i `GamingClips/`. Bundnavigation og de øvrige
fund fra fase 1 §4 er uændrede af denne runde og gentages ikke her.

## Efter runden — side for side

### Forside / spilbibliotek — udvidet (implementeret, statisk kontrolleret)
- Uændret struktur: hero, konsolhylde, søgning, favoritter, gitter,
  konsol-profilkort (bevaret på forsiden — indstillingssiden samler, den
  flytter ikke), seneste klip.
- Nyt: gearknap til indstillingssiden og sparkles-knap til assistentarket
  i søgerækken.
- Nyt på spilkort: målt spilletid ("Spillet …") under "Sidst spillet",
  kun ved `playedSeconds >= 60`.
- Nyt: biblioteket genindlæses, når et spil lukkes
  (`.fullScreenCover(item:onDismiss:)` → `refreshLibrary()`), så
  spilletid og seneste position er aktuelle med det samme.

### Konsolvælger — udvidet (implementeret, statisk kontrolleret)
- Samme 7 konsoller + "Alle spil", samme huskede valg
  (`fadedai.arcade.selectedConsole`).
- Nyt i Dark: ikke-valgte konsolkort tintes nu med konsollens egen
  accentfarve i stedet for den fælles `palette.iris`. Valgt-tilstand og
  Normal/Light er uændrede. Se `02-designanalyse.md`.

### Import — urørt
- Filer/ZIP-import med dublet- og pladstjek, sikkerhedsregler og præcis
  slettetekst er ikke ændret i denne runde. Svaghederne fra fase 1
  (kun NES/N64 får magic-tjek; ét spil pr. ZIP) står fortsat åbne —
  se `03-fejl-og-mangler.md` (M5) og `10-qol-og-research.md` (QoL 27).

### Spildetaljer — kraftigt udvidet (implementeret, statisk kontrolleret)
Detaljearket (`ArcadeGameDetails`) har nu, ud over omslag/header/controller:
- **Statistik:** "Spilletid (målt)" (eller "Måles fra næste spil, du
  spiller"), "Importeret", "Sidst spillet".
- **"Mine pladser":** navngivne gemmepladser fra `slots.json` med
  miniature, navn, dato, låse-ikon og handlinger pr. plads: "Brug som
  fortsæt-position" (promote), "Lås"/"Lås op", "Omdøb", "Slet plads"
  (destruktiv dialog med præcis omfangstekst). Under hver plads:
  sikkerhedskopier med "Gendan" pr. stk. bag bekræftelse.
- **"Sikkerhedskopier af checkpoint"** med "Gendan" pr. stk.
- **"Snydekoder":** liste med navn, kode (monospaced), type og til/fra-
  toggle (persisteres straks), slet pr. række, og tilføj-formular
  (navn, kode, type fra kernens egne typer). Fodnote forklarer ærligt,
  at koder aktiveres ved spilstart, og at kernen kan afvise ugyldige.
- Fodnoten i "Gemte positioner" er rettet til den sande tekst:
  fortsæt-positionen er den, "Fortsæt spil" åbner; andre pladser kan
  indlæses i spilmenuen eller gøres til fortsæt-position herfra.
  (Før lød den, at checkpoint kun kunne vælges i spilmenuen.)

### Fortsæt spil — udvidet (implementeret, statisk kontrolleret)
- Heroen og `GamingContinuations` på Arbejde-siden er urørte i sig selv.
- Nyt: en navngiven plads kan gøres til fortsæt-position fra detaljen
  (`promoteNamedSaveToResume`): pladsens state kopieres til
  `resume.state` via staging + `replaceItemAt`, og resume-miniaturen
  skrives ud fra pladsens gyldige billede (miniaturekvittering) — eller
  fjernes, hvis pladsen intet gyldigt billede har. Pladsens egne filer
  bevares. Fortsæt åbner derefter den promoverede position.

### Gameplay / spilmenu — kraftigt udvidet (implementeret, statisk kontrolleret)
Spilmenuen (`ArcadePlayer`, 237 → 677 linjer) har nu ud over Fortsæt,
checkpoint og highlights:
- **Hastighed** med aktuel værdi i menupunktet og undermenu
  0,5×/1×/1,5×/2×/3× via `emulatorCore.rate`, med ærlig note om at
  højere hastighed ændrer lydens tonehøjde.
- **Gem i en plads … / Indlæs en plads …** (navngivne pladser; låste
  afvises i menuen med besked om at låse op i biblioteket).
- **Snydekoder …** med live til/fra pr. kode.
- **Gem skærmbillede i Fotos** (se `05`, pkt. 6).
- **Spørg Young YN** (se `05`, pkt. 8).
- Autosave/resume, checkpoint (nu med backup-rotation før overskrivning),
  highlights og controller-håndtering er bevaret.

### Klip — urørt
- ReplayKit-highlights (15 sek., ingen mikrofon) og Klip-fanen er ikke
  ændret. Koblingen fra Arkaden er den samme kompakte seneste-klip-strimmel.

### Find spil-browser — urørt (mangler fortsat)
- `ArcadeBrowser` er ikke ændret: én hardkodet startside
  (`romsgames.net`), ingen adresselinje/bogmærker. Se `03` (M7).

### Indstillinger — NY SIDE (implementeret, statisk kontrolleret)
- `ArcadeSettingsView` (sheet fra gearknappen på forsiden):
  controllerprofiler for **alle 7 konsoller** (segmented picker +
  "Nulstil" pr. konsol, med den ærlige tekst om at profiler kun gælder
  eksterne controllere, og at spillenes egne valg bevares),
  biblioteksinfo (antal spil, samlet målt spilletid — eller "Måles fra
  næste spil" — og lagerforbrug for Arkade-mappen, beregnet asynkront;
  fejl/manglende mappe → "ukendt"), "Kun favoritter"-toggle på samme
  `@AppStorage`-nøgle som forsiden, og "Om" med licenser.
- Forsidens konsol-profilkort er **bevaret** — siden samler de spredte
  lommer fra fase 1 §1.8 ét sted uden at fjerne den gamle vej.

### Om / Licenser — næsten urørt
- `ArcadeCredits`/`ArcadeNotices.txt` er uændrede, men kan nu også nås
  fra indstillingssidens "Om"-sektion (egen sheet) ud over info-knappen.

## Nye datafiler (i samme spilmappe, ved siden af de gamle)

| Fil | Indhold |
|---|---|
| `slots.json` | Metadata for navngivne pladser (`ArcadeNamedSave`: id, navn, oprettet/opdateret, lås) |
| `slot-<id>.state` + `slot-<id>-thumbnail.json` | Pladsens state + miniaturekvittering (samme dato+størrelse-binding som de faste pladser) |
| `slot-<id>-backup-1..3.state`, `checkpoint-backup-1..3.state` | Roterende backups (3) |
| `cheats.json` | Snydekoder pr. spil (`ArcadeCheat`, maks. 50 gemt) |
| `library.json` (udvidet) | Nyt valgfrit felt `playedSeconds` med tolerant `decodeIfPresent`-dekodning — gamle filer læses videre |

Bevaringsreglerne fra fase 1 §3 er overholdt: ingen eksisterende filnavne
eller formater er ændret; alt nyt kan slettes igen samme sted
(`deleteNamedSave` fjerner kun pladsens egne filer; `setCheats([])`
tømmer koderne). Se `05-implementerede-forbedringer.md`.
