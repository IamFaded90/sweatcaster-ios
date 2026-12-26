# 10 — Selvkritik

Uafhængig gennemgang af rundens egne diffs med friske øjne, før push.
Fund er rettet i de staged filer, medmindre de er markeret som forbehold.

## Fund og rettelser

### 1. Uærlig status i `selectTextTrack` — RETTET
Første udkast: hvis et ikke-nul spor-id ikke fandtes blandt tekstsporene,
blev intet spor tilføjet (undertekster reelt slået fra), men status sagde
"Undertekster valgt." Det er præcis den slags falske succes, runden skal fjerne.
**Rettelse:** tidlig return med status "Undertekstsporet findes ikke længere."
Menuen sender kun gyldige id'er, så grenen er defensiv — men nu ærlig.

### 2. Tavs fejl i `selectAudioTrack` — RETTET
Ukendt lydspor-id returnerede tavst uden status. **Rettelse:** status
"Lydsporet findes ikke længere." — samme mønster som tekstspor.

### 3. K3-fortolkningen (episodeID) — EFTERPRØVET, holder
Risikoen var, at `episodeLabel` ("S01E02") kunne være det forkerte format.
Efterprøvning i `CastLibraryBridge.swift:88-99`: broen behandler `episodeID`
som en uigennemsigtig streng, der hashes med serie/titel til en resume-nøgle —
den skal bare være stabil og unik pr. episode. Samme label bruges allerede af
broen selv (`shelfTitle`, side-identitet). **Forbehold:** to forskellige serier
med samme titel og samme S/E-label på forskellige sites kan teoretisk dele
resume-nøgle; og "Afsnit N" uden sæson kan kollidere på tværs af sæsoner,
hvis en URL mangler sæsonfelt. Begge kræver data, appen ikke har — dokumenteret
her i stedet for at opfinde en løsning.

### 4. GCK-sporvalg — EFTERPRØVET, holder
`setActiveTrackIDs` erstatter hele det aktive sæt. Begge select-funktioner
genopbygger sættet: fjern kun egne kategori-id'er, behold resten, tilføj det
nye. Det matcher den eksisterende brug ved rute-handoff, og `receiverTracks`
læser aktive spor på samme måde. Typer stemmer (`identifier: Int`,
`activeTrackIDs: [NSNumber]?`).

### 5. Sletning af fortsæt-positioner — EFTERPRØVET, med forbehold
`clearResumePositions()` rydder `resumePositions` (den kilde,
`savedCastPosition(for:)` læser — også via legacy-nøglen) og nulstiller
`confirmedPlayback`/`lastPersisted*`, så næste fremdrifts-tick ikke genskaber
den slettede position. **Forbehold:** kører en afspilning videre efter
nulstilling, gemmes der naturligvis en ny position for den igangværende film —
det er korrekt adfærd, men scope-teksten siger "så film starter forfra",
hvilket gælder de gemte positioner på slettetidspunktet.

### 6. Kø-sektionens identitet — EFTERPRØVET
`ForEach` bruger `element.id` (= URL). `addToQueue` afviser dubletter på URL,
så id'er i køen er unikke. Ingen SwiftUI-identitetskonflikt.

## Forbehold, der står ved magt

- **Spor-menuen er et øjebliksbillede.** `availableTextTracks` m.fl. er
  beregnede properties over levende GCK-tilstand, ikke `@Published`; menuens
  indhold opdateres ved næste render, ikke ved sporændring på receiveren.
- **Låsen er delvis.** Den dækker transport og volumen — ikke filmven-handlinger,
  rutevalg eller PC-skift på samme skærm.
- **Hastighed på telefonen** er pr. side-session: menuens tilstand nulstilles,
  når browser-viewet genskabes, ligesom sidens egen afspiller.
- **−10 sek.-genoptag** ændrer kun startpositionen ved LOAD; en evt.
  "Fortsæt fra X"-tekst andetsteds viser stadig den gemte position.
- **Ingen kompilering.** Balance- og signaturkontrol fanger ikke alt;
  en kompileringsfejl kan stadig gemme sig. Det er rundens største risiko,
  og den kan kun lukkes af Codex' build.
- **Tidligere koordinator afsluttede før push.** Denne levering er derfor
  verificeret to gange mod grenen: `muse/film` stod på `07fbee5` før push
  (Codex' konstatering var korrekt), og head er læst tilbage efter push.
