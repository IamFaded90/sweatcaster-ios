# 10 — QoL og research

Mærkning: **[Bygget]** = i denne runde · **[Codex]** = opgave i `08` ·
**[Forslag]** = ikke besluttet, ikke bygget. Ingen nye pakkeafhængigheder er
tilføjet i denne runde.

## QoL-punkter (44)

1. **[Bygget]** Reel studieforside i stedet for direkte editor-åbning.
2. **[Bygget]** Præcis én genereringsknap: "Generér sang".
3. **[Bygget]** 9 entydige knapper i stedet for "Opret" med 5 betydninger.
4. **[Bygget]** Idé-felt med AI-forslag, der kan redigeres før generering.
5. **[Bygget]** Bekræftelsesark til tekstforslag i stedet for tavst indsæt.
6. **[Bygget]** BPM med både stepper og slider (40–240).
7. **[Bygget]** Toneart som picker med "Ingen toneart" som ægte fravalg.
8. **[Bygget]** Taktart som picker (4/4, 3/4, 6/8 eller ingen).
9. **[Bygget]** "Se prompten med metadata" — brugeren ser motorens tekst.
10. **[Bygget]** Versionsantal 1–4 på PC med ærlig delvis-besked.
11. **[Bygget]** Motor + dato vist på hver sang i Mine sange.
12. **[Bygget]** "Ukendt motor" på gamle job i stedet for gæt.
13. **[Bygget]** Duplikér projekt med ét tryk, uden dobbelt prompt-udvidelse.
14. **[Bygget]** Favorit direkte på sanglisten.
15. **[Bygget]** Palet-gradient-covers, så sange kan skelnes visuelt.
16. **[Bygget]** Tegntæller i sangteksteditoren.
17. **[Bygget]** Én diskret •••-menu i stedet for spredte tekstknapper.
18. **[Bygget]** Afsnitsindsættelse ([Verse]/[Chorus]/[Bridge]/[Intro]/[Outro]).
19. **[Bygget]** Fortryd i editoren via feltets egen undo.
20. **[Bygget]** Teksthistorik overlever genstart (UserDefaults).
21. **[Bygget]** "Ryd gemte sangtekster" med scope-tekst før sletning.
22. **[Bygget]** Alternativt omkvæd: generér → review-ark → "Brug teksten".
23. **[Bygget]** Revisionslabel før afsendelse: lokal rettelse vs ny generering.
24. **[Bygget]** Konsekvens-tekst om indspillet vokal, før man sender.
25. **[Bygget]** Afspilningsknap altid synlig med forklaring, når den er låst.
26. **[Bygget]** Baggrunds-advarsel under telefongenerering.
27. **[Bygget]** Klonet stemme kan vælges som sangstemme (nye stemmer).
28. **[Bygget]** Ærlig besked, når en gammel stemme mangler sin optagelse.
29. **[Bygget]** Ægte trim af stemmeprøver.
30. **[Bygget]** Kvalitetsmåling (stilhed %/klip %) på stemmeprøver.
31. **[Bygget]** Stemmebillede på klonede stemmer.
32. **[Bygget]** Slettedialoger nævner alt, der slettes (fuldt scope).
33. **[Bygget]** 30-sek.-låsen forklaret 3 steder.
34. **[Bygget]** Billedknapper på alle 12 genrer.
35. **[Codex]** Notifikation, når en sang er færdig (begge ruter).
36. **[Codex]** Baggrundssikker, genoptagelig telefongenerering.
37. **[Bygget]** Ærlig caption ved versions-stepperen på telefonruten
    (`028fe68`); selve telefon-versionsløkken er **[Codex]**.
38. **[Codex]** Tidsstemplet tekst-versionsliste med gendannelse.
39. **[Codex]** Unik coverkunst pr. sang.
40. **[Codex]** Fade in/out, MP3/AAC-eksport og forlængelse i Lydværkstedet.
41. **[Codex]** PC-stems som flade i studiet + YouTube-import direkte i studiet.
42. **[Codex]** Tekst-AI-fallback til PC/cloud + dansk tidskodet tekst.
43. **[Forslag]** RVC-konvertering til brugerens egen stemme (se research).
44. **[Forslag]** Rimhjælp, HVIS et reelt dansk rimdatasæt eller en
    verificerbar modelrute dukker op — ikke før (ærlighed, se `03`).

## Research

### ACE-Step 1.5 (eksisterende, begge ruter)

Telefon: Turbo som lokal Swift-port (10–180 s, da/en ud af 51 sprog, 8 faste
trin, WAV 48 kHz Q8, 9,7 GB model-download, seed tilfældig/ikke gemt).
PC: officiel async-API via backend-adapteren; hovedruten. Appens avancerede
valg når i dag motorerne som prompt-metadata; ægte felter er en Codex-opgave.

### ACE Music V1 Flash (eksisterende PC-profil)

audio.cpp med GGUF Q4-model; fast 30 s. Eksisterer som PC-profil ved siden af
WanGP-profilen ACE-Step 1.5 Turbo 2B (også fast 30 s, ignorerer sprog/længde).
Begge navngives nu ærligt via `SongEngineLabel.pcProfile`.

### Demucs / BS-Roformer (eksisterende)

Kun vokaladskillelse: grundlaget for bevaret vokal ved revision og for
remix — og den adskillelse, RVC-forslaget nedenfor genbruger. Ingen
generering.

### Chatterbox / Supertonic (eksisterende)

Repoets eksisterende stemme-/taleruter på enhedssiden (OfflineVoiceRuntime /
ClonedVoiceRuntime-landskabet). De er tale, ikke sangkonvertering, og ændres
ikke af denne runde; de er nævnt her, fordi de er de stemmeteknologier,
kodebasen allerede rummer ved siden af sangflowet.

### RVC / Applio (FORSLAG — appen kan ikke dette i dag)

Brugerønske: **"Brug MIN egen stemme til at lave sangene."**

- **Hvad:** RVC (Retrieval-based Voice Conversion) via **Applio**, MIT-licens,
  gratis, kører lokalt på brugerens Windows-PC, aktuel version **3.7.2**
  (dec 2026).
- **Metode (én gang):** brugeren optager ca. 10 min. ren sang/tale → personlig
  stemmemodel trænes på PC'en (.pth + .index).
- **Pr. sang:** ACE genererer → eksisterende Demucs/BS-Roformer adskiller
  vokalen → RVC konverterer vokalen til brugerens stemme (RMVPE, index rate
  ~0,75) → mikses tilbage over instrumentalen. Passer til backendens
  eksisterende struktur (`song_stem_worker.py`/`song_audio.py`).
- **Ærlige grænser:** kræver rent, tørt træningsmateriale; konvertering er
  efterbehandling, ikke generering; gamle klonede stemmer mangler stadig
  deres originaloptagelse.
- **Forhold til det byggede:** den app-interne `reference.wav`-vej er den
  lette løsning, der allerede er bygget (klangfarve-reference). RVC er den
  ægte klon-løsning ovenpå og står som konkret integrationsopgave i `08`
  pkt. 12.
</atem:invoke>
</atem:function_calls>