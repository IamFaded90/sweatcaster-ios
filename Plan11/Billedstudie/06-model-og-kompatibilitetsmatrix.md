# 06 · Model- og kompatibilitetsmatrix

Kilde: kortlægningen på base `07fbee5` + registerkoden fra Hold C. **Ingen hastigheder er målt i produktionskode** — kolonnen siger det ærligt i stedet for at gætte.

## Modeller

| Model | Vej / placering | Opgaver | Status i dag | Hastighed | Licensnote (research) |
|---|---|---|---|---|---|
| Stable Diffusion 1.5 | iPhone (`StudioImageModel.stableDiffusion`) | Generering + redigering m. reference | Installeret-tjek via downloadfiler | Ikke målt | **CreativeML OpenRAIL-M** — kommerciel brug tilladt, men brugsforbud (Attachment A) følger modellen, også i en lukket app |
| FLUX.2 Klein 4B | iPhone (`StudioImageModel.fluxKlein`) | Generering + redigering m. reference | Installeret-tjek via downloadfiler | Ikke målt | **Apache-2.0** — den rigtige FLUX-licens; skeln altid 4B fra 9B |
| StudioPCImageModel (FLUX m.fl.) | PC via Lumi-katalog | Generering + redigering | Katalogstatus via `StudioPCImageCatalog`; FLUX ignorerer negativ prompt/strength | Ikke målt | Afhænger af PC'ens konkrete model — tjek vægtene, ikke kun motoren |
| RealVisXL | PC (`StudioPCImageModel.realvis`) | Generering/redigering | **Bekræftes først ved generering** (intet forudgående tjek) | Ikke målt | SDXL-afledt; konkret licens skal tjekkes på den konkrete download |
| FLUX.3 Klein (WanGP-profil `flux3_klein`) | PC · WanGP (`PCMediaProfiles`) | Generering fra tekst | Hentes fra PC; 512×512, 16 trin (spejler `PCProfileEditor.details`) | Ikke målt | Se FLUX-noterne: 9B/dev-varianter er non-commercial |
| FLUX.2 Klein 4B (WanGP-profil `flux2_klein_4b`) | PC · WanGP | Generering fra tekst | Hentes fra PC; 512×512, 4 trin | Ikke målt | Apache-2.0 (4B) |
| Qwen Image 2.1 Turbo 7B (WanGP-profil) | PC · WanGP | Generering fra tekst | Hentes fra PC; 512×512, 8 trin | Ikke målt | ⚠️ **Qwen Research License** — kun research/evaluering; kommerciel brug kræver separat licens. Forgængeren (2025) var Apache-2.0; licensen skiftede |
| FLUX 3 Image Klein · Cloud (NVIDIA) | Cloud (`NvidiaCloud.imageModel`) | Generering fra tekst | NVIDIA forbundet/ikke forbundet; 1024×1024, 24 trin | Ikke målt | Cloud-model; vilkår hos udbyderen |
| LabImageModel | EngineLab | Dublet af iPhone-listen | Ikke i registeret (lab-flade) | Ikke målt | — |

## Indstillingsmatrix (hvem modtager hvad — fra kortlægningen)

| Indstilling | iPhone (SD 1.5 / FLUX.2 Klein) | PC-Lumi | PC-WanGP | Cloud (NVIDIA) |
|---|---|---|---|---|
| Prompt | Ja | Ja | Ja | Ja |
| Negativ prompt | Ja (reelt) | **Nej på FLUX — nulstilles lydløst før runden; nu advaret i register + værksted** | Ikke dokumenteret | Ikke dokumenteret |
| Seed | Ja | Nej | Nej | Nej |
| LoRA | Ja (SD-vejen) | Nej | Nej | Nej |
| Steps / guidance / sampler | **Fast, hardkodet pr. motor — ingen brugerindstilling nogen steder** | Fast | Fast pr. profil | Fast |
| Referencer | Maks. 2; vægt kun som 3 tilstande på SD; FLUX tvinger strength = 1 | Reference understøttet | Nej (kun tekst) | Nej (kun tekst) |
| ControlNet | **Eksplicit slået fra** (`configuration.controls = []`) | — | — | — |

## Licensregler fra research-notatet (til fremtidige modelvalg)
- **FLUX.2 Klein 4B: Apache-2.0** ✅ · **FLUX 9B / FLUX.1 dev / FLUX.2 dev: FLUX Non-Commercial** ❌ uden BFL-licens.
- **SD 1.5: OpenRAIL-M** — ikke public domain; brugsbegrænsninger følger med.
- **Qwen-Image-2.1: Qwen Research License** ❌ til kommerciel brug uden separat licens (2025-Qwen var Apache-2.0).
- **Draw Things og ComfyUI: GPL-3.0** — kun **mønstre** må kopieres, aldrig kode ind i den lukkede app.
- **Real-ESRGAN Core ML: BSD-3-Clause** ✅ som evt. fremtidig AI-opskalering (modelvalg, se 08).
- Apple-frameworks (Vision, Core Image, PhotosUI) er den eneste "gratis" genbrugsvej uden ny afhængighed; `ImageCreator` er deprecated med slut i iOS 27 — byg ikke på den.
