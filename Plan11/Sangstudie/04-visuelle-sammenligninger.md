# 04 — Visuelle sammenligninger: før (baseline-kode) og efter (skitser)

Før-beskrivelserne er skrevet ud fra baseline-koden i
`~/workspace/fadedai-plan11/App/` (tekst, ikke skærmbilleder). Efter-skitserne
ligger lokalt i leveringens `04-foer-efter/` og refereres her ved filnavn —
de uploades ikke med dokumentationen.

## 1. Studieforsiden

- **Før (kode):** Ingen forside. `SongStudioView` åbnede direkte i editoren
  med kladden og paneler; overblik over stemmer, sange og igangværende job
  krævede navigation ned i editorflowet.
- **Efter (skitse):**
  `media-generation-use-the-first-image-as-the-exa-0-afbea427-194c-4d85-a821-c97e8cfbd443.webp`
  — forsiden med Lav en sang · Tekst med AI · Remix · Instrumental ·
  Mine stemmer · Mine sange · Seneste · Igangværende, bygget som reel forside
  i koden med billedknapper og palet-glas.

## 2. Simpel generering

- **Før (kode):** Ét editorflow, hvor "Opret" skiftede betydning med
  tilstanden (5 betydninger), og AI-forslag ikke kunne redigeres, før de blev
  brugt.
- **Efter (skitse):**
  `media-generation-use-the-first-image-as-the-exa-0-9852f8b6-b21a-49ca-87f2-3b973dacffc4.webp`
  — idé-felt øverst, redigerbare AI-forslag (genre/stemning) i et
  bekræftelsesark, og præcis én genereringsknap: "Generér sang".

## 3. Sangteksteditoren — SKITSEN FORKASTET (kun udseendet)

- **Skitse:**
  `media-generation-use-the-first-image-as-the-exa-0-e170bc7c-da50-45ff-b2ad-a1db816bcca6.webp`
  — **forkastet af brugeren (kun udseendet):** skitsens tætte, kompakte
  udseende blev afvist. Det var ikke funktionerne, der blev afvist.
- **Bygget i stedet:** Editorens funktioner er bygget alligevel, i en
  luftigere form efter det generelle designsprog: luftig linjeafstand,
  tegntæller, én diskret •••-menu (afsnitsindsættelse, Fortryd, Ryd gemte
  sangtekster med scope-tekst), persistent teksthistorik og alternativt
  omkvæd via generér → review-ark → "Brug teksten".
- **Vigtigt:** Valgmulighederne i studiet (genre, stemning, BPM, toneart,
  taktart, versioner, vokalstil, stemmevalg) er brugerens udtrykkelige ønske
  og er ikke berørt af denne afvisning.

## 4. Mine sange

- **Før (kode):** Sangliste uden motorinformation, uden duplikér-handling og
  uden covers; favorit og sangtekst var ikke samlet pr. sang som nu.
- **Efter (skitse):**
  `media-generation-use-the-first-image-as-the-exa-0-c0f7cf90-d3b2-40ed-be6b-7b90658a1775.webp`
  — hver sang med motor + dato + favorit + duplikér + sangtekst og
  palet-gradient-covers. Gamle job viser ærligt "Ukendt motor".

## Forbehold

Sammenligningerne er kode-mod-skitse, ikke skærm-mod-skærm: intet i runden er
enhedstestet på en fysisk iPhone, så den endelige visuelle lighed med
skitserne er ikke verificeret på enhed (se `07-testlog.md`).
