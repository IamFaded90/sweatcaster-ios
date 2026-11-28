# Arkade and gaming clips

Both destinations are wired into Home and the circular bottom navigation.
On 28 November the user approved all four finishing additions below, followed
by a single combined push/build. Native verification is performed by that CI;
device-specific behavior still needs the iPhone checks listed below.

## Arkade

- Native Delta `GameViewController` with GB/GBC, GBA, NES, SNES, N64 and DS cores.
- Local file import and bounded ZIP extraction, checksum validation, atomic index
  writes and a distinct directory for each game's ROM, battery save and states.
- Continue/autosave on closing/backgrounding, one explicit checkpoint, touch
  player 1 and Delta's external-controller mappings. Failed explicit saves stay
  visible and do not quietly close the player.
- ROMsGames opens in WKWebView at the exact user-selected domain. WKDownload
  preserves the browser request/cookies, shows progress, allows cancellation and
  imports supported ROM/ZIP responses. No alternate lookalike domain is used.
- ZIPs containing multiple ROMs ask the user to extract/select one. 7z/RAR and
  other console formats are not supported by this importer.
- No games, BIOS files or third-party catalog artwork are bundled.

Delta and its submodules are fetched at an immutable upstream revision by
`python tools/prepare_arcade.py`; this fetch does not build anything. The 10
native framework products, target dependencies and Embed Frameworks entries are
explicit in the Xcode project. `tools/verify_arcade.py` validates external IDs
against actual pinned projects, not a blanket exception to project checks.
The dependency directory is ignored to avoid vendoring hundreds of MB of sources.
Keep the fetch step before project validation on a fresh clone. Source checkout
and license texts remain available alongside the dependency.

Build 104 compatibility fixes: preparation explicitly selects ZIPFoundation's
throwing `Archive(..., pathEncoding: nil)` initializer in ControllerSkin. On
x86_64 iOS simulators only, libMelonDS excludes its unused ARM64 JIT sources and
JIT instruction analyser, following upstream's interpreter-only source split.
The interpreter and all emulator frameworks remain part of simulator tests;
ARM64 iPhone builds retain their original sources. The patches are idempotent,
fail on unexpected upstream edits, and are required by project verification.

The storage overview is under Settings → Lagerplads og agenthukommelse. It measures
Application Support/Documents metadata off the UI thread, skips symlinks, and
reports partial results instead of presenting unreadable files as a complete
measurement. Existing per-agent memory/preferences remain on device; this is
retrieval from saved sources, not model-weight training. Each ordinary agent's
memory can be opened from the overview. Private chat is not added to that list.
Local checks: 24 storage checks, 3 existing memory persistence/retrieval XCTest
cases in an isolated Swift package, 3 dependency patch tests, and 37 ZIP/import
checks pass. Core DS interpreter objects also compile for Intel without unresolved
JIT references. Full Apple SDK compilation and iPhone UI validation still run
through CI/device testing.

Build 105 follow-up: the device log showed two different ZIPFoundation modules:
Delta's current API and DrawThings' vendored older API. Delta's module and dynamic
framework are now named `ArcadeZIPFoundation`, including its import, product,
linked references and embedded framework. Source fetching applies this patch
again on clean CI checkouts. The 37 portable ZIP checks now compile with a
conflicting legacy ZIPFoundation module present to reproduce the import risk.
The storage regression checks compare file counts and logical lengths, not APFS
allocated metadata sizes between scans. Scanning inspects file/link attributes
before resource metadata and deduplicates by device/inode. Coverage includes
link roots, link loops, hard links, duplicate roots and partial scans (27 checks).
Links are skipped without calling `skipDescendants`, which is only appropriate
for an actual directory. Apple's directory enumerator does not traverse links.

## Gaming clips

- VideoEditorKit is vendored at the revision in its FADEDAI-INTEGRATION.md, with
  Danish UI text and a blue accent. Import from Photos/Files; Photos stored only
  in iCloud need internet for the initial download.
- Trim, speed, crop/rotate/mirror, color adjustments, frame and recorded speak.
  Original, rendered edit and share export stay separate. Voice recordings are
  copied to the project and their URL is rebased when reopened after installation.
