# 01 · Komplet kortlægning af Billedstudiet (før Runde 04)

**Plan 11, Runde 04 · Branche `muse/billedstudie` · Base: `07fbee5`**
Kortlægningen er verificeret af to uafhængige kortlægningshold mod koden på basen. Intet her er gættet; hvor noget ikke kunne bekræftes, står det som ubekræftet.

## Modeller og registre
- **Intet fælles modelregister.** Fem uafhængige lister: `StudioImageModel` (iPhone), `LabImageModel` (dublet i EngineLab), `StudioPCImageModel` (PC/Lumi), `PCMediaProfiles` (PC/WanGP) og `NvidiaCloud` (cloud).
- **FLUX.3-navnesammenfald:** WanGP-profilen `flux3_klein` og NVIDIA-modellen `flux-3-image-klein` fremstod som samme model, selv om de er to forskellige endpoints.
- **PC-FLUX ignorerer negativ prompt og strength lydløst** (motoren nulstiller via ConditioningZeroOut) — brugeren fik ingen besked.
- **RealVisXL-status bekræftes aldrig på iOS:** ruten åbnes uden forudgående katalogtjek.
- **Generisk PC-vej stemplede billeder "Stable Diffusion 1.5"** i metadata, uanset hvilken motor PC'en reelt brugte.
- **Ingen målt hastighed i produktionskode** — ingen steder at slå en ærlig hastighed op.
- **Ingen steps/guidance/sampler-brugerindstillinger nogen steder** — alt er hardkodet pr. motor. Kun iPhone-modeller modtager reelt seed/negativ/LoRA; ControlNet er eksplicit slået fra (`configuration.controls = []`); maks. 2 referencer; vægt kun som 3 referencetilstande på SD-vejen; FLUX tvinger `strength = 1`.

## Genereringsveje
- **Tre-fire parallelle veje:** hovedchattens `ChatTransport.generateChatImage`, `AgentImageWorkbench.createImage`, studiets `generateQueuedImages` og `LumiStudioActions.renderLumiPicture`.
- Chatbilleder fik **ingen sidecar-metadata**. Lumi-billeder gik til en scratch-mappe og **blev slettet ved sessionsluk — de nåede aldrig galleriet**.

## Galleri og fremviser
- Galleri: **ingen søgning, ingen mapper** — kun 4 filtre (Alle/Favoritter/I dag/Denne uge) + ét tag-filter.
- **To slags "favoritter" med samme navn:** billed-favorit (sidecar) vs. prompt-favoritter.
- Før/efter findes i **3 parallelle implementeringer**.
- **"Opgrader til 4K" var Lanczos-interpolation**, men blev præsenteret som en opgradering uden forklaring.
- Baggrundsfjernelse (`LocalBackgroundRemoval`, Vision) fandtes kun i `LocalImageAnalysisView` med separat mappe — **ikke forbundet til studiet eller galleriet**.
- Ingen versionshistorik, ingen crop/roter/farvefiltre i studiet. **Ingen færdig-notifikation for billeder.** Maskotten reagerer ikke på billedjobs i hovedappen.
- Ingen billed-views med 0 kaldere; ingen TODO/FIXME i billedfilerne.

## Privat studie (stærkt — se også 11)
- Private billeder lever kun i hukommelsen (`fadedai-private://`), Face ID med kun biometri-policy, auto-ryd default 5 min, ingen auto-gem/deling/Live Activity i privat session, udklip `localOnly` + 120 s.
- Risici: **R1** PC-ruten sender private referencer til PC (backend-oprydning er best-effort), **R2** `PrivateStudioResume`-arkiv ligger ukrypteret på disk, hvis auto-ryd slås fra, **R3** ingen passcode-fallback i biometri-policyen.
- Kunne ikke bekræftes: skærmbillede-beskyttelse, ComfyUI-temp på PC.
