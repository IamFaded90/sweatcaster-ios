# Plan 11 Runde 03 — Sangstudiet: dokumentation

Dette er det samlede dokumentationssæt for Sangstudie-runden (Plan 11, Runde 03)
i FadedAI/SweatCaster. Dokumentationen beskriver udelukkende, hvad der reelt er
bygget og pushet på grenen `muse/sangstudie` i `IamFaded90/sweatcaster-ios`,
efterprøvet i kodeholdets ændringslogge (Del B og Del C) og i de pushede filer.

## Status — læs dette først

- **Statisk verificeret.** Alle ændringer er gennemgået diff for diff, hunk for
  hunk, med balancetjek af parenteser/klammer og grep-verifikationer.
- **IKKE kompileret.** Der findes ingen Swift-toolchain/Xcode i det miljø,
  dokumentationen og koden er skrevet i.
- **IKKE enhedstestet og IKKE testet på en fysisk iPhone.** Ingen tests er kørt
  (se `07-testlog.md`). Alt, der kræver en build eller en enhed, står som åben
  opgave til Codex/brugeren.
- **Kendt testkonsekvens:** `Tests/SongStudioTests.swift:147-152` tester den
  fjernede `SongComparison`. Test-ejeren skal slette den test, ellers
  kompilerer testmålet ikke (se `08-integration-codex.md`).

## Commitliste på `muse/sangstudie` (faktisk, kontrolleret før push)

Rundens egne commits oven på basen `07fbee5`:

| Commit | Indhold |
|---|---|
| `dbc6d45` | Kode: studieforside, simpel generering, sangteksteditor, ærlige avancerede felter, motorstempel, teksthistorik, klonet stemme som sangstemme, stemmestudie. 10 filer ændret; `SongRevisionAudio.swift` efterprøvet og bevidst leveret urørt. |
| `e525add` | Selvkritik-rettelser i `SongStudioView.swift`: BPM-interval 30...300 → 40...240 (UI matcher nu valideringen 40–240); `duplicateProject` bruger nu `SongDraft.fromJob` i stedet for en håndlavet kopi, der mistede `enhancePrompt=false` og ville dobbelt-udvide prompten; forsidens stemme-slettedialog nævner nu også sangreference og stemmebillede, som faktisk slettes. |
| `028fe68` | Ærlighedsrettelse: caption i det avancerede panel forklarer, at flere versioner kun gælder på PC — på iPhone laves én sang ad gangen. |

Basen under runden er `07fbee5` ("Scroll chat behind the fixed frosted source
picker"), som ikke er en del af denne runde.

**Versions-noten på telefonruten er med:** I `028fe68` fik `advancedPanel` i
`SongStudioView.swift` en caption ved versions-stepperen, som vises, når
telefonruten er valgt og versionCount > 1: "Flere versioner gælder, når sangen
laves på PC'en. På iPhone laves én sang ad gangen." Selve begrænsningen
(telefonen opretter én sang pr. kald) består og er dokumenteret i
`03-fejl-og-mangler.md`; en egentlig telefon-versionsløkke er en Codex-opgave
i `08-integration-codex.md`.

## Læsevejledning

| Fil | Indhold |
|---|---|
| `01-komplet-kortlaegning.md` | Hele sangområdet før runden: 16 kernefiler, 4 runtime-pakker, 6 backend-filer, indgange, datamodeller og flows. |
| `02-designanalyse.md` | Side for side mod de godkendte boards; hvor designet nu følger sproget, og hvor det stadig afviger. |
| `03-fejl-og-mangler.md` | Fase 1's fund med status: rettet i denne runde / Codex-opgave / ikke understøttet. Inkl. de to korrektioner til fase 1. |
| `04-visuelle-sammenligninger.md` | Før-beskrivelser fra baseline-koden og efter-skitserne (ved filnavn). Editor-skitsen er markeret forkastet — kun udseendet. |
| `05-aendringsoversigt.md` | Ændringer pr. commit og pr. fil, inkl. selvkritikkens 3 rettelser. |
| `06-motorkompatibilitetsmatrix.md` | Motor × parameter, kun med det koden beviser. |
| `07-testlog.md` | Ærlig teststatus: 0 tests kørt, intet kompileret; statisk kontrol beskrevet; konkrete testscenarier til Codex/brugeren. |
| `08-integration-codex.md` | Opgaver til Codex med fil, symbol og acceptkriterium — inkl. RVC-forslaget og testkonsekvensen. |
| `09-kvalitetsvurdering.md` | Scores 0–100 før/efter pr. side (statisk vurdering), selvkritik og ærlig afstand til 95/100. |
| `10-qol-og-research.md` | 40+ QoL-punkter (bygget / Codex-opgave / forslag) og research om motorer og RVC/Applio. |

## Hvad Codex skal overtage

1. **Slet SongComparison-testen** (`Tests/SongStudioTests.swift:147-152`) —
   ellers kompilerer testmålet ikke.
2. **Byg og enhedstest** hele runden, derefter fysisk iPhone-test efter
   scenarierne i `07-testlog.md`.
3. **Backend- og arkitekturopgaverne** i `08-integration-codex.md`: ægte
   motorparametre i payloads, PC cancel-endpoint + idempotent submit +
   job-timeout, baggrundssikker telefongenerering, notifikationskategori
   "song", maskot-musiktilstand + ægte fremdrift til Live Activity,
   MusicWorkbench-opgaverne, tekst-AI-fallback, WanGP/Flash-ærlighed,
   telefon-versioner, tidsstemplet tekst-versionsliste, unik coverkunst —
   og RVC-forslaget som konkret integrationsopgave.
4. **Ingen nye pakkeafhængigheder** er tilføjet i denne runde; der er intet
   nyt at godkende på den front.

## Ordlyd og brugerbeslutninger (vigtigt)

Valgmulighederne i studiet — genre, stemning, BPM, toneart, taktart, versioner,
vokalstil og stemmevalg — er **brugerens udtrykkelige ønske** og står synlige
og brugbare, som de er bygget. Intet af det er droppet. Det eneste, brugeren
afviste, var sangteksteditor-**skitsens** tætte udseende; editorens funktioner
blev bygget alligevel i en luftigere form (se `04`). Rimforslag blev ikke
bygget af ærlighedsgrunde — ikke som brugerønske (se `03` og `10`).
Seed/steps/kvalitet loves ikke, fordi motorerne ikke understøtter dem.
