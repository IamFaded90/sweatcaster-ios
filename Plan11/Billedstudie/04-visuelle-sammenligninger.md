# 04 · Visuelle sammenligninger — før (fra kode) og efter (skitser)

**Vigtigt om skitserne:** Efter-billederne er **designillustrationer** genereret til denne runde i den godkendte Dark-stil (blå→lilla glas, cyan, store billedflader). De er **ikke skærmbilleder af den byggede app**, og deres eksempeltekster er illustration, ikke specifikation — skitse (c) viser fx opdigtede modelnavne og et "Hurtig"-mærke, som den rigtige register-side bevidst **ikke** har (se 12, fund S4). Skitserne ligger i leveringsmappen `04-foer-efter/`.

## (a) Studiets forside — `efter-a-studie-forside.webp`
- **Før (fra kode):** Billeder-fanen åbnede direkte i komponist/formular; handlinger lå i menuer og kort. Ingen fliser, ingen Seneste-række.
- **Efter (skitse):** Stor hero-flise "Skab billede", fliser til Redigér foto og Privat studie, og en vandret **Seneste**-række med store miniaturer nederst. Svarer til Implementering A: `studioHomeFront` i `OfflineStudioImages.swift` med 8 handlingsfliser bundet til ægte funktioner + Seneste-række med de seneste 8 billeder.

## (b) Stilvælger — `efter-b-stilvaelger.webp`
- **Før (fra kode):** 3 stile (Foto, Akvarel, Tegning) som små chips.
- **Efter (skitse):** Et gitter af store stilfliser, alle med **samme motiv** (hus ved sø) i hver sin stil, så man sammenligner stile — ikke motiver (research-notatets ærlighedsregel §3). **Ærlig afvigelse:** Den byggede kode (A) bruger indtil videre ikon/gradient-fliser, fordi ægte samme-motiv-miniaturer kræver en asset-pipeline, som ikke findes i appen endnu; det står i koden og i 08 som Codex-opgave. Skitsen viser målet, ikke den leverede flise-type. Antal: skitsen blev bestilt med 18 stile; kataloget i koden har **19** indbyggede stile.

## (c) Modelregister "Alle billedmodeller" — `efter-c-modelregister.webp`
- **Før (fra kode):** Findes ikke. Modeller var spredt over fem uafhængige lister.
- **Efter (skitse):** Én listeside grupperet iPhone / PC / Cloud med status og ærlige noter ("Hastighed er ikke målt"). Svarer til `StudioImageModelRegistryView` i `StudioImageControls.swift` (Implementering C). Skitsens konkrete modelnavne/-tal er illustration og må ikke læses som registerets indhold.

## (d) Galleri med søgning — `efter-d-galleri-soegning.webp`
- **Før (fra kode):** Gitter med 4 filtre + tag-menu; ingen søgning, ingen sortering.
- **Efter (skitse):** Søgefelt øverst, filter-chips og store miniaturer (2 pr. række). Svarer til Implementering B: `.searchable` i `OfflineStudioGallery.swift`, sorteringsvælger og tag-chips ("Samlinger").
