# 10 — QoL og research (54 punkter)

Del A: 32 punkter fra research-holdet (CapCut, DaVinci, iMovie, Runway, Luma + open source).
Del B: 22 punkter fra kortlægningen af vores egen app.

## A. Research (32)

### CapCut
1. Ét-tryk automatiske captions som standardvalg på alle klip.
2. Færdige templates, så et klip kan få et helt udtryk med ét valg.
3. Tekst-til-tale direkte i editoren.
4. Baggrundsfjernelse med ét tryk.
5. Auto-reframe til 9:16/1:1/16:9 ved deling.
6. Beat-markører på musiksporet, så klip kan klippes på taktslag.

### DaVinci Resolve
7. Cut-side-princip: en forenklet tidslinje til hurtig samling før finredigering.
8. Smart Reframe: motivet holdes i billedet ved formatændring.
9. Hastighedsramper (speed ramps) i stedet for kun fast slowmotion.
10. Farve-presets (LUTs) som ét-tryk-looks.
11. Fairlight-mønster: lydnormalisering til fast LUFS-mål ved eksport.

### iMovie
12. Storyboards/skabeloner, der guider scene for scene.
13. Musik, der automatisk tilpasser sig klippets længde.
14. Trailer-skabeloner med faste pladser til klip.
15. Ét-tryk-deling i opløsning efter destination (besked/social/web).

### Runway
16. Kamera som positiv prompt-formulering ("slow dolly in", ikke "ikke statisk").
17. 4-felts promptbygger: motiv, kamera, lys, stemning.
18. Bevægelsesbørste: mal, hvor i billedet der skal være bevægelse.
19. Prompt-historik med genbrug af indstillinger pr. resultat.

### Luma
20. Keyframes: start- og slutbillede, motoren udfylder bevægelsen.
21. 2 variationer pr. generering som standard, så brugeren vælger.
22. Forlæng-knap direkte på resultatet (jf. vores døde Lumi-continue, 08 §3).
23. Loop-tilstand til korte klip.

### Open source / teknik
24. RIFE (MIT) til frame-interpolation — jævn slowmotion og 24→48 fps.
25. Real-ESRGAN (BSD-3) til opskalering af små lokale resultater (512×320/848×480).
26. whisper.cpp (MIT, allerede i træet) som caption-provider i editoren.
27. CogVideoX-2B (Apache-2.0) som mulig ekstra lokal motor — kræver ydelsestest.
28. Wan (Apache-2.0) — allerede i brug; hold jer til den familie lokalt.
29. LTX-Video: kode Apache-2.0, men vægte under Open Weights License/RAIL-M — tjek vilkår før distribution.
30. HunyuanVideo: **blacklist** — licensen udelukker EU.
31. GPL-3.0-editorer (Kdenlive m.fl.) kan ikke indlejres i iOS — kun mønstre kan kopieres.
32. Seed + indstillinger gemt som metadata på hver fil, så ethvert resultat kan genskabes.

## B. Fra kortlægningen (22)

33. Fælles jobkø/historik på tværs af de fem genereringssystemer.
34. Annuller-knap på PC-generering (kræver endpoint, 08 §1).
35. Genoptagelse af afbrudt iPhone-generering.
36. Færdig-notifikation på alle genereringer (delvist løst i Runde 05 via `JobNotifications`).
37. Seed som indtastbart felt, ikke kun vist (delvist løst: vist på iPhone-resultat).
38. Steps/CFG/opløsning som "Avanceret"-felter, hvor motoren tillader det.
39. Kamera-presets som chips (løst i Runde 05) — udvid med forhåndsvisning af bevægelsen.
40. Storyboard med scene-kort i stedet for manuel frame-kædning (08 §2).
41. "Forlæng klip" på Lumi-resultater (08 §3).
42. Split ved playhead i editoren (08 §5).
43. Overgange i montage (08 §5).
44. Autosave i editoren (08 §6).
45. Undertekster som overlay, der kan redigeres — ikke kun SRT til deling (08 §4).
46. Ét projektbibliotek for alle seks slutsteder (08 §7).
47. Favoritter på gemte videoer (løst i Runde 05).
48. Duplikering af gemte videoer/projekter.
49. Reel "Gem i Fotos" (løst i Runde 05).
50. Format-/opløsningsvælger ved eksport (08 §8).
51. Ærlige labels overalt (delvist løst i Runde 05; "Projekter"-fanen mangler stadig).
52. Dansk→engelsk promptoversættelse med synlig engelsk tekst (08 §9).
53. Faded-system i `PCVideoGenerationView` og widget/Live Activity i stedet for MuseStudio/hårdkodet gradient (08 §10).
54. Revisionshistorik vist i UI — `GamingClipStorage` gemmer allerede op til 3 revisioner, men brugeren kan kun nå dem via `restorePrevious`.
