# FadedAI: PC-independent personal iPhone assistant

The iPhone must work when the paired PC is off or disconnected. Internet on the iPhone is allowed; airplane mode is an optional additional check of local features. Local files stay on-device for these workflows. Hermes is deferred until the phone milestone is verified.

## Build approval gate: one combined phone test

Keep all work on the code-only branch. Do not push to a CI-triggering branch, dispatch, retry, or start an IPA build merely because one feature has changed. First finish and review the agreed test batch; send the user a short list of what they can test, what remains out of scope, and any prerequisites. Ask explicitly whether to start one build. Wait for a new affirmative reply before starting. Do not treat earlier “try a build” messages as continuing approval. Never lower test coverage to speed up an IPA.

The combined test must exercise several real jobs, not an isolated feature: connected multi-step work without a PC or a tool menu; durable task progress and safe resume; one meaningful parcel pickup alert; a verified recommendation with source links; and a playable delivered video with separate timed captions. Use the existing connected providers and keep Lumi/voice and any unapproved external cloud deployment out of this round. List specific checks and distinguish static review, simulator results, and physical-device observations.

## What must feel competitive on iPhone

Use Grok Bot, dot, Muse and other leading personal agents as comparison points, not feature lists to copy. Reuse open-source components where they close a measured gap. The product is not done when it can write a note or when a library is connected. It is done for a workflow when a person can ask once, get a reliable outcome, and steer the agent without babysitting it.

1. **Finish a real assignment from one request.** For example: “Find a real European sold price for this exact card and tell me what I should bid in DKK.” Accept a card photo or identifier, do the public lookup, distinguish sold data from asking prices, and provide checkable comparable links and a concrete recommendation. Ask only if variant or input cannot be resolved. If sold data is unavailable, state that rather than guessing. A second assignment should combine approved personal inputs and public data, so a search-only chatbot cannot pass.
2. **Remember the task and follow through.** The agent retains relevant decisions that the user allows it to remember. Interrupt one multi-step task and return later. It must resume from the last verified step without repeating a write or external action. Show useful progress and a clear blocker. For example, identify a specified parcel from an approved source, report its real status, and follow up only on meaningful changes. For a requested future check, report actual changes only; do not claim reliable always-on work from iOS alone.
3. **Create and verify something usable.** From a normal request and selected media, return a playable copy and captions, or another artifact the user asked for. Keep originals unchanged, make the artifact easy to open, and separate draft from anything sent or published. External sends, purchases and publishing stay gated.
4. **Last: natural conversation with Lumi.** Keep the selected voice. Hold a ten-turn Danish conversation including mid-sentence pauses, a correction and an interruption. Check cold and warm time to actual first audible speech, whether words get clipped, and whether the microphone stops on command/exit. Compare the same spoken prompts and conditions.

Compare completion without extra user intervention, factual correctness, verified artifacts, voice latency, recovery after interruption and privacy. No parity or “better” claim until the same tasks have been run head to head on the phone with the PC off. Wi-Fi/mobile data are permitted. Current results are unmeasured.

### Internal regression fixtures, not product milestones

Local note/readback fixtures still test that tool selection works from ordinary language, wording like “gem ikke” cannot authorize a write, agent workspaces stay isolated, and a resumed task cannot save twice. These are engineering checks only. Do not prioritize new note features or use a saved note as the end-user demo.

## First concrete deliverable: highlight and subtitle files

For one clip, tap **Giv til agent** on its card. With two or more clips in the library, **Lav montage** lets you select up to three; use **Giv agenten de valgte klip** without creating a montage. Neither button starts generation. Within 15 minutes, switch to ordinary saved agent chat. A direct chat request such as "Lav et kort klip med danske undertekster fra mine valgte klip" runs a local vision pass, chooses a sampled moment, transcribes its speech with timestamped Whisper, exports a short new MP4 and saves a separate timed SRT. The chat offers both files. This is a separate subtitle file, not burned-in captions or translation. It requires a prepared local vision model and the base or small multilingual Whisper pack. No file is reported saved if speech or the result cannot be verified. On a real iPhone with the PC off, start with only one saved clip containing clear Danish speech near a visible highlight. In chat, **Stemme → Hent lille offline-model · 60 MB** installs the compatible base pack. The Danish-only pack does not meet the timestamp requirement. Confirm the new MP4 opens, the separate SRT matches the speech, and the original clip is still available. Repeat with several clips to check the bounded selection.

## Next stage: measure full jobs, not number of features