- Montage selects 2–12 saved clips in tap order, takes their latest edits and
  audio, fits mixed orientations into 16:9, 9:16 or 1:1, and exports locally at
  1080p/30fps. No crossfade, AI highlight detection or beat matching is claimed.
- A montage is persisted as a new editable project before success is displayed.
  Progress/cancel are visible; backgrounding cancels unfinished composition.
- Automatic transcription is not advertised: no cloud provider is configured.
  Audio recording uses the existing microphone permission.

## Verification and remaining device checks

- 37 executable Swift checks passed for ROM types, archive paths, direct/ZIP
  import, checksum failure, failed-import rollback, favorites/last-played updates,
  durable files, staging cleanup and preservation of originals. Fixtures are
  synthetic data, not downloaded games. See tools/check_arcade_storage.sh.
- Xcode project wiring and Swift syntax were checked locally.
- Ten existing dynamic-package/IPA validation tests passed. The new native
  GamingClipStorageTests cover import, separate edited files, durable recorded
  audio, reopening and failed-save rollback; they are wired into XCTest but have
  not been executed without the Apple SDK.
- Requires Apple SDK CI and iPhone testing:
  real ROM compatibility, touch/controller response, pause/audio handoff, save
  restoration for all six systems, ROMsGames' current redirects/download pages,
  Photos import, video rendering/voice persistence and montage export/cancel.
- The web reader could not open ROMsGames during research. The native browser
  implementation is present; successful end-to-end downloading is not claimed.

Delta's app source uses AGPLv3; emulator components retain their respective
licenses (including Snes9x's personal/non-commercial terms). VideoEditorKit and
ZIPFoundation are MIT. Preserve the bundled notices and the pinned source/fetch
instructions when distributing a build. This integration is for the user's
personal FadedAI app; it does not relicense upstream components.

## Four finishing additions (28 November)

1. **Highlights:** opt-in ReplayKit clip buffering in Arkade. The button exports
   up to the preceding 15 seconds with app audio, without microphone audio.
   Export is copied into the durable clip library before success is shown. The
   user can continue playing or open the native editor while the game stays
   paused. Leaving/backgrounding stops buffering, including a late permission
   response. An interrupted capture reports the failure and resets recording.
2. **Soundtrack:** montages accept locally available songs from Music/Song Studio
   or Files, a selected start/length, independent clip/music/new-speak gain and
   music fades. Speak can be recorded or imported. A short music excerpt ends;
   it is not looped. Voice already baked into an input clip follows clip gain.
3. **Edit in chat:** a local text model translates a message into a constrained
   plan: start/end trim, slowed tail, volume and selected/newest local song.
   The plan is range-checked; unknown operations or ambiguous requests ask for
   clarification. No visual event recognition or arbitrary code execution.
   Local dictation reuses the existing on-device speech route. A real rendered
   preview is required before saving a new separate project. Audio changes
   invalidate the preview. Cancel/error preserves the input and previous versions.
4. **Continue:** recent games and clip projects appear on the shared Fortsæt
   screen. Game saves and existing editor configurations reopen from their
   original storage; missing source files show a recovery message.

Verification: 30 portable edit-plan checks and 37 actual Arcade storage checks
pass. The full App/Tests Swift syntax pass and 38 packaging/memory/backend tests
pass. The Ink and three film DOM test suites pass. Native XCTest now also covers
trim/slow-tail composition with two independent audio tracks and MP4 export;
these Apple SDK tests are queued with the approved build, not counted as locally
passed. Project wiring verifies 1124 objects.

On iPhone: enable highlights, save once, edit, return to game, background during
recording and try a declined recording permission. Create a montage with song,
excerpt and voice; audition levels/fades. Try “fjern de første 5 sekunder og gør
de sidste 3 langsomme” on a >10-second clip, then request music, preview/save,
change audio after preview and verify re-render is required. Ask an ambiguous
visual question and confirm clarification instead of a fabricated edit. Finally
reopen both a game and an edited clip through Fortsæt.
