# 05 — Implementerede forbedringer (Runde 05, hold V1/V2)

Status for alle punkter: **implementeret — statisk kontrolleret, ikke kompileret/enhedstestet**.
Intet er verificeret på en fysisk iPhone eller PC.
Verificeret mod grenen `muse/video` af koordinatoren i det endelige
selvkritik-gennemsyn (se 11-selvkitik.md, endeligt afsnit).

Commits på `muse/video` oven på base `07fbee5`:
- Punkterne 1–4 (V1): `7abd629f9272579b6f8c91d52f99303cddb64cae`
- Punkterne 5–8 (V2): `644fb0846e3fa8a6da9306fd68e6825d05c5dcff`
- Dokumentation 01–11 + README: `03d6961776f36620cb9ba7f8af8c10868e95ae8b`
- Selvkritik-rettelser + disse doc-opdateringer: HEAD-committen oven på
  `644fb08` med beskeden »Plan 11 Runde 05: selvkritik-rettelser — kamera-sætningsform, ærlig ShareLink-tekst, endelig dokumentation«.

| # | Forbedring | Hvad det løser (jf. 03) |
|---|---|---|
| 1 | Kamera-presets som prompt-chips på generering | Del af #12 — kamera bliver et valg i stedet for hårdkodet; formuleret som positiv prompttekst (Runway-mønster, se 10) | — `7abd629` |
| 2 | Seed vist på iPhone-resultat | Del af #12 — resultatet bliver reproducerbart/dokumenterbart, selv om seed endnu ikke kan indtastes | — `7abd629` |
| 3 | Færdig-notifikationer koblet på `JobNotifications` | #3 — generering bruger nu samme notifikationsvej som klipsporet | — `7abd629` |
| 4 | Ærlig V0-underteksttekst | #11 — toggle lover ikke længere en funktion, der ikke findes | — `7abd629` |
| 5 | Veo med i "Gemte videoer" | Del af #6 — cloud-resultater lander samme sted som de øvrige gemte | — `644fb08` |
| 6 | Favoritter til gemte videoer | #14 (delvist) — markering findes nu; duplikering mangler stadig | — `644fb08` |
| 7 | Reel "Gem i Fotos" for video | #15 + #18 — gemmer nu i Fotos, ikke kun app-intern mappe | — `644fb08` |
| 8 | Ærlige del/gem-tekster | #17 + #18 — labels siger nu, hvad der faktisk sker | — `644fb08`; tre resterende »Gem eller del video«-ShareLinks rettet til »Del video« i selvkritik-committen |

## Bevidst IKKE i denne runde (går til Codex, se 08)

PC cancel-endpoint, storyboard, Lumi-continue-kalder, editor-transskription via
lokal Whisper, montage-overgange + split ved playhead, autosave i editor,
ægte projektbibliotek, format-/opløsningsvælger, dansk→engelsk promptoversættelse.

---

## Runde 05B

Status for **alle** punkter i Runde 05B: **implementeret — statisk kontrolleret**.
Intet fra 05B er kompileret, enhedstestet eller testet på en fysisk iPhone.
Kontrollen er parentes-/klammebalance, diff-gennemgang mod grenen
`muse/video` @ `b3a957f7907648ea722565aaafda51af683066e4` og
signaturkrydstjek mod frisk læste definitioner — se de fire BYGGELOG.md
i leveringen (projekt, lumi, editor, montage). Kode-commit: `52923801a5bb3adda20e97cd67bc78acd292791c`
(indsættes af koordinatoren ved push; se README).

Runde 05B bygger videre på Runde 05 ovenfor og lukker i kode en række af de
punkter, Runde 05 sendte til Codex (08). Hvad der beviseligt stadig kræver
motor/backend, står i den reducerede liste i 08.

### 1. Projektbibliotek + jobkø/status

Alle punkter: **implementeret — statisk kontrolleret**.

