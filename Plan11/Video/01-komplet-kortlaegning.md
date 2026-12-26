# 01 — Komplet kortlægning: Videostudiet

Grundlag: koordinatorens fire kortlægningshold, efterprøvet med stikprøver i træet
(`App/PCVideoGenerationView.swift`, `App/VideoStudioView.swift`, `docs/iphone-video-runtime.md`,
`backend/sweatcaster/lumi_continuation.py`).

## 1. Fem adskilte genereringssystemer — ingen fælles kø/jobmodel

| # | System | Hvor | Motorer/modeller | Bemærkning |
|---|---|---|---|---|
| 1 | iPhone-lokal | iPhone | Wan 2.1 (512×320, klip på 2–3 sek.), FastWan (848×480, eksperimentel rute, jf. `docs/iphone-video-runtime.md`), VACE-prøve (128×128) | Kører på enheden; ægte trin-% |
| 2 | PC studio-video | PC via ComfyUI | LTX, Wan 2.2, Wan 2.1, AnimateDiff-modes | `PCVideoGenerationView`; kun trin-% er ægte fremdrift |
| 3 | PC-Lumi | PC | Lumi (`LumiStudio`, `LumiScenes`, backend `lumi_companion.py`/`lumi_continuation.py`) | Forlængelse (`continue_clip`) findes i backend, men har **ingen Swift-kalder** — død fra appen |
| 4 | PC-profiler | PC via WanGP | WanGP-profiler | Profilbaseret generering på PC |
| 5 | Veo-cloud | Cloud | Veo | `VeoCloudVideo.swift`; var før denne runde ikke med i "Gemte videoer" |

Hvert system har sin egen start-, status- og resultatvej. Der findes ingen fælles
jobkø, ingen fælles historik og ingen fælles indstillingsmodel.

## 2. Klipkompilering — ikke AI-generering

Fanen **"Video Studio"** er spilklip → montage på PC. Det er kompilering af
eksisterende klip, ikke generering. Navngivningen blander de to begreber sammen
for brugeren (se 03).

## 3. Indstillinger: brugeren kan næsten intet vælge

- Ingen steder kan brugeren vælge **seed, steps, CFG, opløsning eller kamera**.
  Alt er hårdkodet eller tilfældigt.
- PC studio-video: **ingen annullering** — der findes intet cancel-endpoint.
  Kun trin-% vises som fremdrift.
- iPhone: ægte trin-%, men **ingen genoptagelse** af en afbrudt generering og
  **ingen færdig-notifikation** (kun klipsporet har `JobNotifications`).

## 4. Scener og storyboard

- **Storyboard findes ikke** — hverken som begreb eller UI.
- "Næste scene" er manuel frame-kædning: `PCVideoGenerationView: prepareContinuation`
  (sidste frame bruges som udgangspunkt for næste generering, manuelt af brugeren).
- Lumi-forlængelse (`continue_clip` i backend) er implementeret på PC-siden,
  men kaldes aldrig fra Swift — død kode set fra appen.

## 5. Editor

- **VideoEditorKit** (vendored, MIT-licens) bruges via `GamingClipEditor` i fanen
  Klip samt `GamingClipChat` ("Ret i chat": dansk tekst → `GamingEditPlan` med
  trim/slowmotion/lyd/musik).
- Tidslinje med miniaturer findes begge steder.
- **Montage:** `GamingMontage` — 2–12 klip, ét video- og ét lydspor, **ingen overgange**.
- **Split ved playhead findes ikke.**
- **Undertekster:** VideoEditorKits transskription er bevidst deaktiveret i hosten
  (ingen provider valgt). Et separat lokalt Whisper-flow laver SRT til gaming-klip
  (`GamingAssistantClip`), men SRT kan kun deles — ingen overlay-visning eller
  redigering i appen. V0-"Undertekster"-toggle er kun prompttekst, ikke en funktion.

## 6. Lagring og sikkerhed for originaler

- Originaler overskrives aldrig: `GamingClipStorage.save` skriver `edit-<uuid>.mp4`,
  op til 3 revisioner, fortryd via `restorePrevious`.
- **Ingen autosave** i editoren — lukkes den, er u-gemte valg væk.

## 7. Projekter og slutsteder

- **Intet videoprojekt-bibliotek findes.** Der er seks slutsteder for videoer;
  "Gemte videoer" dækker kun 2 af dem (`SavedVideos` + `GeneratedVideos`).
- Ingen favoritter, ingen duplikering, ingen "Gem i Fotos" for video (før denne runde),
  kun MP4-eksport, ingen format-/opløsningsvælger — undtagen PC-klips 9:16-framing
  og editorens crop-presets.

## 8. Designstatus (detaljer i 02)

Videovisninger bruger mest Faded-designsystemet. Afvigelser:
`PCVideoGenerationView` bruger `MuseStudioBackground`/`MuseStudioButtonStyle`;
widget/Live Activity bruger en hårdkodet gradient.
