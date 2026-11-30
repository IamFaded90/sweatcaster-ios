# Lumi private studio

## Conversation UI and privacy review, 29 November 2026

Private chat now uses blue glass message/composer surfaces and a separate
Settings destination. Gallery no longer mixes images and configuration. Settings
stay accessible from the chat menu and other studio pages, and their contents
are hidden when the app is inactive or the session has expired. Opening Settings
does not itself clear the private session.

Local private chat and Lumi's PC conversation share a tested reading-intent model:
streaming content does not pull the user away from earlier messages. A Latest/New
reply button resumes following. Private search results link back to the matching
message, and the visible search button removes the extra menu step. Copy, draft
and delete actions are grouped under each message's menu. Attached photo bytes
are released when their conversation turn is removed.

New conversation asks before clearing an existing conversation, draft, notes or
temporary private images. Regular studio conversation export is scoped to the
selected bot; it previously included turns from other bots. An explicit copy to
the clipboard or export remains outside session cleanup.

Lumi's PC screen now groups its figure, voice and conversation controls in a
collapsible panel, with clearer PC/iPhone routing and a quieter empty state.
This is a UI/readability/privacy change; model instructions and media generation
routes were not changed in this review.

Validation: five portable XCTest checks for reading intent, Swift syntax and
Xcode project wiring. Physical iPhone checks are still required for scrolling,
search-result jumps, keyboard layout, Settings/back navigation, inactive-screen
privacy and clearing/reopening a session. No push, IPA build or PC deployment.

## Voice settings cleanup, 29 November 2026

Removed the separate Christel/Azure setup screen, its entry point and the
extra online-Christel playback action from Lumi. Lumi no longer checks that
service when opened. “Vælg og hør Lumis stemme” remains the single voice
selection entry point, and read-aloud uses the selected downloaded, iPhone
or paired-PC voice. The shared playback implementation used by downloaded
voices remains in place. No installed voices or stored credentials are deleted.

## Local chat entry, 29 November 2026

The existing Private chat screen uses the downloaded Dolphin model directly
on iPhone. Opening Chat from Lumi's profile instead opened LumiStudio, whose
composer requires the PC API. This distinction explains why downloading Dolphin
did not enable that composer.

LumiStudio now offers “Åbn lokal chat på iPhone” above its conversation controls,
including a ready/download explanation. It opens the existing OfflineStudio
private chat with no PC API. This starts a separate local conversation; it does
not silently transfer the PC transcript or change image/video routing. The
existing Face ID/session lifecycle and downloaded model are reused. Speech and
pending portrait initiative are stopped before presenting the local chat.

Swift syntax and project wiring checks passed locally. The new shortcut still
needs a device check in the next authorized IPA; no push or build was started.

## Video repair, 20 November 2026

The uploaded failing `Lumi.mp4` contained 17 frames at 12 fps (1.42 seconds).
Its first frame resembled the reference, then the result collapsed into coloured
noise. The revised pipeline emits 129 generated frames at 16 fps (8.06 seconds),
keeps the reference aspect ratio at a maximum 512-pixel side, and uses the
reference throughout Wan VACE conditioning. Unknown control frames are neutral
grey, generation masks are separate, and the VACE reference prefix is removed
before decoding. This follows the reference/trim connections in the
[official ComfyUI VACE workflow](https://github.com/Comfy-Org/workflow_templates/blob/main/templates/video_wan_vace_14B_ref2v.json).

A real, neutral workshop reference completed through `lumi_companion.video`,
including MP4 conversion, in 522.8 seconds on the RTX 3070. The exported clip is
512x384, 129 frames, 16 fps. Full FFmpeg decoding and start/middle/end playback
checks passed, and sampled images preserved the workshop. This does not prove
photorealistic human likeness or complex actions. No higher-capacity model was
installed. The active PC server has the revised pipeline and frame-rate-aware
export check. The focused backend suite passed 35 tests.

A second, 33-frame neutral motion test used the clothed first frame of the
uploaded video. It completed in 72.3 seconds, passed playback checks, and kept
the original subject and clothes visible in the start/middle/end samples.
Eight-second human motion and physical iPhone playback remain user checks.

The companion iOS change keeps the private foreground session active while its
video is rendering and explains the eight-second duration. That code requires
an updated IPA. The existing background expiry remains unchanged.

Lumi is an optional 18+ village bot with stable ID `ecba4ff7-69b2-5a9c-a028-d93ef6ec7983`.
Her own iPhone screen has chat, image, and video tabs. No general model picker entry points
at her text, image, or video model. All three PC routes require the existing pairing token
and reject every other bot ID. The PC owner can still reach local Ollama and ComfyUI
directly; this boundary is within FadedAI, not an operating-system access control.

PC models:

* Chat: `hf.co/bartowski/Lumimaid-v0.2-12B-GGUF:Q4_K_M` in Ollama.
* Image: `RealVisXL_V5.0_fp16.safetensors` in ComfyUI checkpoints. Big Love's
  publisher download required login during setup, so this free SDXL checkpoint is
  the tested default. The installer verifies the publisher SHA-256.
* Video: Comfy-Org Wan 2.1 T2V 1.3B with its UMT5 encoder and Wan VAE. The
  proposed Wan 2.2 1.3B name is not an available model; Wan 2.1 1.3B is a
  smaller, working fit for the RTX 3070. The installer verifies all three hashes.

All routes proxy through the paired FadedAI PC server. Ollama and ComfyUI stay on
localhost. Images are returned as PNG; short WebM renders are converted to MP4
with the locally installed FFmpeg before the phone fetches them. Video jobs run
on the PC after the phone starts them, so rendering does not depend on a long
open phone request. The phone remembers an unfinished video job across app restarts
and offers a share sheet to save an image or video to Photos or Files. Render
results remain in PC memory until the next video job or PC restart; a PC restart
while a video is rendering means the job must be started again.

Installation and verification:

1. Install the three models with `ollama pull` and the two `backend/install_lumi_*.py`
   downloaders, pointed at the existing ComfyUI models folders.
2. Run `python backend/install_lumi_pc.py <PC checkpoint> --apply`, then restart
   the FadedAI PC server so it imports the new route.
3. Run `backend/test_lumi_companion.py` with the PC checkpoint and its virtual
   environment on `PYTHONPATH`.
4. Build the iOS branch on a Mac and test all three tabs on the paired iPhone.

Local PC smoke tests on 15 November 2026: malformed English chat answered in
English; RealVisXL returned a valid 993,144-byte PNG; Wan returned a valid MP4
after a short 512×288 render. These do not replace the iPhone build and UI test.
