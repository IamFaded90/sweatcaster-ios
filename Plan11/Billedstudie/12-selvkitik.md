# 12 · Selvkritik — hele rundens diff læst hunk for hunk

**Metode:** Diff `07fbee5` → branchens head er læst hunk for hunk for alle tre holds filer (A: `OfflineStudio.swift`, `OfflineStudioImages.swift`, `OfflineStudioTypes.swift`, `OfflineStudioImageProcessing.swift` · B: `OfflineStudioGallery.swift`, `LumiStudioActions.swift`, `LumiStudio.swift`, `AgentImageWorkbench.swift` · C: `StudioImageControls.swift`, `PhoneModelsView.swift`, `NvidiaCloud.swift`). **Intet er kompileret** — kontrollen er læsning og signatur-sammenligning, ikke en build.

## Efterprøvet og i orden
- **(a) Intet eksisterende fjernet:** Ingen model, funktion eller valg er slettet. De eneste fjernelser er: den gamle 3-stils flise-implementering (erstattet, se S2), knapteksten "Opgrader til 4K" (omdøbt, funktionen `upscaleImage` er urørt) og det falske metadata-stempel "Stable Diffusion 1.5" på den generiske PC-vej (rettet til "PC · generisk"). "Foto" virker fortsat som stil-alias.
- **(b) Signaturer — alle nye kald er sammenlignet med definitionerne:**
  - `storeImageDetails(_:for:)` — definition i `OfflineStudioGallery.swift`; A/B's kald matcher, og den transiente privat-vej (hukommelse) rammer korrekt, fordi `storePrivateImage` registreres før metadata skrives.
  - `JobNotifications.shared.completed(kind:server:id:title:)` — identisk med det eksisterende kald i `StudioImageDownloads.finish`; A's kald bruger samme form.
  - `LocalBackgroundRemoval.remove(_:) async throws -> Data` — definition i `LocalImageAnalysis.swift`; A/B's kald matcher.
  - `StudioImageFiles.destination(in:)` (ikke-kastende) og `prepare(_)` (kastende) — B's brug med `safeWriteURL`-indpakning matcher; `StudioImageGeneration.render(model:prompt:negative:seed:…)` har `negative:`-parameteren, som B nu bruger i værkstedet; `PCMediaProfiles.Kind.image.choices` er `[(String, String)]`, som C forudsætter; `StudioImageModel.renderSize/renderSteps/isInstalled/downloadFiles` er offentlige medlemmer, som C's register bruger.
- **(c) Privat-guards:** Alle nye veje, der rører disk eller notifikationer, er gennemgået — se listen i 11. Notifikationen er dobbelt-guardet; galleri-baggrundsfjernelse er dobbelt-guardet (før og efter await) og deaktiveret i UI i privat session; forsidens private vej går kun til hukommelsen.
- **(d) Parentesbalance:** Klamme-/parentes-/kantparentes-tælling (rå tælling, samme metode på begge sider) er **0 i difference for alle ændrede filer**, base som head. Det er en grov kontrol — den fanger ikke typefejl.
- **(e) Registeret lover ikke for meget:** Ingen hastighedstal ("Hastighed er ikke målt" på hver række), ingen indstillinger, motorerne ikke har; WanGP-trintallene spejler `PCProfileEditor.details` i `SongStudioAPI.swift` og er efterprøvet mod dens konkrete værdier.

