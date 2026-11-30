# Six further agent tools

Approved together, implemented and checked sequentially. No push, IPA build or running-service deployment.

1. Capability inspection: implemented; 55 portable tests pass. Reads live PC health/models/services, installed phone models, measured RAM/disk and existing host actions. Unknown service credentials do not imply a connected account. No model or location is changed automatically.
2. Chat jobs: implemented; 58 portable tests passed at this step. Persistent song job IDs, selected/explicit phone or PC location, status/results in both ordinary chat and agent chat. Remix requires actual selected audio; original lyrics are retained or explicitly requested. PC submission is never blindly retried. Completed output is checked, saved and optionally played only when requested. Native end-to-end execution remains a device check.
3. Direct sandboxed JavaScript: implemented; 60 portable tests pass. Actual headless Edge fixture passed calculation, CSP network block, isolated globals, 3-second timeout, output limit, recovery and cancellation. WebKit/iPhone execution remains a native check.
4. Measured music analysis: implemented; 62 portable tests and 38 Python music/studio tests passed. Phone uses bounded streamed RMS/pulse measurement; optional PC route uses librosa 0.11.0 (compatible with Python 3.11). Reference-style and original/remix comparison use measured audio. Tempo is an estimate, not a genre guess or proof of melodic similarity. New PC dependency is installed only in the test environment.
5. Perceptual output review: implemented; 64 portable tests passed at this step. Ordinary image results use before/after panels; clip previews use three timestamped frames. Strict findings preserve missed/uncertain outcomes, actual model attribution and limitations. OCR-only fallback does not count as a vision review. Results are never automatically destroyed or regenerated. Native model execution remains a device check.
6. General event/watch workflows: implemented; 67 portable tests and 5 dedicated PC watch tests pass. “Hold øje” is available from both ordinary chat composers, with website and song-job watches, pause/resume/removal, event history and optional local notifications. Tool discovery supports explicit “Hold øje med https://…” and “Sig til når sangen er færdig”. The first page fetch establishes a baseline; errors cannot replace it. PC uses the existing bounded public-page reader and a durable SQLite worker. Retries preserve identity, paused/removed watches discard late observations, completed song watches cannot restart during stale sync, and removed ids cannot be resurrected. Phone uses the existing Composio web connection and its existing usage consent; it does not claim continuous background execution.

Apple SDK execution is unavailable on this Windows workstation. Portable model tests, parser checks and project wiring are separate from iPhone/native runtime validation.

## Final local verification

- 67 portable Swift tests; parser check across App and Tests.
- 45 Python tests across music analysis (2), song service (36), paired song routes (2), and watches (5). The last route test reads a real temporary WAV and verifies the returned measurement schema.
- Actual isolated headless Edge worker checks: arithmetic, restricted globals, blocked network, timeout, output limit, recovery, cancellation.
- Xcode project wiring: 1,242 objects checked. Installer source collection: 105 Python modules compiled without deploying them.
- Targeted diff whitespace check passed using the repository's Windows line-ending convention.
- A Starlette TestClient dependency deprecation warning remains in the test environment; tests pass.

## Required native verification at the next authorized update

1. Inspect capabilities with PC connected/disconnected and while another local model is busy.
2. Request an instrumental song in regular chat on each location; navigate away and back, verify one job id, saved playable result and optional playback. Interrupt a PC connection and resume status without another submission.
3. Run a calculation over an agent workspace file in WebKit; verify the new output file and preservation of the input. Cancel a long script.
4. Analyze an actual local track and compare original/remix; verify responsive UI and useful tempo/level feedback.
5. Review an image edit and a clip using installed vision; verify before/after panels, sampled timestamps, model attribution and honest unavailable-model feedback.
6. Create/pause/remove a public-page watch, establish its baseline, observe a controlled content change and inspect one event. Allow local notifications and verify a song completion event. Test app restart, PC restart and iOS background expiration.

PC route/worker activation requires deployment of the prepared sources. Optional PC audio analysis requires backend/requirements-music-analysis.txt in the backend Python environment; only the isolated test environment has received that dependency. iPhone measurements do not require librosa. No GitHub push, IPA build, live-service deployment or restart was performed.
