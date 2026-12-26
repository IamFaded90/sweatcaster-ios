# 03 · Fejl og mangler (før Runde 04)

Nummereret, så 05 og 08 kan henvise præcist. Alvor: **F** = forkert/uærlig adfærd, **M** = manglende funktion, **D** = design/overblik.

1. **F1 — Falsk modelstempel:** Generisk PC-vej skrev `model = "Stable Diffusion 1.5"` i metadata uanset reel motor.
2. **F2 — Lydløst tab af indstillinger:** PC-FLUX ignorerer negativ prompt og strength uden besked til brugeren.
3. **F3 — Navnesammenfald:** WanGP `flux3_klein` og NVIDIA `flux-3-image-klein` fremstod som samme model.
4. **F4 — Uærlig 4K-tekst:** "Opgrader til 4K" er CILanczos-interpolation, ikke AI-opskalering — teksten sagde det ikke.
5. **F5 — RealVisXL-status ukendt:** Ruten åbnes uden katalogtjek; UI kunne ikke sige, om modellen er klar.
6. **M1 — Intet modelregister:** Fem uafhængige lister, ingen samlet oversigt, ingen målt hastighed nogen steder.
7. **M2 — Ingen indstillingskontrol:** Steps/guidance/sampler er hardkodede pr. motor; brugeren kan ikke justere noget.
8. **M3 — Lumi-billeder mistes:** Scratch-lagring slettes ved sessionsluk; ingen "Gem i galleri".
9. **M4 — Chat- og værkstedsbilleder uden metadata:** Ingen sidecar → ingen søgning, info eller favorit på lige fod (værksted rettet i runden, chat ikke).
10. **M5 — Galleri uden søgning/sortering/mapper:** Kun 4 filtre + ét tag.
11. **M6 — Baggrundsfjernelse isoleret:** Kun i `LocalImageAnalysisView`, ikke i studie/galleri.
12. **M7 — Ingen færdig-notifikation** for billedjobs (downloads havde det, generering ikke).
13. **M8 — Ingen versionshistorik, crop, roter eller farvefiltre i studiet.**
14. **M9 — Kun 3 stile, ingen egne stile.**
15. **M10 — Reference kun fra Fotos** — ingen import fra appen Filer.
16. **M11 — Maskot og Live Activity reagerer ikke på billedjobs.**
17. **D1 — Forsiden var en formular, ikke en visuel indgang** (ingen fliser/Seneste).
18. **D2 — Fremviseren var handlingsløs** (ingen Del/Favorit/Info).
19. **D3 — To "favoritter"-begreber med samme navn** (billede vs. prompt) forvirrer.
20. **P1–P3 — Privatlivsrisici R1/R2/R3** (se 11): PC-rute med private referencer, ukrypteret resume-arkiv, ingen passcode-fallback.
21. **Ubekræftet:** Skærmbillede-beskyttelse i privat studie; ComfyUI-tempfiler på PC. Ikke påstået løst nogen steder i runden.