- **Kilde-typede poster.** Biblioteket bygger nu `SavedVideoEntry`
  (fil + `SavedVideoSource` + evt. klip) i stedet for kun flade filer.
  Kilden udledes af mappen og vises som kildemærke under hvert
  `DashboardVideoCard`. `savedVideos` holdes synkroniseret som
  `entries.map(\.file)`, så eksisterende adfærd (favoritter, Fotos-gem,
  sletning af flade poster, joblisten) er uændret.
- **GamingClips som 4. kilde.** Ved siden af Gemte/iPhone/Veo flettes poster
  fra `GamingClipStorage.shared.load()` + `playback(_:)` asynkront ind
  (storage er en actor). GamingClip-poster åbnes med den almindelige
  `Preview(media:)` og slettes via `GamingClipStorage.shared.remove(_:)`;
  flade poster slettes som hidtil via `LocalFileStore`. Mens
  `PhoneVideoStudio` arbejder, udelades kun dens egen mappe — som hidtil.
  Favorit-filteret virker nu på entries. `.clips`-siden i
  `VideoStudioView` fodrer den udvidede liste i `SavedVideoStage`.
- **Duplikering pr. type** (ny »Flere handlinger«-menu pr. post; udfaldet
  vises i `libraryNotice` øverst i listen):
  - `.saved`: `LocalFileStore.copyProtectedFile` til SavedVideos med det
    eksisterende dato + UUID-prefix-6-navnemønster (samme som `saveVideo`).
  - `.phone`: kopi til `PhoneVideoStudio.publicOutput` med nyt UUID-filnavn
    (samme mønster som `PhoneVideoStudio` selv bruger).
  - `.veo` med job: filkopi til `VeoCloudLibrary.video(newID)` + nyt
    `VeoCloudJob(state: .ready)` med samme prompt/model (uden operation/
    downloadURL) via `VeoCloudLibrary.save(_:)`; ved fejl fjernes kopien
    igen. Veo-fil uden job: flad UUID-kopi i Veo-mappen.
  - `.gamingClip`: `GamingClipStorage.importClip(_:title:parentID:)` med
    det gamle klip som `parentID`.
  Kopien fremstår som sin egen post og kan slettes som alle andre poster
  (Veo-kopien kan desuden fjernes i Veo-visningen).
- **Fortsæt — kun hvor metadata findes** (»Fortsæt…« i samme menu, kun når
  en fortsættelse kan udledes; præsenteres i de eksisterende studier via
  `SavedVideoContinueSheet`):
  - Veo-post med matchende job → `VeoCloudVideo` med job-prompt + job-model
    (`initialPrompt` + ny `initialModel`; vælges i `loadModels()`, når den
    findes i kataloget, ellers den hidtidige fast/første-logik).
  - `.saved`-post med PC-navnemønster + læsbar kvittering for den aktuelt
    forbundne PC (`queueTarget`) → `PCVideoGenerationView` med
    kvitteringens prompt.
  - `.phone`-post, der er `PhoneVideoStudio.shared.result`, med
    `resultPrompt` → `PhoneVideoPanel` med prompten forudfyldt.
  - GamingClip-post → `GamingClipEditor(clip:)` med klippets settings.
  Gamle filer uden metadata får bevidst ingen fortsæt-knap: der er ingen
  gemt prompt/model at fortsætte fra. Seed-genkørsel er ikke bygget
  (`resultSeed` bruges ikke som knap — se 08).
