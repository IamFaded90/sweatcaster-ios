# 03 — Fejl og mangler

## Kritiske mangler

1. **Ingen annullering af PC-generering** — intet cancel-endpoint i backend; brugeren kan kun vente eller lukke appen.
2. **Ingen genoptagelse på iPhone** — afbrydes en lokal generering, startes forfra.
3. **Ingen færdig-notifikation for generering** — kun klipsporet bruger `JobNotifications`.
4. **Storyboard findes ikke** — fler-scene-fortællinger kræver manuel frame-kædning (`prepareContinuation`).
5. **Død funktion:** Lumi `continue_clip` findes i backend (`lumi_continuation.py`), men har ingen Swift-kalder.
6. **Intet projektbibliotek** — videoer spredes på seks slutsteder; "Gemte videoer" dækker kun to.

## Editor-mangler

7. Ingen split ved playhead.
8. Montage uden overgange (`GamingMontage`: ét video+lydspor, 2–12 klip).
9. Undertekster: kittets transskription er deaktiveret i hosten (ingen provider);
   Whisper-SRT til gaming-klip kan kun deles — ingen overlay-visning/redigering.
10. Ingen autosave i editoren.
11. V0-"Undertekster"-toggle er kun prompttekst — den lover en funktion, der ikke findes.

## Indstillings-mangler

12. Brugeren kan ingen steder vælge seed, steps, CFG, opløsning eller kamera — alt hårdkodet/tilfældigt.
13. Kun MP4-eksport; ingen format-/opløsningsvælger (undtagen PC-klip 9:16-framing og editor-crop-presets).
14. Ingen favoritter og ingen duplikering af gemte videoer (før denne runde).
15. Ingen "Gem i Fotos" for video (før denne runde).

## Vildledende tekster (ærlighedsfejl)

16. Fanen **"Projekter"** i Video Studio viser kun PC-spilmapper med "fortnite"/"finals" i navnet — ikke projekter.
17. **"Gem eller del video"** er reelt kun en ShareLink.
18. **"Gem på telefonen"** gemmer i en app-intern mappe, ikke i Fotos/telefonens bibliotek.
19. Fanenavnet **"Video Studio"** dækker klipkompilering, mens generering bor andre steder — begreberne blandes.

## Designafvigelser

20. `PCVideoGenerationView` bruger `MuseStudioBackground`/`MuseStudioButtonStyle` frem for Faded-systemet.
21. Widget/Live Activity bruger hårdkodet gradient.

## Licensrisiko (fra research — se 06 og 10)

22. **HunyuanVideo er blacklistet:** licensen udelukker EU — må ikke indføres.
23. LTX-Video: koden er Apache-2.0, men vægtene ligger under Open Weights License/RAIL-M — vilkår skal tjekkes før evt. distribution.
