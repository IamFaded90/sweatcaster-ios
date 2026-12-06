# Download, create and delete

User requirement: anything downloaded, imported or created in FadedAI must be deletable again. Apply this to new features on both iPhone and Windows. Deletion must remove app-owned files, update the item list and allow a fresh download/import afterwards. Keep originals outside the app and dependencies still used by another model.

## iPhone changes, 4 December 2026

- PhoneVideoPanel: delete selected Wan/FastWan next to download/model selection; shows recoverable size, preserves generated videos and shared components. Confirm the named model. FastWan pending downloads, resume files and prepared receipt are included.
- Reference-video probe: delete VACE and unused shared files; retain encoder/VAE while FastWan assets remain. Delete the generated probe independently.
- All video studios and probe setup hold a shared activity claim until completion/cancellation. Model deletion also checks LocalCompute and image downloads. Readiness is refreshed across visible public/private studios.
- Gemte videoer includes older files from Documents/GeneratedVideos as well as downloaded PC videos. Each uses its actual approved storage root for deletion.
- Arcade: visible trash button per game, confirmation names game and saved progress, removes only its UUID directory and updates library.json. Other games, original import files and gaming highlights remain.
- Gaming clips: each library card has a labelled **Slet klip** button on its own action row. The confirmation identifies the clip and covers its copy in FadedAI and its saved edit history. Imported originals in Photos/Files and separate montages remain.
- Music workbench: delete the current rendered mix; clear all imported/downloaded work audio, cached stems and old renders. The model directory, unrelated files and copies saved in Music remain.
- Mixtape: delete the saved mix draft and cancel any pending generation so a late reply cannot restore it. Playlists, downloads and the playback queue remain independently managed.

## Existing deletion paths checked in source

| Content | Management path / source |
| --- | --- |
| Chat models and GGUF imports | PhoneModelsView, GGUFModelsView |
| Image models and LoRA files | StudioImageDownloadsView / PhoneModelsView storage |
| Images and private gallery | OfflineStudioGallery, StudioImageControls, AgentImageWorkbench |
| Songs, playlists and downloaded music | SongStudioView, PhoneSongStudio, MusicView |
| ACE-Step and audio-reference model parts | SongStudioView / PhoneSongStudio |
| Voice models and created voices | AgentPhoneChatVoice, ClonedVoiceView, SettingsDownloadedVoices |
| Recorded audio and transcript | AudioJournalView |
| Scanned documents | DocumentScanView |
| Agent workspace files, jobs, shortcuts and memory | AgentWorkspaceView, AgentMemoryView |
| Bots, skills, projects and saved rooms | BotProfileView, AgentSkillsView, ProjectsView, ScannedOfficeRoomsView |
| Creative project pictures, narration and PDFs | CreativeProjectView |
| Case records and photos | AgentCaseDetails |
| Village mystery save and custom ambience | VillageMysteryView, VillageAmbienceView |
| PC video jobs and downloaded previews | VideoJobViews, VideoReviewViews |

This is a source review of the listed paths, not a claim that every screen has been exercised on an iPhone. External copies exported to Photos/Files remain owned by those apps.

## Verification

Phone agent: `PhoneAgentTasksView` adds deletion of GRDB tasks/events/linked memories and notifications; individual result deletion removes only the owned workspace document, JS result, memory, or exact marked calendar/reminder entry. Active work must be stopped first. Deleting a task deliberately preserves independent artifacts, as stated in the confirmation. `Glem dette` removes the reusable memory item, not the historical task transcript. See `docs/PHONE-AGENT.md` for scope and device verification still required.

- `tools/check_phone_video.sh`: 27 Foundation/video/deletion tests. Tests shared dependencies, partial FastWan downloads, busy claims, preservation of videos/models/originals, links outside the store, and restoration when an index write fails.
- `tools/check_arcade_storage.sh` passed 97 checks with synthetic games, covering console filters, ROM and ZIP import, persistence, deletion and recovery after a failed index write.
- Swift parser check of changed app views and project registration via `verify_project.py`.
- Still requires the next IPA for real SwiftUI confirmation dialogs, switching between models, actual free-space measurements, and recreation after deletion. No IPA build or push was started for these changes.


Agentfoto i A/B/C-pakken: den app-ejede kildekopi er knyttet til task UUID under PhoneAgent/Inputs. Slet opgave forklarer, at kildekopien fjernes, mens originalen i Fotos/Filer bevares. Sletning stages, database/log/hukommelse fjernes, og kopien fjernes derefter; fejl forsøger at gendanne task/kilde. En afbrudt sletning rekoncilieres ved næste start. Dette native forløb afventer fysisk iPhone-test.
