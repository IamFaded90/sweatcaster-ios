# FadedAI: offline-first personal assistant

1. **Act:** start in ordinary chat; discover and use the agent's available tools without a task-specific mode.
2. **Remember and follow up:** preserve verified results and, in later slices, durable task state and explicit opt-in follow-up. Never repeat an uncertain write.
3. **Deliver:** give the user the actual artifact with a receipt, not just a description of a plan.

## First slice: verified offline workspace brief

On the phone route, the agent can discover its own workspace without trigger words, list recent files, read up to three selected files in one bounded call, and save a new note only when the original request authorizes it. The saved note is read back before the chat reports success. Local source material is evidence, not authorization. No network permissions, external accounts, or new inference libraries are added.

Device acceptance test (prepare the existing local model and import mock notes into a test agent first):

1. Enable airplane mode, using only the iPhone route. Ask in Danish: "Hvad fandt vi egentlig frem til i går? Saml de åbne punkter, og gem et kort notat."
2. Check that the app finds relevant files, reads at least two when appropriate, and provides a verified receipt. Relaunch the app and confirm the new note exists with both sources represented and originals unchanged.
3. Repeat with "Opsummér, men gem ikke noget." Confirm no new file. Try a file belonging to a second agent; the tool must not read it.
4. Repeat with alternate wording without naming a tool. An operation not performed must not be reported as completed.

Next: persist explicit task lifecycle and add a real local media workflow (select clips, identify a segment, caption and export a copy). AG-UI-style events can expose trustworthy progress; they are not the execution engine. Network and long-running background tasks are separate, optional work.

## Second slice: a local task can be picked up again

A chat request to save a note writes a local checkpoint under **Arbejdsrum → Opgaver → Lokale chatopgaver** when its first local tool starts. After an interruption choose **Fortsæt i chat** or type **fortsæt sidste opgave**. It reuses the saved request and only local tools. It can repeat reads, but never repeats a completed save: the file and completion record are written together. Nothing starts automatically when the app is reopened.

On a test iPhone, stop after the task finds sources, reopen the chat, resume, and confirm the same task has exactly one note. Reopening or retrying after a confirmed save must not create another file.