## Fund
- **S1 — RETTET (`c335f95`):** Forsidens flise hed "Forbedr kvalitet", men kalder `upscaleImage` (Lanczos-interpolation) — samme uærlighed, som B rettede i galleriet. Omdøbt til "Forstør til 4K". Kun den ene linje er ændret.
- **S2 — IKKE rettet, dokumenteret (08, pkt. 14):** Stilvælgeren viste før runden ægte board-fotos (`MuseBoardPhoto.style`) for Foto/Akvarel/Tegning i Faded-tema. A's nye fliser er ikon/gradient for alle stile — et reelt visuelt tilbageskridt for de 3 stile og i spænding med research-notatets regel om eksemplerbilleder. Ikke rettet her, fordi den gamle flise-API hænger på `MuseTool`-board-systemet, og en blind genindførelse risikerer at bryde den nye 19-stils vælger; den rigtige løsning er ægte samme-motiv-assets til alle stile.
- **S3 — Risiko, ikke rettet:** Galleriets søge-/sorteringstilstand bor i en delt singleton (`StudioGalleryQuery.shared`), ikke i SwiftUI-state. Den virker kun, fordi bindings genbygger den cachede `@State`-liste ved hver ændring; det er skrøbeligt ved fremtidige ændringer og er **ikke** kompilerings- eller enhedsverificeret.
- **S4 — Egne skitser:** Efter-skitsen til registeret (04c) indeholder opdigtede modelnavne og et "Hurtig"-mærke, som den rigtige side bevidst ikke har. Skitserne er mærket som illustrationer i 04, men de burde ikke have indeholdt hastighedspåstande overhovedet.
- **S5 — Lille upræcis hed, ikke rettet:** Registerets iPhone-række siger "16 trin ved generering" for SD 1.5; det er tekst-til-billede-tallet (`renderSteps`). Reference-renderinger bruger 24/28 trin (`referenceRenderSteps`). Teksten er ikke forkert for generering, men dækker ikke redigering.
- **S6 — Lille rest:** Fremviserens favorit-skift skriver sidecaren direkte; galleriets indeks kan vise forældet favorit, til galleriet genindlæses.
- **S7 — Kvalitetsnuance, ikke rettet:** Forsidens "Redigér et billede" bygger referencen på en 768 px-miniature (i privat session bevares originalen som `StudioEditingPhoto`; i offentlig session er det miniaturen, der sendes). Det kan give et dårligere udgangspunkt end galleriets "Viderebyg på billede" og bør samles af Codex.
- **S8 — Dublet-logik:** B's Lumi-gem skriver sidecar-JSON manuelt i stedet for at genbruge `storeImageDetails`/`StudioImageSidecar`. Formatet er det samme i dag; ved en formatændring kan vejene drive fra hinanden.

## Ærlige rester
- **0 builds, 0 tests** (se 07). Alt ovenfor er læse-verificeret, ikke kørt.
- Chat-billedflowet er uberørt; R1/R2/R3 er åbne; ingen hastighed er målt; stilfliserne mangler ægte eksempler. Se 08 og 09.

## Opfølgning (små arbejdsindikatorer) — egenkontrol

- Diffen er bevidst lille: én ny `@State` (`loadingHomeReference` i `OfflineStudio.swift`), flag-sætning i de to eksisterende hentefunktioner (`loadHomeReference`, `loadReferenceFile`) og to visningssteder i `studioHomeFront` (hjul på referenceflisen + hjul/tekst i Filer-knappen). Ingen signaturer er ændret, intet er fjernet, ingen andre kodefiler er rørt.
- Parentesbalance (rå tælling, samme metode som ovenfor): `OfflineStudio.swift` 0 i difference på alle tegn; `OfflineStudioImages.swift` kun matchede par (+6 klammer, +13 parenteser) fra de tilføjede blokke.
- Nulstillingen i `loadHomeReference` er identitets-guarded (`homeReferenceItem == item`) som `loadBasePhoto`s `loadingBaseImage`, så et hurtigt nyt valg ikke slukker hjulet for den nye hentning; i `loadReferenceFile` nulstiller en `defer` i selve tasken.
- Gennemgangen af de øvrige flader (generering, baggrundsfjernelse, 4K, downloads, Lumi, værksted) er læse-verificeret mod de konkrete visningssteder, som er listet i 05 — ikke antaget ud fra funktionsnavne.
- **Ikke kompileret eller enhedstestet** — som resten af runden er kontrollen læsning og tælling, ikke en build.
