# FadedAI integration

Upstream: https://github.com/didisouzacosta/VideoEditorKit
Pinned source: `c917b1e99ddc631b754a43704c05dfe3836e8183` (MIT).

The Sources, Tests, Package.swift and upstream documentation are kept together.
The 38 MB example preview movie is omitted; the package preview already handles
its absence. Danish translations were added to Localizable.xcstrings and Theme
uses an adaptive blue glass background/accent. The host
applies its blue accent and implements Photos/Files import, durable originals,
editable project snapshots, independent export sharing and montage assembly.
Transcription is omitted from the tray because no provider is configured; no
cloud API is silently enabled. Package tools and export quality options remain
unlocked. No watermark is configured.

The existing iOS-only package tests are preserved. Windows Swift syntax checks
are not an Apple SDK compilation or a substitute for device export tests.
