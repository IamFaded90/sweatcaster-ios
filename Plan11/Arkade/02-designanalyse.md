# 02 · Designanalyse — designløftet i Fase 2

**Status for alt nedenfor:** implementeret og statisk kontrolleret.
**Intet er set på en enhed** — hverken farver, afstande eller overgange er
visuelt bekræftet. Skitserne er designretning, ikke pixel-facit; den
visuelle sammenligning pr. skitse står i `04-visuelle-sammenligninger.md`.

## Facit og udgangspunkt

- **Dark er facit.** Fase 1 vurderede forsiden som sammenhængende Dark-
  glas/cyan via den eksisterende palette, men presset ned på én lang
  scroll-skærm og uden egne identiteter på konsolkortene.
- **Normal/Light er bevaret.** Ingen palette, flade eller tema er ændret
  uden for de punkter, der nævnes her; accent-tinten gælder kun Dark og
  kun ikke-valgte konsolkort.
- **Ingen maskot-badge er tilføjet.** Det er et bevidst valg, ikke en
  forglemmelse: statusboblen med Arkade-tone/controller findes allerede
  i `ArcadePlaySession` (fra `App/ArcadeHighlights.swift`, urørt i denne
  runde), så Arkaden har allerede den lille Young YN-markering under spil.
  Fase 1 konstaterede tilsvarende, at forsiden korrekt har **ingen**
  maskot-badge i heroen — det er ikke ændret.

## Hvad designløftet konkret består af

### 1. Konsol-accentfarver (Dark, ikke-valgte kort)
- Hver af de 7 konsoller har nu sin egen accentfarve (privat
  `ArcadeConsole.accent`-extension i `ArcadeView.swift` med faste
  RGB-værdier pr. konsol).
- I `consoleButton` bruger den radiale gradient-tint for **ikke-valgte**
  kort nu konsollens accent i stedet for den fælles `palette.iris`.
- **Bevaret:** valgt-tilstand (iris-kant + flueben + actionFill-gradient)
  og Normal-temaet er uændrede. Identiteten kommer altså frem, når man
  browser — ikke ved at overmale det valgte.
- Begrænsning: farverne er valgt i kode og kun statisk kontrolleret.
  Om de klæder hinanden og Dark-glasset på en rigtig skærm, afgøres
  først på enhed (se `07-testlog.md`).

### 2. Spilletid på kortene
- Ved `playedSeconds >= 60` viser spilkortet "Spillet …" (hjælperen
  `arcadePlayTimeText`: "45 min", "1 t", "2 t 15 min") under
  "Sidst spillet"-linjen. Under 60 sekunder vises intet — et spil, man
  kun har åbnet, skal ikke stå med en meningsløs tid.
- Samme format genbruges på detaljesiden og indstillingssiden, så tallet
  ser ens ud alle tre steder.

### 3. Rigere detaljeside — samme formsprog
- De nye sektioner ("Mine pladser", checkpoint-backups, "Snydekoder",
  statistik i "Spilbibliotek") er bygget i arkets eksisterende stil:
  lister med miniature + titel + dato, handlinger i Menu pr. række,
  destruktive handlinger bag `confirmationDialog` med præcis tekst.
- Ingen nye visuelle systemer er indført: detaljesiden ligner sig selv,
  den kan bare mere. Det er bevidst — fase 1's kritik var manglende
  indhold (ingen spilletid/metadata, checkpoint kunne ikke vælges),
  ikke manglende pynt.

### 4. Indstillingssiden — appens eget mønster
- `ArcadeSettingsView` er en `Form` med `museRowSurface`/`musePageSurface`
  — samme flader som resten af appen — i stedet for et nyt design.
  Segmented pickers til controllerprofiler, som brugeren allerede
  kender fra forsidens profilkort.

### 5. Assistentarket og Spørg Young YN — genbrug, ikke nyt udtryk
- Assistentarket (`ArcadeAssistantView`) og spørgevisningen
  (`ArcadeAskView`) følger mønstrene fra `FilmAdvisorView` og
  klipchatten: intro, hurtigknapper, frit felt, svarområde,
  resultatliste med omslagsminiaturer og "Spil"-knap.
- Ærligheden er en del af designet: assistentarket åbner med, at
  assistenten kun kender biblioteket, og `ArcadeAskView` har den faste
  header "Young YN ser kun billedet fra pausen — ikke spillet live."

## Hvad der bevidst IKKE er designet i denne runde

| Ønske fra fase 1 / skitser | Status |
|---|---|
| FADED-omslag genereret i Billedstudiet fra detaljen | **Ikke bygget** — ingen knap, ingen falsk genvej. Kræver tvær-navigation i `HomeView` (Codex/fremtid, `08`) |
| Fortsæt-hero som selvstændigt redesign | Ikke rørt — heroen virkede (78 FØR) og var ikke rundens kritikpunkt |
| Nye filtre/skins/CRT-effekter | Ikke bygget — ingen verificeret vej gennem DeltaCore i denne runde (QoL 18–20 står åbne, `10`) |
| Maskot-badge på forsiden | Bevidst fravalgt — se øverst |

## Samlet designdom (statisk)

Løftet er et identitets- og indholdsløft, ikke et layout-brud: konsollerne
har fået farve, kortene har fået spilletid, detaljen har fået de sektioner,
fase 1 savnede, og indstillingerne har fået en side. Dark-facit og
Normal/Light er bevaret. Om løftet også *ser* rigtigt ud, er ubesvaret,
indtil det er set på en iPhone — det er dokumenteret som åbent punkt,
ikke som bestået.
