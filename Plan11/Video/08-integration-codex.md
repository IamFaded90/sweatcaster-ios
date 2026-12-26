# 08 — Integrationsopgaver til Codex

Præcise opgaver med fil/symbol. Rækkefølge = foreslået prioritet.

## 1. PC cancel-endpoint
- **Backend:** tilføj et cancel-endpoint til studio-video-tjenesten (ComfyUI-afbrydelse af kørende job).
- **App:** `App/PCVideoGenerationView.swift` — tilføj "Annuller"-knap, der kalder endpointet, og en "annulleret"-tilstand i statusvisningen.
- **Accept:** en kørende LTX/Wan-generering kan stoppes fra appen, og PC'en frigiver jobbet (verificeres i ComfyUI-køen).

## 2. Storyboard
- **Nyt:** storyboard-model + visning over flere scener (prompt, startbillede, varighed pr. scene), der genbruger `prepareContinuation`-kædningen i `PCVideoGenerationView` i stedet for manuel kædning.
- **Accept:** brugeren kan oprette 3 scener, generere dem i rækkefølge og eksportere som én montage.

## 3. Lumi-continue-kalder
- **Backend findes:** `backend/sweatcaster/lumi_continuation.py` (`continue_clip`).
- **App:** tilføj Swift-kalder fra `App/LumiStudio.swift`/`LumiStudioActions.swift` og en "Forlæng klip"-knap på Lumi-resultater.
- **Accept:** et Lumi-klip kan forlænges fra appen uden PC-webflade.

## 4. Editor-transskription via lokal Whisper
- **Host:** VideoEditorKit via `GamingClipEditor` — aktivér transskription med den lokale whisper.cpp (allerede i træet) som provider i stedet for ingen provider.
- **Accept:** undertekster kan genereres, **vises som overlay** og redigeres i editoren (i dag kan Whisper-SRT fra `GamingAssistantClip`-flowet kun deles).

## 5. Montage-overgange + split ved playhead
- `App/GamingMontage.swift`: tilføj overgange (mindst crossfade) mellem klip.
- `GamingClipEditor` (VideoEditorKit-host): tilføj split ved playhead på tidslinjen.
- **Accept:** montage med valgt overgang eksporteres korrekt; et klip kan deles i to ved playhead og redigeres hver for sig.

## 6. Autosave i editoren
- `GamingClipEditor`: gem redigeringstilstand løbende (samme revisionsmodel som `GamingClipStorage.save` / `restorePrevious`).
- **Accept:** luk og genåbn editoren på samme klip — u-gemte valg er bevaret.

## 7. Ægte projektbibliotek
- Saml de seks slutsteder i ét bibliotek; "Gemte videoer" (`SavedVideos` + `GeneratedVideos`) udvides til alle kilder inkl. Veo, PC og montage.
- Omdøb eller erstat den nuværende "Projekter"-fane i `App/VideoStudioView.swift` (viser i dag kun PC-mapper med "fortnite"/"finals" i navnet).
- Tilføj duplikering (favoritter kom i Runde 05).
- **Accept:** alle færdige videoer findes ét sted, uanset hvilket system der lavede dem.

## 8. Format-/opløsningsvælger
- Eksport: format (MP4 + evt. MOV) og opløsning som valg ved eksport, i stedet for fast MP4 (PC-klips 9:16-framing og editor-crop-presets bevares).
- Generering: eksponér seed/steps/CFG/opløsning som "Avanceret"-felter på PC studio-video og iPhone, hvor motoren understøtter dem (seed vises allerede på iPhone-resultat efter Runde 05).

## 9. Dansk → engelsk prompt
- Videomotorerne er trænet på engelske prompts; tilføj valgfri automatisk oversættelse af danske prompts før afsendelse (vis altid den engelske tekst, der faktisk sendes).
- **Accept:** dansk prompt → engelsk prompt vises før generering og kan redigeres.

## 10. Designoprensning
- `PCVideoGenerationView`: erstat `MuseStudioBackground`/`MuseStudioButtonStyle` med Faded-systemet.
- Widget/Live Activity: erstat hårdkodet gradient med Faded-systemets farver.
- Maskot-regel (se 02): ingen maskot/badge på sider — maskotten bor kun i Dynamic Island.
