# 02 — Designanalyse: side for side mod de godkendte boards

Facit er det godkendte designsprog: **Dark** med blå→lilla glas og cyan som
accent. **Normal/Light bevares** som hidtil — runden har ikke fjernet eller
omdøbt de lyse temaer; de nye flader bruger paletten (`fadedPalette`), så de
følger det aktive tema i stedet for at hardkode Dark-farver.

Vurderingen er statisk (kode læst, ikke enhedsset). Skitserne, der nævnes,
ligger i leveringens `04-foer-efter/` og gennemgås i
`04-visuelle-sammenligninger.md`.

## Studieforsiden

- **Før:** Studiet åbnede direkte i editoren; der fandtes ingen reel forside
  med overblik. Funktionerne lå bag paneler i ét langt editorflow.
- **Nu:** Reel forside med sektionerne *Lav en sang* (Lav en sang ·
  Skriv sangtekst med AI · Remix · Tilføj instrumental), *Mine stemmer*,
  *Mine sange*, *Seneste* og *Igangværende*. Hver række genbruger et
  eksisterende flow — ingen parallelle flows er bygget.
- **Designsprog:** Billedknapper (`MusicPictureButton`) med illustrationer fra
  det eksisterende motivark, glas-paneler og paletfarver — i tråd med boardet.
- **Stadig afvigende:** Forsidens hero bruger kun illustrationer, aldrig
  bogstaver/controlelementer fra boardet (bevidst regel i koden:
  `SongStudioArtwork` beskærer kun illustrationer). Den endelige visuelle
  dom kræver en enhed — ikke verificeret på skærm.

## Lav en sang (simpel generering)

- **Før:** Ét Opret-flow, hvor knappen "Opret" havde 5 forskellige betydninger
  afhængigt af tilstand — brugeren kunne ikke se, hvad der ville ske.
- **Nu:** Idé-felt først; AI foreslår genre/stemning, som brugeren kan
  **redigere før generering** (bekræftelsesark); generering har præcis én
  knap: **"Generér sang"**. De 5 betydninger er delt i 9 entydige knapper.
- **Designsprog:** Følger skitsen for simpel generering; forslag vises som
  redigerbare felter, ikke som færdig tekst.

## Detaljer & avancerede valg

- **Nu:** Avanceret panel med BPM (stepper + slider, 40–240), toneart
  (picker: Ingen + C, G, D, A, E, F, Bb, Eb, Am, Em, Bm, Dm, Gm, Cm), taktart
  (Ingen + 4/4, 3/4, 6/8), antal versioner (1–4) og vokalstil (fritekst) —
  alle brugerens udtrykkelige ønsker, synlige og brugbare som bygget.
- **Ærlighed i designet:** Under vokalstilen står "Styrer prompten — ikke en
  motorindstilling", og en DisclosureGroup "Se prompten med metadata" viser
  præcis den tekst, motoren får. Der loves ingen seed/steps/kvalitet,
  fordi motorerne ikke understøtter dem.
- **Ærlighed ved stepperen:** På PC-ruten virker versioner reelt. På
  telefonruten vises (siden `028fe68`) captionen "Flere versioner gælder, når
  sangen laves på PC'en. På iPhone laves én sang ad gangen", når telefonruten
  er valgt og der er valgt flere versioner.

## Sangteksteditoren

- **Brugerbeslutning:** Skitsens **tætte udseende blev forkastet af brugeren**
  — kun udseendet. Funktionerne blev bygget i en luftigere form efter det
  generelle designsprog.
- **Nu:** Luftig linjeafstand, tegntæller, og **én diskret •••-menu** med
  afsnitsindsættelse ([Verse]/[Chorus]/[Bridge]/[Intro]/[Outro]), Fortryd
  (feltets egen undo) og "Ryd gemte sangtekster" med scope-tekst, der siger
  præcis, hvad der slettes. Alternativt omkvæd: generér → review-ark →
  "Brug teksten".
- **Stadig afvigende:** Ingen tidsstemplet versionsliste til tekster — den
  findes ikke i datamodellen og er ikke faked i UI (Codex-opgave, se `08`).

## Revisionschatten

- **Nu:** Handlingslabel vises **før** afsendelse: "Lokal rettelse · bas"
  eller "Ny generering" med konsekvens-tekst, der skelner mellem uændret
  tekst (indspillet vokal lægges over igen) og ændret tekst (ny genereret
  stemme synger). Sangteksten er reelt redigerbar i chatten. Afspilningsknappen
  er altid synlig — disabled med forklaringen "Kan først afspilles, når sangen
  er hentet til telefonen", i stedet for at forsvinde tavst.
- **Designsprog:** Samme panel-/knapsprog som resten af studiet; ingen nye
  visuelle mønstre indført.

## Mine sange

- **Nu:** Hver sang viser motor (`engineLabel` eller ærligt "Ukendt motor"
  for gamle job), dato, favorit, Duplikér (via `SongDraft.fromJob`),
  sangtekst og covers som palet-gradienter.
- **Stadig afvigende:** Covers er gradienter, ikke unik coverkunst pr. sang —
  en unik coverkunst-pipeline er en Codex-opgave (se `08`), ikke bygget her.

## Stemmestudiet

- **Nu:** Ægte trim (`WorkbenchAudio.excerpt`), ægte kvalitetsmåling
  (stilhed % / klip % med kodens egne tærskler), stemmebillede gemt som
  `image.jpg` ved siden af modellen, og slettedialog med fuldt scope
  (efter `e525add` nævner forsidens dialog også sangreference og
  stemmebillede). 30-sek.-låsen ved stemmeprøve er forklaret 3 steder.
- **Designsprog:** Genbruger studiets billedknapper; alle 12 genrer har nu
  billedknapper i genrevalget.

## Samlet dom

Designsproget (glas, blå→lilla, cyan, palet i stedet for hardkodede farver)
følges nu på alle berørte flader, og Normal/Light er bevaret. De resterende
afvigelser er ikke stilbrud, men manglende indhold: telefon-versionsløkke
(noten ved stepperen kom med i `028fe68`), unik coverkunst og
tekst-versionsliste — alle står som ærligt markerede opgaver, ikke som
tavse huller.
