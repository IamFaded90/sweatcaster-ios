# 04 · Visuelle sammenligninger — før (fra kode) og efter (skitser)

**Vigtigt om skitserne:** Efter-billederne er **designillustrationer** genereret til denne runde i den godkendte Dark-stil (blå→lilla glas, cyan, store billedflader). De er **ikke skærmbilleder af den byggede app**, og deres eksempeltekster er illustration, ikke specifikation — skitse (c) viser fx opdigtede modelnavne og et "Hurtig"-mærke, som den rigtige register-side bevidst **ikke** har (se 12, fund S4). Skitserne ligger i leveringsmappen `04-foer-efter/`.

## MASKOT-REGEL (brugerrettelse, gælder alle skitser og al fremtidig design)

**Statusbadgen bruger altid brugerens egen valgte maskot fra det eksisterende maskotsystem** — Young YN (varm brun hud, camo-bøllehat) eller en af de tre godkendte maskotter (twists-mand, hestehale-dame, space-buns-dame). **Aldrig en ny eller tilfældig figur.** Hvor en skitse viser en anden figur, er det en skitsefejl, ikke et designvalg.

**Forkastede skitser:** De første versioner af (a) og (b) — `efter-a-studie-forside.webp` (kat med kamera) og `efter-b-stilvaelger.webp` (hvid figur med solbriller) — er **forkastet af brugeren** og gælder ikke. De gældende skitser er de to nedenfor, begge med Young YN i badgen øverst til venstre.

## (a) Studiets forside — `media-generation-use-the-second-image-as-the-ex-0-f9691266-8398-4617-b720-57ec2c2ecb28.webp` (GÆLDENDE)
- **Før (fra kode):** Billeder-fanen åbnede direkte i komponist/formular; handlinger lå i menuer og kort. Ingen fliser, ingen Seneste-række.
- **Efter (skitse):** Stor hero-flise "Skab billede", fliser til Redigér foto og Privat studie, og en vandret **Seneste**-række med store miniaturer nederst. Young YN i statusbadgen øverst til venstre. Svarer til Implementering A: `studioHomeFront` i `OfflineStudioImages.swift` med 8 handlingsfliser bundet til ægte funktioner + Seneste-række med de seneste 8 billeder.

## (b) Stilvælger — `media-generation-use-the-second-image-as-the-ex-0-4933e569-6ad6-498c-8bd5-6d7d8a8c96fa.webp` (GÆLDENDE)
- **Før (fra kode):** 3 stile (Foto, Akvarel, Tegning) som små chips.
- **Efter (skitse):** Et gitter af store stilfliser, alle med **samme motiv** (hus ved sø) i hver sin stil, så man sammenligner stile — ikke motiver (research-notatets ærlighedsregel §3). Young YN i statusbadgen øverst til venstre. **Ærlig afvigelse:** Den byggede kode (A) bruger indtil videre ikon/gradient-fliser, fordi ægte samme-motiv-miniaturer kræver en asset-pipeline, som ikke findes i appen endnu; det står i koden og i 08 som Codex-opgave. Skitsen viser målet, ikke den leverede flise-type. Antal: skitsen blev bestilt med 18 stile; kataloget i koden har **19** indbyggede stile.

## (c) Modelregister "Alle billedmodeller" — `efter-c-modelregister.webp`
- **Før (fra kode):** Findes ikke. Modeller var spredt over fem uafhængige lister.
- **Efter (skitse):** Én listeside grupperet iPhone / PC / Cloud med status og ærlige noter ("Hastighed er ikke målt"). Svarer til `StudioImageModelRegistryView` i `StudioImageControls.swift` (Implementering C). Skitsens konkrete modelnavne/-tal er illustration og må ikke læses som registerets indhold. Maskot-reglen ovenfor gælder også her: en evt. figur i skitsen, der ikke er brugerens maskot, er en skitsefejl.

## (d) Galleri med søgning — `efter-d-galleri-soegning.webp`
- **Før (fra kode):** Gitter med 4 filtre + tag-menu; ingen søgning, ingen sortering.
- **Efter (skitse):** Søgefelt øverst, filter-chips og store miniaturer (2 pr. række). Svarer til Implementering B: `.searchable` i `OfflineStudioGallery.swift`, sorteringsvælger og tag-chips ("Samlinger"). Maskot-reglen ovenfor gælder også her.