- **Kø/status-sektion i `.jobs`** (`SharedVideoQueueStatusView`, indsat
  øverst i `jobSection` før »Dine videojobs«). Kun læsning af delte stores —
  intet arbejde startes:
  - iPhone-lokal: `PhoneVideoStudio.shared` (`@ObservedObject`) — busy/
    status/fraction (ProgressView kun ved fraction) og færdigt resultat.
  - Veo: `VeoCloudLibrary.shared.jobs` — kun `.submitting` (Venter) og
    `.working` (I gang), med prompt.
  - Chat-video: `AssistantJobs.shared.records`, hvor `isVideo` og state er
    queued/running/waiting, med `record.message`.
  - PC-studio: kvittering for `queueTarget` læses i `.task(id: queueTarget)`;
    derefter polles `api.studioVideo(receipt.wireID)` hvert 4. sekund
    (samme mønster som `AssistantJobs.followVideo`), status via
    `PCStudioVideoJob.statusTitle`. Uden api/target/kvittering vises
    sektionen ikke for denne kilde.
  - Lumi: id fra `@AppStorage(AppStorageKeys.lumiPendingVideoJob)`; polles
    med `api.lumiVideoStatus(id:)` hvert 12. sekund (samme interval som
    `LumiStudioActions`). Kun statusstreng + besked vises — **ingen
    procent** (backend giver ingen).
  - Montage: `GamingMontage.shared` — working/fraction/status/result
    (delt instans fra montage-delen, se pkt. 4 nedenfor).
  Sektionen vises kun, når mindst én kilde har indhold. Pollene hænger på
  den yderste `Group`, så PC-kvitteringen også opdages, mens kortet er
  skjult.
  Kendt afhængighed: mod grenen helt alene kompilerer montage-linjen ikke,
  før montage-leveringen med `GamingMontage.shared` er samlet med — de to
  leveringer hører sammen.

### 2. Lumi — continue-kalder, »Forlæng videoen« og sessions-storyboard

Alle punkter: **implementeret — statisk kontrolleret**.

- **`lumiContinueVideo`-kalder + whitelist.** Ny
  `LiveAPI.lumiContinueVideo(previous:prompt:)` i `App/APIModules.swift`,
  modelleret 1:1 på `lumiStartVideo`: samme `lumiRequest`/`lumiURL`-vej
  (POST `/api/modules/v1/lumi/{bot_id}/private-video-continue`), engine fra
  samme `UserDefaults`-nøgle `"lumi.videoEngine"` (`"quality"` ellers
  `"fast"`), timeout 30 s, body `{prompt, previous: <uuid-lowercased>,
  engine}`. Aktionen `"private-video-continue"` er tilføjet til
  whitelist'en i `lumiData(_:body:timeout:)`, så kaldet ikke længere
  afvises klientside med `APIError.input`.
- **»Forlæng videoen« (kun private jobs).** Ny sektion
  (`videoContinueSection`, `FadedCard`) i `App/LumiStudio.swift`, indsat
  efter slet-fra-PC-blokken og kun vist ved `videoOnly && videoResultID != nil`
  — den private vej, hvor `privateSession` bruges. Offentlige job ville give
  404 fra PC'en, så sektionen vises bevidst ikke for dem (rest til Codex,
  se 08). Promptfelt (1–4 linjer) + knap; knappen er deaktiveret ved `busy`,
  manglende `api` eller ugyldig prompt (`isValidPrompt(_:for: 2)`,
  1–1.000 tegn). Hjælpeteksten er ærlig og kort: »Forlængelse er kun mulig
  i kort tid efter færdiggørelsen – PC'en beholder klippet i få minutter.«
  Selve forlængelsen (`continueVideo()` i `LumiStudioActions.swift`) kører
  gennem den eksisterende `finishVideo`-polling; resultatet (det
  sammenføjede klip fra PC'en) bliver det nye aktuelle resultat, og
  `videoResultID` peger på det nye job, så der kan forlænges igen. Ændrer
  sessionen sig under kaldet (`studioRevision`), fjernes det nye job igen
  med `lumiRemoveVideo` — samme mønster som i `send()`. Fejl: 404 →
  »Opdatér FadedAI på PC'en for at bruge denne videofunktion.« (samme streng
  som i `send()`); 409 → »Der kører allerede en video på PC'en. Vent, til
  den er færdig.«; øvrige fejl via det eksisterende `show(_:)`/`notice`-mønster.
