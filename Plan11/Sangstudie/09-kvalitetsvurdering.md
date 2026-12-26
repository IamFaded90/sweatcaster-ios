# 09 — Kvalitetsvurdering

Scores er **statiske vurderinger 0–100**, begrundet ud fra fase 1's fund og
den leverede kode — ikke målinger fra en kørende app. "Før" er baseline,
"efter" er grenen `muse/sangstudie` efter `e525add`.

## Scores pr. side

| Side | Før | Efter | Begrundelse |
|---|---:|---:|---|
| Studieforside | 25 | 82 | Før fandtes ingen forside — studiet åbnede i editoren. Nu: reel forside med alle indgange, Seneste og Igangværende, i designsproget. Mangler til 95: enhedsverificeret udseende og notifikation ved færdige job. |
| Lav en sang (simpel) | 40 | 85 | Før: "Opret" med 5 betydninger. Nu: idé-felt, redigerbare AI-forslag før generering, præcis én "Generér sang"-knap. Mangler: tekst-AI-fallback, når lokal model ikke er klar. |
| Detaljer & avancerede valg | 30 | 81 | Før nåede valgene ikke motoren. Nu serialiseres de reelt til begge ruter med validering og gennemsigtighed ("Se prompten med metadata"), og versions-stepperen har en ærlig caption om telefon-begrænsningen (`028fe68`). De er dog prompt-metadata, ikke motorfelter, og telefon-versioner findes ikke som løkke — det trækker ned. |
| Sangteksteditor | 45 | 84 | Nu: luftig form (skitsens tætte udseende var forkastet), tegntæller, én •••-menu, persistent historik, alternativt omkvæd med review-ark. Mangler: tidsstemplet versionsliste; rimforslag er bevidst ikke bygget (ærlighed). |
| Revisionschat | 35 | 83 | Nu: label + konsekvens før afsendelse, reelt redigerbar tekst, ærlig vokal-adfærd, afspilningsknap med forklaring. Mangler: baggrundssikkerhed på telefonruten. |
| Mine sange | 42 | 81 | Nu: motor, dato, favorit, duplikér uden dobbelt-udvidelse, sangtekst. Mangler: unik coverkunst (gradienter i dag), motor på gamle job kan ikke genskabes ("Ukendt motor" er det ærlige svar). |
| Stemmestudie | 38 | 82 | Nu: ægte trim og kvalitetsmåling, stemmebillede, fuldt slettescope, stemme som sangstemme for nye stemmer. Mangler: gamle stemmer kan ikke få deres originaloptagelse tilbage; ægte stemmeklon kræver RVC (forslag). |

## Selvkritik — gennemgangens 10 punkter

Efter leveringen af `dbc6d45` blev runden gennemgået kritisk igen. Gennemgangen
fandt 10 punkter; de tre konkrete kodefejl blev rettet i `e525add`:

1. **BPM-interval i UI (30...300) matchede ikke valideringen (40–240)** —
   rettet til 40...240 i stepper og slider.
2. **`duplicateProject` brugte en håndlavet kopi**, der mistede
   `enhancePrompt=false` og ville dobbelt-udvide prompten ved regenerering —
   bruger nu `SongDraft.fromJob`.
3. **Forsidens stemme-slettedialog var ufuldstændig** — den nævner nu også
   sangreference og stemmebillede, som faktisk slettes.
4.–10. De øvrige punkter var bekræftelser af bevidste grænser og
afhængigheder (telefon-versioner, baggrundsstop, manglende notifikation,
prompt-metadata frem for motorfelter m.fl.), som er dokumenteret i `03` og
overdraget i `08` — ikke tavse fejl i den leverede kode.

### Bevidst ikke rettet (fra selvkritikken)

- **`createAction`-prioritet:** et designvalg; problemet vises stadig på
  Generér-stien. Ændring kræver en designbeslutning, ikke en fejlretning.
- **`suggestFromIdea` kopierer kun idé til `draft.prompt` i
  instrumental-grenen:** tekst-grenen går via bekræftelsesarket — et bevidst
  mønster, ikke en forglemmelse.
- **`SongStudioAPI`-trunkering ved 1.500 tegn:** dokumenteret design fra
  Del B (backendens egen grænse; metadatalinjen placeres, så udvidelsestekst
  rammes først).

## Ærlig afstand til 95/100

Ingen side er på 95, og det kan den ikke blive ved statisk gennemgang alene.
Det, der mangler, er konkret:

1. **Build + fysisk iPhone-test** af hele runden (scenarier i `07`) — uden
   det er alle "efter"-scores vurderinger, ikke observationer.
2. **Backend-parametre:** seed/steps/BPM som ægte felter i stedet for
   prompt-metadata (Codex, `08` pkt. 1).
3. **Telefon-versioner:** selve versionsløkken (den ærlige note ved stepperen
   kom med i `028fe68`) (`08` pkt. 9).
4. **Notifikation** ved færdig sang (`08` pkt. 4).
5. **Baggrundssikkerhed** for telefongenerering (`08` pkt. 3).
6. Mindre: unik coverkunst, tidsstemplet tekst-versionsliste, WanGP/Flash-
   ærlighed om fast 30 s.
