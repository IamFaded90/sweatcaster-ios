# AI integration: six sequential changes

Scope approved: finish each point and its local checks before starting the next.
No push, release build, running-backend deployment or restart is authorized here.
Apple SDK and physical iPhone checks remain distinct from portable tests.

1. **Implemented; local checks passed:** ephemeral context from songs, films, selected files/images, clips and creative projects, visible removal control, expiry and private isolation. Six portable tests, Swift syntax and Xcode wiring passed. Physical iPhone UI remains untested.
2. **Implemented; local checks passed:** shared discovery, scoped file reads, verified short-note writes, registered shortcuts, bounded public search and existing studio handoffs across agent model routes plus ordinary chat. Three-call limit, duplicate/cancellation/uncertain-action protection. Eight new portable tests (14 cumulative), syntax and wiring passed. No remote MCP servers were installed.
3. **Implemented; local checks passed:** photo observations feed the selected conversation model with the same agent rules, preferences and bounded history; strictly sequential calls, genuine fallback observations, cancellation and both model attributions. Private sessions retain their existing isolated route. Four new portable tests (18 cumulative), syntax and wiring passed. Actual iPhone memory/Metal behavior remains a device check.
4. **Implemented; local checks passed:** semantic preference replacement, compound-wish preservation, personal/shared precedence, ordinary-chat capture and explicit one-off exclusions. Existing editable memory UI retained. Six new portable persistence/semantics tests (24 cumulative), syntax and wiring passed.
5. **Implemented; local checks passed:** explicit chat edits route to existing image/song/clip/project editors or versioned text files; original artifacts retained, prior-version selection and actual A/B comparison. Text rewriting handles bounded full-source chunks and commits only after every chunk succeeds. Clip storage retains three prior versions. Five new portable tests (29 cumulative), Swift syntax and Xcode wiring passed. Native media rendering and UI require device testing.
6. **Implemented; local checks passed:** deterministic checks of actual text length/word limits, saved document readback, image decoding and native audio/video tracks and durations before successful publication. At most one corrective text-generation attempt; no retries of timeouts or uncertain external writes. Automatic workspace reports distinguish file checks from model judgments and unknown factual correctness. Six new portable checks plus the existing workspace/review regressions: **52 portable tests passed** in total. Apple media checks are wired into the source but require native/device execution.

Existing uncommitted fixes and model additions are preserved. These changes build
on the existing implementations rather than introducing replacement subsystems.

## Remaining validation, not additional implementation promises

- Native Xcode type-checking and Apple-framework tests are unavailable on this Windows machine. Swift parser checks and Xcode project registration pass; no IPA has been built.
- On the iPhone, select an ordinary song/document/image, open an agent chat, check the visible source badge and remove it. Private chats must never show that selection.
- Test a photo question with the chosen conversation model; check attribution and cancellation. Check real RAM behavior when the vision model hands off to the conversation model.
- Say “Svar mig fremover kort og på dansk”, switch model, then “Svar på engelsk”. The short-answer wish must survive; another agent must retain its own wishes. “Kun i dette svar” must remain temporary.
- Say “Gør den kortere”, “Vis ændringerne” and “Brug forrige version” for a saved text. Imported PDFs produce new text versions and do not rewrite the original PDF.
- For media, try an image edit, song revision and clip edit/A-B comparison. Song rendering uses the existing engine; clip proposals still show a preview before saving. Check both local and PC routes. The two new GamingClipVersionTests require the native test target and are not part of the 52 portable tests.
- Try stopping work and reopening the original; verify no false success, duplicate note or duplicate external action. File checks establish readability and measurable constraints, not artistic quality or factual accuracy.

No push, IPA build, service deployment or restart was performed for these six points.