- **Sessions-storyboard »Denne session«.** Ny type `LumiVideoClip`
  (job-id, prompt, lokal scratch-fil). `finishVideo` appender hvert færdigt
  klip til `videoChain` (samme job-id erstatter en evt. tidligere post, så
  genoptaget polling ikke dublerer). Strimlen (`videoChainStrip`) vises
  direkte under afspilleren, kun ved `videoChain.count >= 2`, med
  overskriften »Denne session« og teksten »Sessionens klip i rækkefølge.
  Listen gemmes ikke og forsvinder, når du lukker.« Hvert kort viser en
  **live-genereret miniature** (`LumiVideoClipThumbnail` med
  `AVAssetImageGenerator` efter `StudioFrameTimeline`-mønstret, billede ved
  10 % af varigheden — intet caches eller gemmes), prompten som kort tekst
  (tom prompt → »Video«, fx ved genoptaget job) og en cyan kant +
  »Nyeste«-markering på det nyeste klip. Kæden vedligeholdes ved sletning
  (`deletePreview`/`deleteVideoResult`) og nulstilles ved
  `discardStudioSession()` (scratch-mappen slettes som før). Storyboardet
  er bevidst kun i sessionen — vedvarende storyboard kræver backend (se 08).
  `LumiScenes` (chat-scenekort) er bevidst ikke brugt som storyboard.
- **`finishVideo` skriver nu `Lumi-<jobid>.mp4`.** Filnavnet er unikt pr.
  job i stedet for det faste `"Lumi.mp4"` — nødvendigt, fordi kæden
  beholder én fil pr. klip; med det faste navn ville et senere resultat
  overskrive tidligere klips filer, og alle miniaturer ville vise samme
  klip. `finishVideo(id:api:revision:prompt:)` har fået en valgfri
  prompt-parameter med default, så eksisterende kald
  (`resumeVideoIfNeeded`) er uændrede og kildekompatible; `send()`s
  videogrén sender nu startklippets prompt med. Afspiller, deling og
  sletning bruger `videoFile`-URL'en, ikke navnet. Se selvkritikken i 11
  om denne adfærdsændring.

### 3. Editor — versioner, chat-plan-autosave og ægte kladde-autosave

Alle punkter: **implementeret — statisk kontrolleret**.

- **`Revision.savedAt` + `restoreRevision(at:)` + versionsliste.**
  `GamingClip.Revision` har fået `var savedAt: Date? = nil`
  (bagudkompatibel Codable, samme mønster som `chapters`).
  `GamingClipStorage.save(_:for:)` stempler den afgående revision med
  `departing.savedAt = old.updated` (dens reelle gemmetidspunkt) før den
  lægges i `clip.revisions` (uændret `prefix(3)`-rotation). Ny
  `GamingClipStorage.restoreRevision(at:for:)` bytter aktuel version med
  `revisions[index]` — den forladte version sættes ind på samme plads
  (med `savedAt = clip.updated`), så gendannelse er reversibel, og loftet
  på 3 revisioner bevares. `restorePrevious(_:)` er bevaret som tynd
  wrapper (`restoreRevision(at: 0, …)`), så eksisterende kaldere (bl.a.
  `AssistantArtifactEditor`) ikke brydes. Spejlet på `GamingClipLibrary`
  med working-guard og notice ved fejl/succes. I `clipCard`
  (`GamingClipsView`) viser en ny versionsliste under den uændrede
  »Fortryd sidste klipning«-knap én række pr. revision: »Version fra
  <dato + tid>« (kun når `savedAt` findes; ældre versioner uden feltet
  vises ærligt som »Tidligere version« uden tid), »Varighed X,X sek.« og
  knappen »Gendan denne version«.
- **Chat-plan-autosave.** `GamingClip` har fået
  `var chatPlan: GamingEditPlan? = nil` (bagudkompatibel Codable). Ny
  `GamingClipStorage.setChatPlan(_:for:)` efter `setChapters`-mønstret:
  validerer før persist (`plan.segments(duration: max(clip.duration,
  plan.trimEnd))` + `clip.safe`) og persisterer via eksisterende `persist`.
  Library-spejlet sætter bevidst ikke `working` og melder kun fejl som
  notice, så autosave ikke forstyrrer chatten. I `GamingClipChat` gemmes
  debounced: `.onReceive(editor.$plan.debounce(for: .seconds(1),
  scheduler: RunLoop.main))` → `setChatPlan`. Ved åbning gendannes
  `clip.chatPlan` som startplan via ny
  `GamingClipRevision.restoreChatPlan(_:duration:)` (kun når der ikke
  allerede er en plan, editoren ikke er busy, og planen stadig validerer
  mod klippets aktuelle varighed) med historiklinjen »Gendannet plan: …«.
  Ærlig grænse: kun selve `GamingEditPlan` (trim/slow/volumener/
  useMusic-flag) gemmes — `GamingAudioMix`-musikvalget er en separat type
  og autosaves ikke her (rest til Codex, se 08). Hverken `setChatPlan`
  eller `saveDraft` sætter `clip.updated`, så autosave ikke omordner
  klipbiblioteket løbende.
