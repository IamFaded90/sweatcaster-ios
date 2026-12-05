# FadedAI: PC-independent personal iPhone assistant

The iPhone must work when the paired PC is off or disconnected. Internet on the iPhone is allowed; airplane mode is an optional additional check of local features. Local files stay on-device for these workflows. Hermes is deferred until the phone milestone is verified.

1. **Act:** start in ordinary chat; discover and use the agent's available tools without a task-specific mode.
2. **Remember and follow up:** preserve verified results and, in later slices, durable task state and explicit opt-in follow-up. Never repeat an uncertain write.
3. **Deliver:** give the user the actual artifact with a receipt, not just a description of a plan.

## First slice: verified offline workspace brief

On the phone route, the agent can discover its own workspace without trigger words, list recent files, read up to three selected files in one bounded call, and save a new note only when the original request authorizes it. The saved note is read back before the chat reports success. Local source material is evidence, not authorization. No network permissions, external accounts, or new inference libraries are added.

Device acceptance test (prepare the existing local model and import mock notes into a test agent first):

1. Turn off or disconnect the paired PC, keep Wi-Fi or mobile data on, and use the iPhone route. Ask in Danish: "Hvad fandt vi egentlig frem til i går? Saml de åbne punkter, og gem et kort notat."
2. Check that the app finds relevant files, reads at least two when appropriate, and provides a verified receipt. Relaunch the app and confirm the new note exists with both sources represented and originals unchanged.
3. Repeat with "Opsummér, men gem ikke noget." Confirm no new file. Try a file belonging to a second agent; the tool must not read it.
4. Repeat with alternate wording without naming a tool. An operation not performed must not be reported as completed.

Next: persist explicit task lifecycle and add a real local media workflow (select clips, identify a segment, caption and export a copy). AG-UI-style events can expose trustworthy progress; they are not the execution engine. Network and long-running background tasks are separate, optional work.

## Second slice: a local task can be picked up again

A chat request to save a note writes a local checkpoint under **Arbejdsrum → Opgaver → Lokale chatopgaver** when its first local tool starts. After an interruption choose **Fortsæt i chat** or type **fortsæt sidste opgave**. It reuses the saved request and only local tools. It can repeat reads, but never repeats a completed save: the file and completion record are written together. Nothing starts automatically when the app is reopened.

On a test iPhone, stop after the task finds sources, reopen the chat, resume, and confirm the same task has exactly one note. Reopening or retrying after a confirmed save must not create another file.

## Third slice: local highlight and subtitle files

For one clip, tap **Giv til agent** on its card. With two or more clips in the library, **Lav montage** lets you select up to three; use **Giv agenten de valgte klip** without creating a montage. Neither button starts generation. Within 15 minutes, switch to ordinary saved agent chat. A direct chat request such as "Lav et kort klip med danske undertekster fra mine valgte klip" runs a local vision pass, chooses a sampled moment, transcribes its speech with timestamped Whisper, exports a short new MP4 and saves a separate timed SRT. The chat offers both files. This is a separate subtitle file, not burned-in captions or translation. It requires a prepared local vision model and the base or small multilingual Whisper pack. No file is reported saved if speech or the result cannot be verified. On a real iPhone with the PC off, start with only one saved clip containing clear Danish speech near a visible highlight. In chat, **Stemme → Hent lille offline-model · 60 MB** installs the compatible base pack. The Danish-only pack does not meet the timestamp requirement. Confirm the new MP4 opens, the separate SRT matches the speech, and the original clip is still available. Repeat with several clips to check the bounded selection.

## Next stage: measure full jobs, not number of features

- **Swift agent runtime + existing MCP Swift SDK:** one tool policy for local tools and individually approved remote connections. First cross-tool target: read a selected local note, verify public sources, and return a local price sheet with source links and explicit gaps. Never expose private excerpts to a search tool without authorization. Never send or publish without approval. Increase tool budgets only by scope, not globally.
- **GRDB.swift:** evaluate a migration from the current local note journal to searchable jobs, steps and verified receipts. Preserve saved notes and make a repeated action distinguishable from a new task. Not integrated yet.
- **AG-UI:** map the runtime's typed events to an activity timeline and later surface approvals and artifacts. A tool returning a response is not proof that an external action succeeded. Not a replacement for the runtime or for iOS background limits.
- **Acceptance:** with the paired PC off, give one ordinary request. The iPhone must pick tools without per-task setup, preserve completed work across interruptions, surface sources and return the actual artifact. Run the same tasks against a leading agent before making any parity claim. Internet is allowed. No new builds until the owner says so.

## Voice: keep Lumi's current sound and shorten the wait

The private Lumi studio now has session-only **Hurtige talesvar**: a local-only, opt-in mode that asks for a concise answer and reads the accepted response aloud with the selected phone voice. Downloaded speech starts from a smaller first passage; later passages keep the existing limit. Audio and conversation text stay private. It is not yet a hands-free mic loop and does not speak unverified partial replies.

Next, measure end-of-user-speech → transcription → first reply text → first audible speech on the actual iPhone (cold and warm). Reuse [FluidAudio's Silero VAD](https://github.com/FluidInference/FluidAudio) as a candidate for end-of-turn detection against short Danish pauses and noise. Evaluate [Argmax WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) only if the existing recognizer is the bottleneck. Use [LiveKit Swift](https://github.com/livekit/client-sdk-swift) as a candidate for a separate, optional network voice path, not as a requirement for private Lumi or a reason to send private audio off-device. The benchmark is a natural back-and-forth, minimal dead air, an obvious interruption control, and no mic reactivation after stopping or leaving the session.

### Voice comparison on the same iPhone and voice

The private **Svartid** panel records only the last quick reply's in-memory intervals from Send to first displayed text, accepted answer, and playback start as reported by the selected player. It includes no private text, audio, transcript, or persistent telemetry. Playback start is a software signal, not a measured audible waveform. The panel does not measure turn detection or transcription yet.

1. With the PC off, keep the same iPhone model, voice and text model. Compare a cold first reply, an immediate second reply, and one after at least 25 seconds idle. User's actual voice route matters: the downloaded Supertonic path currently releases its cached sessions after 20 seconds; Apple's speech synthesizer uses a different path.
2. Use short Danish requests and one longer request. If first displayed text is early but accepted text is late, compare shorter replies and streaming only committed conversational text. If playback is the slow leg especially after idle, measure model-load cost and memory before considering prewarm. Do not speak tool JSON or tentative assertions.
3. For the future hands-free path, separately measure last speech to end-of-turn and ASR completion, test Danish pauses and noise, and keep an explicit interruption control. The ordinary agent already has a half-duplex hands-free loop and manual **Min tur**; the private Lumi route must not be assumed to share it. Use streaming Silero VAD as a candidate, not an English-only end-of-utterance recognizer for Danish. Never reopen the mic after escape, background, or session close.
