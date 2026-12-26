# 05 — Ændringsoversigt pr. commit og pr. fil

Kilder: kodeholdets ændringslogge Del B (model/motor) og Del C (tekst-AI,
revision, telefonflow) samt koordinatorens verificerede fakta om runden.

## Pr. commit

### `dbc6d45` — "Plan 11 Sangstudie: forside, teksteditor, ærlige felter, stemme som sangstemme"

10 filer ændret. `SongRevisionAudio.swift` blev efterprøvet og bevidst
leveret urørt (byte-identisk; den lokale bas-sti er den reelle sti, UI nu
lover). Indhold:

- Reel studieforside (Lav en sang · Tekst med AI · Remix · Instrumental ·
  Mine stemmer · Mine sange · Seneste · Igangværende).
- Simpel generering med idé-felt og redigerbare AI-forslag (genre/stemning)
  før generering.
- Opret-knappens 5 betydninger delt i 9 entydige knapper; generering har
  præcis én knap ("Generér sang").
- Avancerede felter (BPM valideret 40–240, toneart, taktart, versioner 1–4,
  vokalstil) serialiseret via `SongDraft.promptWithMetadata()` til PC-API
  (`LiveAPI.createSong`) og telefon-planneren (`PhoneSongStudio` linje 12
  og 336).
- Versioner på PC-ruten via `submitPCSongVersions` (sekventiel, id 1
  bevaret, " · version N", ærlig delvis-besked). Telefonruten opretter én
  sang (begrænsning).
- `SongJob.engineLabel` stemples ved oprettelse på begge ruter med kodens
  egne navne (`SongEngineLabel`); gamle job viser "Ukendt motor".
- Mine sange: motor + dato + favorit + duplikér (`SongDraft.fromJob`) +
  sangtekst + palet-gradient-covers.
- Sangteksteditor: luftig linjeafstand, tegntæller, én diskret •••-menu
  (afsnitsindsættelse [Verse]/[Chorus]/[Bridge]/[Intro]/[Outro], Fortryd via
  feltets undo, Ryd gemte sangtekster med scope-tekst), persistent
  teksthistorik (UserDefaults, `SongLyricDrafts` Codable).
- Alternativt omkvæd via `SongTextAssistant.alternativeChorus` /
  `applyingAlternative` (generér → review-ark → "Brug teksten").
- Ærlig revisions-UI: label før afsendelse ("Lokal rettelse · bas" vs
  "Ny generering") + konsekvens-tekst; tekst reelt redigerbar (ændret tekst
  sætter `preserveRecordedVocal=false`); afspilningsknap altid
  synlig/disabled med forklaring.
- Klonet stemme som sangstemme: nye stemmer gemmer `reference.wav`
  (`SongReferenceAudio.prepare`); `songReferenceData(for:)` validerer
  strengt (RIFF, 45–12.000.000 bytes) og returnerer ærligt `nil` for gamle
  stemmer, hvis originaloptagelse aldrig blev gemt.
- Stemmestudie: ægte trim (`WorkbenchAudio.excerpt`), ægte kvalitetsmåling
  (stilhed %/klip % med kodens egne tærskler), stemmebillede som `image.jpg`,
  slettedialog med fuldt scope.
- Alle 12 genrer har billedknapper; 30-sek.-låsen forklaret 3 steder.
- Død `SongComparison` fjernet (0 produktionskaldere verificeret i hele
  repoet).

### `e525add` — selvkritik-rettelser (kun `SongStudioView.swift`)

1. BPM-interval i UI 30...300 → **40...240**, så UI matcher valideringen
   40–240.
2. `duplicateProject` bruger nu `SongDraft.fromJob` i stedet for en håndlavet
   kopi, der mistede `enhancePrompt=false` og ville dobbelt-udvide prompten.
3. Forsidens stemme-slettedialog nævner nu også **sangreference og
   stemmebillede**, som faktisk slettes.

### `028fe68` — ærlighedsrettelse ved versions-stepperen

Caption i det avancerede panel (`advancedPanel` i `SongStudioView.swift`):
når telefonruten er valgt (`onPhone`) og `versionCount > 1`, vises teksten
"Flere versioner gælder, når sangen laves på PC'en. På iPhone laves én sang
ad gangen." Verificeret i grenens faktiske fil før dokumentations-push
(2.322 linjer; captionen står umiddelbart efter versions-stepperen).
Selve telefon-begrænsningen (én sang pr. kald) er uændret; en egentlig
versionsløkke på telefonruten er fortsat en Codex-opgave (`08` pkt. 9).

## Pr. fil

| Fil | Ændringer |
|---|---|
| `SongStudio.swift` | Nye `SongDraft`-felter (bpm/toneart/taktart/versioner/vokalstil) + valideringer + `promptWithMetadata()`; manuel `Codable` (bagudkompatibilitet); `SongJob.engineLabel` + `SongEngineLabel`; `SongDraft.fromJob`; `SongLyricDrafts` Codable; `SongComparison` fjernet. |
| `SongStudioAPI.swift` | `LiveAPI.createSong` bygger prompt via `promptWithMetadata()`, gen-tjekker 1.500-tegnsgrænsen efter udvidelse, stempler `engineLabel = .pc`. Profil-editorens afsendelse bevidst uændret. |
| `SongStudioSession.swift` | `submitPCSongVersions` (sekventiel løkke, idempotens, delvis-beskeder); teksthistorik indlæses i `init()` fra UserDefaults og gemmes ved ændringer; `startEditing` nulstiller ikke længere historikken; `clearLyricDrafts()`. |
| `SongStudioView.swift` | Forside, simpel generering, 9 entydige knapper, avanceret panel, sangteksteditor (•••-menu, tegntæller, historik-knap), alternativt-omkvæd-ark, Mine sange (motor/dato/favorit/duplikér/covers), stemme som sangstemme, slettedialoger med scope; plus de 3 selvkritik-rettelser i `e525add`. |
| `PhoneSongStudio.swift` | Kun `SongTextAssistant` rørt af Del C: `alternativeChorus`, `parseAlternative`, `applyingAlternative` + sektionshjælpere; Del B-afhængighederne (promptWithMetadata på linje 12 og i `create`, `engineLabel = .phone`) flettet ind — linje 12 + 336 i den leverede fil. |
| `SongRevision.swift` | `SongRevisionPlan.draft(..., revisedLyrics:)`: ændret tekst sættes på kladden og `preserveRecordedVocal=false`; validering uændret ellers. |
| `SongRevisionChat.swift` | `SongRevisionLyricsDraft` (redigerbar tekstkopi kun til chatten); label + konsekvens-tekst før afsendelse; send-knappens navn følger handlingen; afspilningsknap altid synlig; baggrunds-advarsel på iPhone; forsøgs-idempotens sammenligner også afsendt tekst. |
| `SongRevisionAudio.swift` | **Ingen ændring** — efterprøvet og leveret identisk. |
| `ClonedVoice.swift` / `ClonedVoiceManager.swift` / `ClonedVoiceView.swift` | `reference.wav` for nye stemmer, streng validering i `songReferenceData(for:)`, ægte trim og kvalitetsmåling, `image.jpg`-stemmebillede, slettescope, 30-sek.-forklaringer. |

## Ikke ændret (bevidst)

- Ingen backend-Python er ændret: `fields()` ignorerer ukendte nøgler og
  håndhæver allerede titel ≤ 100 og prompt ≤ 1.500.
- MusicWorkbench-filerne er ikke rørt (andet filejerskab).
- Ingen nye pakkeafhængigheder.
- Ingen build, ingen merge, ingen PR i denne runde.