- **Ægte kladde-autosave i den manuelle editor.** Ny pakke-callback
  `onEditingConfigurationChanged` i VideoEditorKit (se kontraktrettelsen
  nedenfor og selvkritikken i 11): `VideoEditorCallbacks` har fået det
  valgfrie felt + init-parameter sidst med default `nil`
  (`onSaveStateChanged` er ikke brugt nogen steder i Swift-kode), begge
  `VideoEditorView`-convenience-initializers sender den videre, og
  `handleEditingConfigurationChange()` udsender den umiddelbart efter det
  eksisterende statiske kald med
  `editorViewModel.currentEditingConfiguration()`. Hosten
  (`GamingClipEditor`) sender den videre som
  `Task { await library.saveDraft($0, for: clip) }`.
  `GamingClip` har fået `var draftSettings: VideoEditingConfiguration? = nil`
  og `var draftUpdated: Date? = nil` (bagudkompatibel Codable). Ny
  `GamingClipStorage.saveDraft(_:for:)`:
  - Stemmekopi: findes `configuration.audio.recordedClip`, kopieres filen
    ind i klippets mappe under det faste navn `voice-draft.m4a`, og den
    gemte kladdes URL remappes til den fil (er kilden allerede kladdefilen
    selv ved genåbnet editor, springes kopien over).
  - Skriver kun ved reelt ændret `continuousSaveFingerprint` i forhold til
    gemt kladde (`draftSettings ?? settings`); før sammenligning
    normaliseres `recordedClip.url` på begge sider til kladdefilens URL,
    fordi fingeraftrykket ellers altid ville afvige alene på grund af
    remappingen.
  - Sætter `draftUpdated = Date()` ved skrivning og validerer med
    `clip.safe` før persist. Library-spejlet er uden `working`-flag og
    uden notice ved fejl (editoren ligger ovenpå; næste ændring prøver igen).
  `configuration(_:)` foretrækker nu `draftSettings ?? settings`, så
  genåbning genoptager kladden (stemmen remappes til `voice-draft.m4a`
  eller ryddes, hvis filen mangler; settings-grenen via `clip.voice` er
  urørt). `save(_:for:)` nulstiller kladden og sletter `voice-draft.m4a`
  efter commit. Versionslisten i `clipCard` viser kladden øverst som
  »Ugemt kladde · <dato + tid>« (fra `draftUpdated`), når `draftSettings`
  findes — bevidst ikke som en gemt version.
  Kontraktrettelse: callbacken er en bevidst FadedAI-beslutning,
  dokumenteret tre steder i pakken (VideoEditorKit `README.md` under
  Save Behavior, `AGENTS.md`s Must Preserve-linje og
  `FADEDAI-INTEGRATION.md`, alle dateret 2026-12-27, Plan 11 Runde 05B).
  `onSavedVideo` er fortsat den eneste renderede gemning. Se 11.

### 4. Montage — ægte crossfade + delt instans

Alle punkter: **implementeret — statisk kontrolleret**.

