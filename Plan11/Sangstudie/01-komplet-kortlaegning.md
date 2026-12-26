# 01 — Komplet kortlægning af sangområdet (før runden)

Kortlægningen beskriver baseline-koden, som runden byggede på
(`~/workspace/fadedai-plan11/App/` som tekstgrundlag, grenens udgangspunkt).
Linjetal er talt i baseline-filerne.

## 1. Kernefiler i `App/` — 16 filer

| Fil | Linjer (baseline) | Rolle |
|---|---:|---|
| `SongStudioView.swift` | 1.832 | Hele studie-UI'et: editor, paneler, lister, ark. Rundens største fil (2.318 linjer efter runden). |
| `SongStudio.swift` | 562 | Datamodeller: `SongDraft`, `SongJob`, `SongPrompt`-kontrakter, `SongLyricDrafts`, den nu fjernede `SongComparison`. |
| `PhoneSongStudio.swift` | 505 | Telefonruten: lokal generering via OfflineSongRuntime, `SongTextAssistant` (tekst-AI på telefonen), vokal-remix. |
| `MusicWorkbench.swift` | 409 | Lydværkstedets logik (mix, udsnit, effekter). Ejes af MusicWorkbench-holdet; ikke rørt i denne runde. |
| `ClonedVoiceView.swift` | 366 | Stemmestudiets UI: optagelse, prøver, kloning. |
| `MusicWorkbenchView.swift` | 346 | Lydværkstedets UI. Ikke rørt i denne runde. |
| `SongActivityLink.swift` | 338 | Live Activity / aktivitetslink til igangværende sangjob. |
| `SongStudioAPI.swift` | 330 | PC-ruten: `LiveAPI.createSong`, PC-profil-editor (`PCMediaProfiles`/`PCProfileEditor`), kataloghentning. |
| `SongStudioSession.swift` | 266 | Delt sessionstilstand: kladde, katalog, teksthistorik, PC-afsendelse (`submitPCSong`). |
| `SongRevisionChat.swift` | 192 | Revisionschatten: bas-rettelse og ny generering ud fra en færdig sang. |
| `ClonedVoiceManager.swift` | 187 | Klonede stemmers lager og livscyklus. |
| `SongReferenceAudio.swift` | 187 | Referencelyd til cover/remix: forberedelse og udsnit. |
| `SongPrompt.swift` | 113 | `SongPrompt.expanded(...)` — heuristisk prompt-udvidelse (genre/stemning) før motoren. |
| `ClonedVoice.swift` | 108 | Klonet-stemme-modellen. |
| `SongRevision.swift` | 84 | `SongRevisionPlan`, `SongBassEdit.parse` (8 eksakte bas-strenge, da/en). |
| `SongRevisionAudio.swift` | 48 | Den lokale bas-rettelse på lydfilen (to streaming-gennemløb, peak-normaliseret). |

De 11 filer, runden faktisk ændrede, ligger i leveringens `rettelser/App/` og
svarer til grenen `muse/sangstudie`: `SongStudio.swift`, `SongStudioAPI.swift`,
`SongStudioSession.swift`, `SongStudioView.swift`, `PhoneSongStudio.swift`,
`SongRevision.swift`, `SongRevisionChat.swift`, `SongRevisionAudio.swift`
(urørt efter efterprøvning), `ClonedVoice.swift`, `ClonedVoiceManager.swift`,
`ClonedVoiceView.swift`.

## 2. Runtime-pakker (`Dependencies/`)

| Pakke | Rolle i sangflowet |
|---|---|
| `OfflineSongRuntime` | ACE-Step 1.5 Turbo som lokal Swift-port på iPhone — selve telefonmotoren. |
| `MusicWorkbenchRuntime` | Lydbehandling til værkstedet, bl.a. `WorkbenchAudio` (udsnit/trim). |
| `ClonedVoiceRuntime` | Stemmekloning på enheden (sammen med OfflineVoiceRuntime). |
| `OfflineVoiceRuntime` | Lokal stemme-/talekørsel på enheden. |

## 3. Backend — Python (`backend/sweatcaster/`)

| Fil | Rolle |
|---|---|
| `song_studio.py` | Sangstudiets API: `fields()` læser kun kendte nøgler (ukendte ignoreres), håndhæver titel ≤ 100 tegn og prompt ≤ 1.500 tegn, vokaladskillelse ved bevaret vokal. |
| `song_engine.py` | Adapter til den officielle ACE-Step 1.5 async-API på PC'en ("ACE-Step API"). |
| `song_routes.py` | Ruter, bl.a. profilruterne: ikke-Flash-profiler kører via WanGP (`wgp.py`), Flash via `audio.cpp`. |
| `song_audio.py` | Lydhjælpere på PC-siden. |
| `song_remix.py` | Remix-/cover-behandling på PC-siden. |
| `song_stem_worker.py` | Stem-adskillelse (Demucs/BS-Roformer) som baggrundsarbejder. |

