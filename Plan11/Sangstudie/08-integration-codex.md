# 08 — Integrationsopgaver til Codex

Hver opgave har fil, symbol og acceptkriterium. Intet her er bygget i denne
runde; runden har kun gjort UI ærligt om grænserne.

## 0. FØRST: testkonsekvens

- **Fil:** `Tests/SongStudioTests.swift:147-152`.
- **Opgave:** Slet `testComparisonKeepsPositionWithinTheExcerptAndRejectsInvalidTimes`.
- **Hvorfor:** `SongComparison` er fjernet i denne runde (0 produktionskaldere,
  grep-verificeret i hele repoet).
- **Accept:** Testmålet kompilerer.

## 1. Ægte motorparametre i payloads

- **Filer/symboler:** `App/SongStudioAPI.swift` (`LiveAPI.createSong`,
  `SongStudioAPI`-payload) + `backend/sweatcaster/song_engine.py`.
- **Opgave:** Før seed/steps/BPM som ægte felter i payload og backend i stedet
  for (kun) metadatalinjen i prompten — i det omfang den underliggende
  ACE-Step-API reelt accepterer dem. Felter, motoren afviser, må ikke sendes
  som pynt.
- **Accept:** En generering med BPM sat viser BPM som felt i den loggede
  payload til backend, og resultatet afspejler det; seed kan genskabes og
  giver samme seed-værdi i jobbets metadata.

## 2. PC: cancel-endpoint, idempotent submit, total job-timeout

- **Filer:** `backend/sweatcaster/song_studio.py`, `song_engine.py`.
- **Opgave:** Cancel-endpoint pr. job; idempotensnøgle på submit (samme nøgle
  = samme job, ikke et nyt); total timeout pr. job, så et hængende job fejler
  ærligt i stedet for at stå som igangværende for evigt.
- **Accept:** Dobbelt-submit med samme nøgle giver ét job; cancel stopper et
  kørende job og markerer det annulleret; et job, der overskrider timeout,
  ender i en fejltilstand med dansk besked i appen.

## 3. Baggrundssikker telefongenerering

- **Filer:** `App/PhoneSongStudio.swift`, `App/SongStudioSession.swift`
  (`handlePhase`), OfflineSongRuntime-integrationen.
- **Opgave:** Persisteret, genoptagelig generering: jobtilstand gemmes, så en
  generering kan fortsætte eller genoptages, når appen vender tilbage fra
  baggrunden — i stedet for at stoppe, som UI i dag ærligt advarer om.
- **Accept:** Start en generering, læg appen i baggrunden i 60 s, vend
  tilbage → genereringen er enten fortsat eller genoptaget uden datatab.

## 4. Notifikation, når en sang er færdig

- **Filer:** RuntimeSupport (notifikationskategorier) + kaldesteder i
  telefon- og PC-flowet (`PhoneSongStudio`, `SongStudioSession`).
- **Opgave:** Ny notifikationskategori `"song"`; kald ved færdig sang på både
  telefonruten og PC-ruten (PC: når katalog-polling ser jobbet færdigt).
- **Accept:** En færdiggjort sang i baggrunden udløser én notifikation med
  sangens titel på begge ruter; ingen dubletter ved genåbning.

## 5. Maskot-musiktilstand + ægte fremdrift til Live Activity

- **Filer:** `App/HomeView` (maskottilstand), `App/SongActivityLink.swift`
  / RenderActivity.
- **Opgave:** Maskotten viser musiktilstand under generering; Live Activity
  får en ægte fremdriftsbrøk fra genereringen i stedet for en ubestemt
  indikator, hvor motoren kan levere fremdrift.
- **Accept:** Under generering ses musiktilstanden, og Live Activitys
  fremskridt svarer til motorens rapporterede fremdrift; hvor fremdrift ikke
  findes, vises ubestemt indikator — aldrig en opdigtet procent.

## 6. MusicWorkbench — hele pakken

- **Filer:** `App/MusicWorkbench.swift`, `MusicWorkbenchFiles.swift`,
  `MusicWorkbenchView.swift`, MusicWorkbenchRuntime.
- **Opgaver:** (a) fade in/out; (b) MP3/AAC-eksport; (c) forlængelse af lyd;
  (d) reverb-feltet: forbind det reelt eller fjern det (det er i dag
  virkningsløst); (e) PC-stems som flade i studiet (efterbehandling);
  (f) YouTube-import direkte i studiet.
- **Accept:** Hver funktion ændrer den eksporterede/afspillede lyd hørbart og
  målbart; reverb-feltet findes kun, hvis det virker.

