# FadedAI character animation

All eleven village identities have individual illustrated 1024×1536 masters:
Adam, Atlas, Milo, Noah, Theo, Eva, Luna, Iris, Nova, Saga and Lumi. These are
redraws based on the existing outfits, hair and accessories, not enlargements
of tiny walking sprites. Lumi retains her lilac village outfit. The existing
Lumi/Harper profile portraits and directional walking atlases are preserved.

Each `rigs/<name>.json` contains separately fitted masks and pivots. `fit_cast.py`
records the measured boundaries for the ten additional figures. It reuses the
motion timing, not Adam's masks or artwork. Long hair stays with the upper body.
Skirt and coat masks exclude the relaxed hands when an arm is raised.

## Reproduce locally

Use the official Synfig 1.5.5 CLI. The tested Windows archive was
`SynfigStudio-1.5.5-2026.03.15-win64-79bf7.zip`, SHA-256
`f8e62c860216ed733be092147779df2aa5afdeee34ad9da5736f99ed96550fe0`.

```powershell
python tools/village-synfig/export.py --synfig <path-to-synfig.exe> --character eva --preview
python tools/village-synfig/export.py --synfig <path-to-synfig.exe> --character all
python tools/village-synfig/verify_assets.py
```

Preview renders four inspection frames per motion under ignored
`build/synfig-quality/preview`. Production exports go into `App/Assets/Village/motion`.
Synfig performs all masking, rendering and sheet assembly; Python authors the
editable SIF documents and manifests. Masters below 800 pixels on their shortest
side are rejected. Named shoulder, elbow, neck and waist pivots remain editable.

Each character has five clips: idle, listening, thinking, speaking and a one-shot
greeting. Each clip has 32 frames at 16 fps. Frames are 512×512, packaged in four
4096×512 pages of eight frames. Each RGBA8 page decodes to 8 MiB. The 220 animation
pages occupy 66.84 MiB on disk. Static 512×512 posters are separate.

Render into a fresh output filename before replacing a page: Synfig's sprite
exporter merges into an existing PNG without resizing it. Each page also needs
its own SIF time span. The verifier compares frame 16 against a direct Synfig
render to catch a time reset at page boundaries. It also checks all 1,760 frames
for valid alpha bounds, motion, source identity and dimensions.

## Runtime and integration

Playback is native and offline; no Synfig executable, Rive SDK or remote account
is needed. Synfig remains an external GPL-3.0 authoring tool and is not packaged
with FadedAI. The SIF projects and masks are authored for FadedAI, with no copied
third-party characters. Adam's prompts are in `artwork/PROMPTS.md`; exact prompts
for the additional ten masters are in `artwork/cast-prompts.json`.

The shared player uses the new artwork for frontal standing reactions and chat
stages. Static profiles, the figure picker, preference comparisons and room
compositions use HD posters. Existing portrait-based profiles remain unchanged.
Walking, sleeping and other directions retain their prior artwork. These are
body gestures, not new phoneme-specific mouth rigs or HD directional walks.

`VillageAnimationClip.swift` validates manifests, paging, paths and decoded size.
`VillageSynfigFrames.swift` budgets 96 MiB for pages and 12 MiB for independent
frames/posters. Crops are copied so they do not retain a whole evicted page.
The player pauses offscreen/inactive, in Low Power Mode or Reduce Motion and uses
a static poster without decoding an animation page. Memory warnings clear caches.

## Preview and verification

Serve `cast-preview.html` as index.html beside the manifest and PNG files.
It shows all eleven figures and controls for five motions and pause/resume.
The browser preview uses the actual exported images, not a native app mockup.
The older `preview.html` is retained only as the original Adam trial source.

50 portable Swift tests pass, including page boundaries, malformed manifests,
legacy decoding and one-shot greeting timing. Asset verification passes for all
11 originals and 1,760 frames. Browser figure/reaction switching and pause were
checked. Apple SDK compilation, native memory use and iPhone rendering are not
verified on this Windows machine. No push, CI or IPA build is started.