## 4. Indgange — 7+ steder, alle som sheets

`SongStudioView` åbnes udelukkende som sheet; der er **ingen** indgang fra
`AgentHubView`. Verificerede kaldesteder i baseline:

1. `ChatView.swift` — `.sheet(isPresented: $showSongStudio)`.
2. `HomeNavigation.swift` — `.sheet(isPresented: $showingSong)` samt
   `.studio`-ruten i samme fil.
3. `MusicView.swift` — `.sheet(isPresented: $showSongs)`.
4. `AgentPhoneChat.swift` — `.songStudio(let initial)` med en kladde udefra
   (går direkte til editoren, ikke forsiden).
5. `AssistantArtifactEditor.swift` — `.song`-artefakttypen.
6. `SongActivityLink.swift` — to sheet-kald (fra Live Activity/aktivitetslink).
7. `V0CreativeStudioView.swift` — `.sheet(isPresented: $showingSong)`.

## 5. Datamodeller

- **`SongDraft`** — den redigerbare kladde: titel, prompt, sangtekst,
  tekstvalg (`lyricsChoice`), tilstand (ny/remix m.fl.), varighed i sekunder,
  instrumental, `enhancePrompt`, `preserveRecordedVocal`, sprog, favorit,
  coverstyrke og referencelyd. Efter runden også: `bpm`, `musicalKey`,
  `timeSignature`, `versionCount` (1–4) og `vocalStylePrompt`, med manuel
  `Codable`, så gamle kladder uden de nye nøgler stadig kan indlæses.
- **`SongJob`** — det færdige/igangværende job: id, titel, prompt (den
  udvidede motorprompt), status, lydsti m.m. Efter runden også
  `engineLabel: String?` (nil for gamle job = "Ukendt motor").
- **`SongLyricDrafts`** — teksthistorik pr. tekstvalg (AI-tekst, egen tekst,
  importeret). Efter runden `Codable` og persisteret i UserDefaults.
- **`SongRevisionPlan`** — revisionskladde ud fra en færdig sang; efter runden
  med valgfri `revisedLyrics`.
- **Klonet stemme** (`ClonedVoice` + manager) — modelmappe på enheden; efter
  runden også `reference.wav` (originaloptagelse) og `image.jpg`
  (stemmebillede) ved siden af modellen for nye stemmer.

## 6. Flows

- **PC-ruten (hovedrute):** kladde → `SongStudioSession.submitPCSong` →
  `LiveAPI.createSong` → backend `song_studio.py`/`song_engine.py` →
  ACE-Step 1.5 på PC'en → job i kataloget → download til telefonen.
  Efter runden: `submitPCSongVersions` ved frisk oprettelse med flere
  versioner; retry-stien bruger fortsat `submitPCSong` (samme job-id).
- **Telefonruten:** kladde → `PhoneSongStudio.create` → OfflineSongRuntime
  (ACE-Step 1.5 Turbo, lokal Swift-port) → job i telefonens journal.
  Én sang pr. kald; `busy`-vogter.
- **Tekst-AI:** `SongTextAssistant` på telefonen (mindste klare lokale model)
  bygger sangtekst ud fra kladden; efter runden bruger planneren
  `promptWithMetadata()`, og `alternativeChorus`/`applyingAlternative`
  leverer alternativt omkvæd/bro.
- **Revision:** færdig sang → `SongRevisionChat` → enten lokal bas-rettelse
  (`SongRevisionAudio.adjust`, kun ved eksakt bas-instruktion og uændret
  tekst) eller ny generering via `SongRevisionPlan.draft` på PC- eller
  telefonruten.
- **Bevaret vokal:** ved uændret tekst isoleres den indspillede vokal
  (telefon: `SongVocalRemix.prepare`; PC: backendens stem-adskillelse) og
  mikses tilbage over ny musik. Ved ændret tekst synges teksten af en ny
  genereret stemme (`preserveRecordedVocal = false`).
- **Chat-ruten:** `AssistantJobs.swift` kalder `api.createSong` direkte med
  en kladde, hvis `versionCount` altid er 1 — upåvirket af versionsløkken.