- **Ægte crossfade.** Ny type
  `GamingMontageTransition { .none; .crossfade(seconds: Double) }`;
  `GamingMontage.start(clips:format:mix:matchMusic:transition:)` har fået
  `transition` som sidste parameter med default `.none` — alle eksisterende
  kald er uændrede, og `.none`-vejen kører ordret uændret (ét video- + ét
  lydspor, sekventiel cursor, én instruktion pr. klip). »Ingen« er
  standard i UI.
  Crossfade-vejen:
  - To alternerende videospor + to alternerende spill-lydspor; klip *i*
    lægges på spor `i % 2`. MatchMusic-trimning sker før D-beregning med
    samme `AssistantAudioMetrics.cutDuration(...)` og samme
    kildeudsnit/intersection-logik for lyd som i `.none`; hvert klips
    fitted letterbox-transform beregnes med den oprindelige formel.
  - **D-regel** pr. grænse *i*: `D = min(valgt, 0,5 × min(varighed_i,
    varighed_{i+1}))`; `D < 0,1 s → D = 0` (hårdt klip).
    `start_0 = 0`; `start_{i+1} = start_i + varighed_i − D_i`. Video og lyd
    indsættes med samme kildeudsnit og samme `at:`-tid.
  - Instruktioner dækker `[0, slutSidsteKlip)` sammenhængende uden
    huller/overlap: solo-afsnit = én instruktion med ét lag (fitted
    transform + opacity 1); overgangsvinduet `[start_{i+1}, start_{i+1}+D)`
    = én instruktion med to lag — udgående `setOpacityRamp(1→0, vinduet)`,
    indgående `setOpacityRamp(0→1, vinduet)`, begge med deres klips fitted
    transform ved vinduets start. Solo-afsnit med varighed 0 udelades.
    Ingen fade fra/til sort ved første/sidste klip. Slut-cursoren er
    `starts[sidste] + varighed[sidste]` og bruges til musik-anvendelse og
    varighedstjek i den fælles hale.
  - Lyd-ramps: `GamingAudioComposer.apply(..., transitions: [CMTimeRange] = [])`
    har fået et valgfrit sidste parameter (standard tom ⇒
    `GamingClipRevision`-kaldet og `.none`-vejen er uændrede; musik/speak-
    blokken er ikke rørt). Kun ved præcis 2 spill-spor får hvert vindue med
    varighed > 0: udgående spor (grænse % 2) `setVolumeRamp(gameVolume→0)`,
    indgående spor ((grænse+1) % 2) `setVolumeRamp(0→gameVolume)`.
    `transitionWindows` får ét vindue pr. grænse i rækkefølge — også
    nul-varighedsvinduer ved hårde klip — så grænseindekset bevarer
    pariteten i lyd-rampene (se selvkritikken i 11). Efter en udgående
    ramp sættes desuden `setVolume(gameVolume, at: window.end)` på det
    udgående spor, så næste klip på samme spor ikke arver volumen 0.
  - UI (kun `GamingMontageView`): segmenteret `Picker("Overgang")` med
    Ingen/Crossfade direkte under Format-Pickeren; ved Crossfade en
    segmenteret `Picker("Varighed")` med 0,3 / 0,5 / 1,0 sek. (standard
    0,5). Begge `.disabled(montage.working)` som Format-Pickeren.
    Startknappen sender `transition: montageTransition` med.
- **`GamingMontage.shared`.** Første medlem af klassen:
  `static let shared = GamingMontage()` (klassen er `@MainActor`,
  `ObservableObject`, uden eksplicit init/påkrævede parametre).
  `GamingMontageView` bruger nu
  `@ObservedObject private var montage = GamingMontage.shared` i stedet
  for sin egen `@StateObject`, så kø/status-sektionen (pkt. 1) kan læse
  de uændrede `@Published`-navne `working`/`fraction`/`status`/`result`.
  Motorlogikken er ikke ændret af dette punkt. Konsekvensen for viewets
  `onDisappear`-annullering er beskrevet ærligt i 11.

## Bevidst IKKE i Runde 05B (går til Codex, se 08)

PC cancel-endpoint, split ved playhead, editor-transskription via lokal
Whisper, format-/opløsningsvalg i motorer/eksport, dansk→engelsk
promptoversættelse, designoprensning — samt de nye backend-rester fra 05B:
vedvarende Lumi-storyboard, forlængelse af ikke-private klip,
PC-resultatliste-API, WanGP jobmodel/status, seed-genkørsel på iPhone,
Lumi-resultater i biblioteket og musik-autosave i chat-planen. Se 08 for
den reducerede liste med kodebegrundelse pr. punkt.