## 7. Tekst-AI: PC/cloud-fallback + dansk tidskodet tekst

- **Filer:** `App/PhoneSongStudio.swift` (`SongTextAssistant`), backend-rute
  efter Codex' valg.
- **Opgave:** Fallback til PC/cloud, når den lokale telefonmodel ikke er klar
  eller fejler; dansk tidskodet tekst (timestamps pr. linje/afsnit) som
  valgfrit output, hvor motoren kan levere det.
- **Accept:** Med lokal model deaktiveret leverer fallbacken stadig en
  sangtekst; tidskodet output har tider, der matcher lydens afsnit.

## 8. WanGP/Flash-profiler: ær længde/sprog eller mærk ærligt

- **Filer:** `backend/sweatcaster/song_routes.py` (profiler), app-visning via
  `SongEngineLabel.pcProfile`.
- **Opgave:** Profilerne (WanGP Turbo 2B, ACE Music V1 Flash) er i dag fast
  30 s og ignorerer sprog/længde. Enten skal de ære parametrene, eller UI skal
  mærke "Fast 30 s" ved profilvalget.
- **Accept:** Et job med længde 90 s på en profil giver enten 90 s lyd eller
  en synlig "Fast 30 s"-mærkning før afsendelse.

## 9. Telefonrute: versionsløkke

- **Filer:** `App/SongStudioView.swift`, `App/PhoneSongStudio.swift`.
- **Opgave:** Kald `create` pr. version med frisk `draft.id`, vent på
  færdiggørelse mellem kald (samme mønster som PC'ens
  `submitPCSongVersions`). Den ærlige note ved versions-stepperen er allerede
  bygget i `028fe68` ("Flere versioner gælder, når sangen laves på PC'en. På
  iPhone laves én sang ad gangen."), så denne opgave gælder kun selve løkken,
  hvis noten ikke er nok.
- **Accept:** Telefonruten opretter N versioner ved versionCount = N, og
  captionen fra `028fe68` fjernes eller omskrives, så den ikke længere
  modsiger adfærden.

## 10. Tidsstemplet tekst-versionsliste

- **Filer:** `App/SongStudio.swift` (`SongLyricDrafts`-modellen),
  `SongStudioSession`, editor-UI.
- **Opgave:** Udvid teksthistorikken fra pr.-valg-tekster til en tidsstemplet
  liste af versioner, som brugeren kan se og gendanne fra.
- **Accept:** Hver gemt tekstændring optræder med tidspunkt på listen, og en
  ældre version kan gendannes uden at overskrive nyere versioner tavst.

## 11. Unik coverkunst-pipeline

- **Filer:** Efter Codex' valg (app + evt. backend).
- **Opgave:** Generér/vælg unik coverkunst pr. sang i stedet for de nuværende
  palet-gradient-covers i Mine sange.
- **Accept:** To sange fra samme kladde får forskellige covers, som gemmes med
  jobbet og vises i Mine sange og afspilleren.

## 12. RVC: brugerens egen stemme som sangstemme (FORSLAG — integrationsopgave)

Brugerønske: **"Brug MIN egen stemme til at lave sangene."** Appen kan ikke
dette i dag. Forslaget er RVC (Retrieval-based Voice Conversion) via Applio
på brugerens Windows-PC — se research i `10-qol-og-research.md`.

- **Filer:** `backend/sweatcaster/song_stem_worker.py`, `song_audio.py`
  (passer til backendens eksisterende struktur).
- **Pipeline pr. sang:** ACE genererer sangen → eksisterende Demucs/
  BS-Roformer adskiller vokalen → RVC konverterer vokalen til brugerens
  stemme (RMVPE, index rate ~0,75) → mikses tilbage over instrumentalen.
- **Forudsætning (én gang):** brugeren optager ca. 10 min. ren sang/tale →
  personlig stemmemodel trænes på PC'en (.pth + .index).
- **Accept:** En færdig sang, hvor vokalen er konverteret med brugerens
  trænede model og mikset tilbage, kan afspilles i appen som et normalt job;
  flowet er valgfrit pr. sang og mærkes ærligt som efterbehandling.
- **Ærlige grænser:** kræver rent, tørt træningsmateriale; konvertering er
  efterbehandling, ikke generering; gamle klonede stemmer mangler stadig
  deres originaloptagelse. Den app-interne `reference.wav`-vej (bygget i
  denne runde) er den lette løsning; RVC er den ægte klon-løsning ovenpå.