- **Swift agent runtime + existing MCP Swift SDK:** one tool policy for local tools and individually approved remote connections. First cross-tool target: resolve a card from its identifier or image, verify public sold comparables, and return a DKK bid recommendation with useful links and explicit gaps. Add a second workflow with approved personal inputs. Never expose private excerpts to a search tool without authorization. Never send or publish without approval. Increase tool budgets only by scope, not globally.
- **GRDB.swift:** evaluate a migration from the current minimal journal to searchable jobs, steps and verified receipts. Preserve saved notes and make a repeated action distinguishable from a new task. Not integrated yet.
- **AG-UI:** map the runtime's typed events to an activity timeline and later surface approvals and artifacts. A tool returning a response is not proof that an external action succeeded. Not a replacement for the runtime or for iOS background limits.
- **Acceptance:** with the paired PC off, give one ordinary request. The iPhone must pick tools without per-task setup, preserve completed work across interruptions, surface sources and return the actual artifact. Run the same tasks against a leading agent before making any parity claim. Internet is allowed. No new builds until the owner says so.

## Final phase, parked: keep Lumi's current sound and shorten the wait

Do not prioritize further voice development until the core text agent passes the three real workflows above. The existing code stays as a checkpoint.

The private Lumi studio now has session-only **Hurtige talesvar**: a local-only, opt-in mode that asks for a concise answer and reads the accepted response aloud with the selected phone voice. Downloaded speech starts from a smaller first passage; later passages keep the existing limit. Audio and conversation text stay private. It is not yet a hands-free mic loop and does not speak unverified partial replies.

Next, measure end-of-user-speech → transcription → first reply text → first audible speech on the actual iPhone (cold and warm). Reuse [FluidAudio's Silero VAD](https://github.com/FluidInference/FluidAudio) as a candidate for end-of-turn detection against short Danish pauses and noise. Evaluate [Argmax WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) only if the existing recognizer is the bottleneck. Use [LiveKit Swift](https://github.com/livekit/client-sdk-swift) as a candidate for a separate, optional network voice path, not as a requirement for private Lumi or a reason to send private audio off-device. The benchmark is a natural back-and-forth, minimal dead air, an obvious interruption control, and no mic reactivation after stopping or leaving the session.

### Voice comparison on the same iPhone and voice

The private **Svartid** panel records only the last quick reply's in-memory intervals from Send to first displayed text, accepted answer, and playback start as reported by the selected player. It includes no private text, audio, transcript, or persistent telemetry. Playback start is a software signal, not a measured audible waveform. The panel does not measure turn detection or transcription yet.

1. With the PC off, keep the same iPhone model, voice and text model. Compare a cold first reply, an immediate second reply, and one after at least 25 seconds idle. User's actual voice route matters: the downloaded Supertonic path currently releases its cached sessions after 20 seconds; Apple's speech synthesizer uses a different path.
2. Use short Danish requests and one longer request. If first displayed text is early but accepted text is late, compare shorter replies and streaming only committed conversational text. If playback is the slow leg especially after idle, measure model-load cost and memory before considering prewarm. Do not speak tool JSON or tentative assertions.
3. For the future hands-free path, separately measure last speech to end-of-turn and ASR completion, test Danish pauses and noise, and keep an explicit interruption control. The ordinary agent already has a half-duplex hands-free loop and manual **Min tur**; the private Lumi route must not be assumed to share it. Use streaming Silero VAD as a candidate, not an English-only end-of-utterance recognizer for Danish. Never reopen the mic after escape, background, or session close.

## First end-to-end text test: one known PostNord tracking ID

On a saved agent chat on iPhone, with the paired PC off and the existing phone Gmail connection active, try “Tjek min PostNord-pakke [sporingsnummer]” and “Følg min PostNord-pakke [sporingsnummer]”. No cloud text model or per-task route selection is needed for this bounded operation. The original user request authorizes an exact, pinned-account Gmail read; mail contents are not sent to the model. The adapter only uses single-shipment messages from supported sender domains and documented status phrases. A missing, ambiguous or unmatched identifier cannot start a watch.

The first version uses the existing local watch store and notification outbox. Test pre-advice, carrier receipt, no read or ambiguous result, pickup-ready and collected. Replay old and duplicate mail and relaunch before pickup; only a new verified pickup-ready transition should enqueue an alert. Foreground checks or iOS-provided background time only; optional hosted follow-up, lookup by purchase/order alone, the GRDB migration, the AG-UI adapter and Promptfoo execution remain separate. No live mail or account details belong in fixtures.

Size baseline: the earlier #138 Sideloadly GitHub download artifact is 316,899,384 bytes. That measures the download, not the installed footprint or startup memory. This slice adds no new iPhone package, model or media assets. Measure the contents and startup separately before acting on optimization candidates.

### First cross-source workflow: Proshop order → PostNord

Use “Følg min Proshop-ordre [ordrenummer]” or “Tjek min Proshop-ordre [ordrenummer]”. The iPhone looks for the exact order in the connected Gmail account, resolves one tracking ID from an explicit labeled reference or PostNord tracking link, and checks carrier mail in the same pinned account. It never follows the link or sends a mail body to a text model. More than one shipment or no trustworthy match stops the workflow instead of picking one. Fixture tests use fictional IDs. Do not start a build for this change in isolation.
