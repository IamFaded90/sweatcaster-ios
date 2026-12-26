# 06 — Model- og kompatibilitetsmatrix

Alle videomotorer fra kortlægningen. "Indstillinger" = hvad brugeren kan styre i appen i dag.

| Motor/system | Opgaver | Platform | Nøgleindstillinger (bruger) | Licens | Status |
|---|---|---|---|---|---|
| Wan 2.1 (lokal) | Tekst→video, korte klip 2–3 sek. | iPhone | Ingen (opløsning fast 512×320) | Apache-2.0 | I brug |
| FastWan (FastWan2.1-T2V-1.3B) | Tekst→video, højere opløsning | iPhone | Ingen (fast 848×480-kontrakt) | Apache-2.0 (FastVideo) | I brug, eksperimentel rute |
| VACE-prøve | Video-redigering/reference-prøve | iPhone | Ingen (fast 128×128) | Apache-2.0 (Wan-familien) | Prøve/eksperiment |
| LTX (studio-video) | Tekst/billede→video via ComfyUI | PC | Ingen seed/steps/CFG i appen; ingen annullering | Kode Apache-2.0; **vægte Open Weights License/RAIL-M** | I brug |
| Wan 2.2 (studio-video) | Tekst/billede→video via ComfyUI | PC | Som LTX | Apache-2.0 | I brug |
| Wan 2.1 (studio-video) | Tekst/billede→video via ComfyUI | PC | Som LTX | Apache-2.0 | I brug |
| AnimateDiff (studio-video) | Bevægelse på billeder/klip via ComfyUI | PC | Mode-valg; ellers som LTX | Apache-2.0 (kode) | I brug |
| Lumi | Scener + forlængelse (`continue_clip`) | PC | Scenevalg; forlængelse **ikke kaldbart fra appen** | Egen backend | Delvist død (se 03 #5) |
| WanGP-profiler | Profilbaseret generering | PC | Profilvalg | WanGP-vilkår tjekkes ved distribution | I brug |
| Veo | Cloud tekst→video | Cloud | Prompt; ingen kamera/seed i appen | Googles tjenestevilkår | I brug; nu med i "Gemte videoer" |
| VideoEditorKit | Trim, slowmotion, lyd, musik, crop-presets | iPhone | Tidslinje + chat-plan (`GamingEditPlan`) | MIT (vendored) | I brug; transskription deaktiveret i host |
| Whisper (lokal, whisper.cpp) | SRT-undertekster til gaming-klip | iPhone/PC-flow | Ingen overlay-redigering; SRT kun til deling | MIT | I brug, begrænset |
| GamingMontage | Montage 2–12 klip | iPhone/PC-flow | Klipvalg; ét video+lydspor; ingen overgange | Egen kode | I brug |

## Kandidater fra research — ikke indført

| Kandidat | Licens | Vurdering |
|---|---|---|
| CogVideoX-2B | Apache-2.0 | Mulig lokal/PC-kandidat; kræver ydelsestest før beslutning |
| HunyuanVideo | **Licens udelukker EU** | **BLACKLIST — må ikke bruges** |
| RIFE | MIT | Frame-interpolation (jævnere slowmotion/24→48 fps) — oplagt kandidat |
| Real-ESRGAN | BSD-3 | Opskalering af 512×320/848×480-resultater — oplagt kandidat |
| Kdenlive m.fl. (GPL-3.0-editorer) | GPL-3.0 | Kan **ikke** indlejres i iOS-appen; kun inspiration |
