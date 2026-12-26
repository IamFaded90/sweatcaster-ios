# 05 · Implementerede forbedringer pr. hold

Base `07fbee5` → alle commits på `muse/billedstudie`. **Intet er kompileret eller enhedstestet i denne runde** (se 07).

## Hold C — modelregister og ærlig modelidentitet
**Commit [`a730e36`](https://github.com/IamFaded90/sweatcaster-ios/commit/a730e361ddf386e2901e631edf0c69c17c44c5a4)**
- Nyt samlet register `StudioImageModelRegistryView` i `App/StudioImageControls.swift`, indsat i `App/PhoneModelsView.swift` (billedsektionen): én række pr. model fra iPhone (`StudioImageModel`), PC-Lumi (`StudioPCImageModel` med `registryStatus(for:)`), PC-WanGP (`PCMediaProfiles.Kind.image.choices` genbrugt — hentning/visning duplikeres ikke) og Cloud (NVIDIA).
- Ærlighed: "Hastighed er ikke målt" på hver række; RealVisXL = "Status bekræftes først ved generering" (`allows` uændret); PC-FLUX-rækker viser "Negativ prompt virker ikke på denne motor".
- Navneadskillelse: NVIDIA hedder nu "FLUX 3 Image Klein · Cloud (NVIDIA)" i `App/NvidiaCloud.swift`; WanGP-profilen vises som "FLUX.3 Klein · PC" i registeret. Retter F3, F5, M1 (delvist), F2 (som tekst).

## Hold A — studiets kerne
**Commits [`921aec6`](https://github.com/IamFaded90/sweatcaster-ios/commit/921aec68103d1a5b9d2f742914c26a33fc9be54b) og [`e13aba7`](https://github.com/IamFaded90/sweatcaster-ios/commit/e13aba7152ddcc6c0e5d97addc9f6cc0881c0744)**
- **Stilkatalog:** `StudioImageStyle.builtIn` med **19 stile** (inkl. de oprindelige Foto/Akvarel/Tegning — "Foto" genkendes stadig som alias for Fotorealistisk, så gamle prompter/favoritter virker) i `App/OfflineStudioTypes.swift`; visuel vælger med ikon/gradient-fliser + **egne stile** (gem/slet, `StudioCustomStyle`, AppStorage) i `App/OfflineStudioImages.swift`. Retter M9.
- **Fremviser-handlinger:** Del / Favorit / Info i `StudioImageViewer` via nyt fælles `StudioImageSidecar` (samme `<billede>.png.json`-format som galleriet). Private billeder får bevidst ingen række (de lever kun i hukommelsen). Retter D2.
- **Visuel forside:** `studioHomeFront` med statuskort under generering og 8 fliser (Skab, Redigér, Reference fra Fotos, Variationer ×4, Forstør til 4K, Fjern baggrund, Mine billeder, Favoritter) + Seneste-række. Retter D1.
- **Beskrivelsesbygger:** Chips for motiv/lys/vinkel + aktiv stils engelske tilføjelse samles til en **synlig, redigerbar** prompt — ingen skjult prompt-magi, ingen påstået AI-oversættelse.
- **Reference fra Filer:** `.fileImporter` i `App/OfflineStudio.swift` + `loadReferenceFile` med samme nedskalering og privat-håndtering som foto-vælgeren. Retter M10.
- **Fjern baggrund i studiet:** `removeImageBackground` genbruger `LocalBackgroundRemoval` (Vision); resultatet gemmes som **nyt** billede med metadata — originalen røres ikke; privat vej går kun til hukommelsen. Retter M6 (studie-delen).
- **Færdig-notifikation:** `JobNotifications.shared.completed(kind: "image", …)` i `App/OfflineStudioImageProcessing.swift` — **kun** ikke-privat (`!request.isPrivate && !privateSession`), titel uden prompt/indhold. Retter M7.
- **Ærlig PC-modeltekst:** Generisk PC-vej skriver nu `model = "PC · generisk"` i stedet for det falske "Stable Diffusion 1.5"-stempel. Retter F1.

## Hold B — galleri, Lumi og værksted
**Commits [`15b09a6`](https://github.com/IamFaded90/sweatcaster-ios/commit/15b09a635a018ec4dfe933040545ac6070508b7f) og [`9c15fd2`](https://github.com/IamFaded90/sweatcaster-ios/commit/9c15fd27269545a6ef4a317be117494498194441)**
- **Galleri-søgning:** Tekstsøgning i prompt, tags og model fra sidecar-metadata (`.searchable`), ved siden af de eksisterende filtre. **Sortering:** Nyeste/Ældste/Model (A–Å). **Tag-chips:** "Samlinger · dine mest brugte tags" (top 8) — ærligt bygget på tags, fordi datamodellen ikke har mapper. Retter M5 (mapper udestår, se 08).
- **Fjern baggrund i galleri:** `removeGalleryBackground` genbruger `LocalBackgroundRemoval`; nyt billede + tagget "baggrund fjernet"; **deaktiveret i privat session med forklaringstekst** (resultatet ville skulle på disk). Retter M6 (galleri-delen).
- **Ærlig 4K-tekst:** "Opgrader til 4K" → "Forstør til 4K" + fast tekst "Forstørrelse til 4K sker med interpolation — ikke AI-opskalering." Retter F4.
- **Lumi → galleri:** "Gem i galleri" i `App/LumiStudio.swift`/`LumiStudioActions.swift` kopierer billedet til StudioImages-biblioteket med sidecar-metadata (prompt + modelnavn + tag "Lumi"); scratch-flowet er uændret, og knappen deaktiveres efter gem (ingen dubletter). Retter M3.
- **Værksted:** `AgentImageWorkbench.createImage` skriver nu sidecar-metadata (prompt, negativ prompt, seed kun på telefon, model kun på telefon) og har fået et **negativ-prompt-felt**, som reelt sendes med på telefon-renderen; på PC vises ærlig tekst om, at PC-kaldet ingen parameter har. Retter M4 (værksted-delen) og F2 (værksted-delen).

## Rettelse fra selvkritikken
**Commit [`c335f95`](https://github.com/IamFaded90/sweatcaster-ios/commit/c335f959998d8c456067c0d320c3eecbf6e91fa2)** — forsidens flise "Forbedr kvalitet" omdøbt til "Forstør til 4K" (samme ærlighedsrettelse som B's galleritekst). Se 12, fund S1.

## Opfølgning efter brugerønske — små arbejdsindikatorer

Brugeren bad om små funktionelle feedback-animationer, hvor en handling starter arbejde: et synligt tegn (fx et drejende hjul), mens appen arbejder — og ro på skærme uden arbejde. Alle rundens flader er gennemgået mod det ønske. **Intet er kompileret eller enhedstestet** (se 07).

**Tilføjet (det eneste reelle hul):**
- **Referencehentning på forsiden** (`App/OfflineStudioImages.swift` + én `@State` i `App/OfflineStudio.swift`): Forsidens "Brug referencebillede" (Fotos) og "Importér reference fra Filer" hentede via `loadHomeReference`/`loadReferenceFile`, som først gav besked, *når* billedet var hentet — under selve hentningen (kan tage sekunder fra iCloud eller store filer) stod skærmen stille. Ny `loadingHomeReference`-tilstand viser nu et lille `ProgressView` på referenceflisen og i Filer-knappen ("Indlæser referencebillede…"), med identitets-guarded nulstilling spejlet fra komponistens `loadBasePhoto`. Samme mønster som komponistens `loadingBaseImage`-hjul i `StudioImageControls.swift` — intet nyt animationssystem.

**Efterprøvet — havde allerede synlig feedback, derfor urørt:**
- Generering (også variationer ×4): forsidens statuskort + `imagePhaseHeading` med `ProgressView`, køtekst og Stop-knap.
- Fjern baggrund (studie + galleri) og Forstør til 4K: kører via `run(…)`, som sætter `task` — `studioOperationStatus` viser `ChatWorkStatus` (hjul + tid + Stop) øverst på siden; 4K har desuden sin egen procentbar (`upscaleProgress`).
- Model-download/installation: `StudioImageDownloadProgress` med procent, pause og annullér; modelindlæsning i hukommelsen viser lineært hjul i `studioOperationStatus`.
- Komponistens referencevælgere: `ProgressView` ved `loadingBaseImage`/`loadingSecondBase` og `ChatPhotoPicker`s egne loading-tilstande.
- Lumi: `busy` driver `fadedWorkingBeam` og tænke-trinnet; referencevælgerne har egne hjul.
- Værkstedet: `ProgressView(progress)` + fremdriftstekst ("Laver billede i af n…") + Stop.

**Bevidst uden animation:**
- "Gem i galleri" (Lumi): synkron lokal filskrivning, der fuldføres med det samme og bekræftes af en notice-tekst — et hjul ville aldrig nå at blive vist, og en asynkron omskrivning alene for syns skyld er fravalgt.
- Fremviserens Del/Favorit/Info og galleriets miniaturer: øjeblikkelige handlinger og pladsholder-ikoner — ingen ventetid at vise.
- Modelregistrets PC-statustjek: automatisk baggrundstjek med statusteksten "Tjekker status på PC'en…" — ikke en brugerstartet venten.
- Rolige skærme uden arbejde har intet fået tilføjet: ingen dekorative eller vedvarende bevægelser (hensyn til brugerens hovedpine; de eksisterende mønstre respekterer allerede `calmMotion`/`reduceMotion`, hvor de bruges).
