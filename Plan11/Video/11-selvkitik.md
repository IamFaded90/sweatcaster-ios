# 11 — Selvkitik

> Nedenfor: strukturen + dokumentationsholdets egne fund fra denne runde.
> Det endelige afsnit fra koordinatoren står nederst (tilføjet i selvkritik-committen).

## Struktur (besvaret i det endelige afsnit nederst)

1. Hvad lovede runden — og hvad blev reelt leveret?
2. Hvad er kun statisk kontrolleret, men fremstår som færdigt?
3. Hvor tog kortlægningen fejl eller var ufuldstændig?
4. Hvilke beslutninger blev truffet uden brugerens eksplicitte ja?
5. Hvad ville vi gøre anderledes i næste runde?

## Dokumentationsholdets egne fund

- **Kortlægningen er andenhånds.** Denne dokumentation bygger på fire holds
  kortlægning; kun stikprøver er efterprøvet i koden (bl.a. `prepareContinuation`,
  fortnite/finals-filteret, FastWan-kontrakten). Resten er overtaget som opgivet —
  fejl i kortlægningen vil derfor stå her som fakta. Det er en reel svaghed.
- **"Efter"-tallene i 09 er vurderinger, ikke målinger.** V1/V2's ændringer er
  statisk kontrollerede; kvalitetsløftet (47→54) kan ikke bekræftes uden
  enhedskørsel, og 07 dokumenterer ærligt, at 0 tests er kørt.
- **Skitserne er genererede billeder, ikke skærmbilleder.** De viser hensigten
  mod Dark-facit — ikke den byggede app. De må ikke forveksles med beviser.
- **Maskot-reglen kom sent.** Billedstudie-rundens hjørne-badge-skitser nåede at
  blive produceret, før brugerens afklaring (kun Dynamic Island) lukkede
  spørgsmålet; reglen er nu dokumenteret i 02 og 04, så fejlen ikke gentages.
- **Strukturelle problemer dokumenteres, men løses ikke her.** Annullering,
  storyboard og projektbibliotek er rundens største fund — og alle er sendt
  videre til Codex (08) i stedet for at blive løst. Dokumentation er ikke fremdrift i sig selv.

## Endeligt afsnit — koordinatorens selvkritik (denne runde)

Gennemgangen er lavet som tekst-diff, hunk for hunk, mod grenen `muse/video`
(base `07fbee5` → V1 `7abd629` → V2 `644fb08`). **Intet er kompileret eller
enhedstestet** — alle udsagn nedenfor er statisk kontrolleret kodelæsning.

### Fundet og rettet i selvkritik-committen

1. **Kamera-presets kunne slette brugerens egen tekst (V1-fejl, rettet).**
   `StudioCameraPreset.detected`/`removingCameraPhrases` matchede den nøgne
   kamerafrase overalt i prompten. Havde brugeren selv skrevet fx »camera
   smoothly follows the subject through the forest«, blev preset'en vist som
   valgt, og et tryk på en anden chip — eller på den valgte — slettede ordene
   midt i brugerens sætning (»through the forest« stod alene tilbage).
   Rettelse i `App/Model+Video.swift`: detection og fjernelse matcher nu KUN
   den selvstændige sætningsform, som `applying(to:)` selv skriver
   (stor begyndelse + punktum, afgrænset af mellemrum/start/slut). Brugerprosa
   røres ikke længere; apply → skift preset → fravælg er efterprøvet som
   eksakt round-trip i en tekstsimulation af logikken (stadig ikke kompileret).
   Tilbageværende, accepteret grænse: skriver brugeren selv en sætning, der er
   tegn-identisk med en preset-sætning, behandles den som preset — den ER da
   også en kamerasætning.
2. **Tre ShareLink-tekster løj stadig (rettet).** »Gem eller del video« stod
   på tre rene `ShareLink`-knapper uden nogen gem-handling:
   `App/PhoneVideoStudio.swift`, `App/PCVideoGenerationView.swift` og
   `App/LumiStudio.swift`. Alle tre er efterprøvet til kun at være ShareLink
   og er nu »Del video«. (Veo-knappen rettede V2 allerede.)

### Efterprøvet — i orden, ingen rettelse

3. **V1/V2-sameksistens (a).** V1's rapport sagde, at `VeoCloudVideo.swift`/
   `VideoJobViews.swift` var modificeret før dets start. På grenen er de to
   filer byte-identiske fra base til V1-committen — V1 rørte dem ikke — og
   V1's fire filer er byte-identiske fra V1 til HEAD, så V2 overskrev intet.
   Intet er tabt på grenen; uoverensstemmelsen lå i V1's lokale arbejdskopi.
4. **Notifikations-guards (c).** PC-job har kun tilstandene working/ready/
   failed, så `observeStudioCompletion`s terminal-gren kan ikke ramme et
   kørende job. Dobbelt-notifikation mellem klipspor og studiospor er
   udelukket i praksis: sporene bruger forskellige aktive-nøgler
   (server-adresse vs. `queueTargetID`), forskellige job-universer
   (kø-job vs. studio-video-modulet), fjernelse ved første terminale
   observation (`wasActive`), og `JobNotifications` har egen sendt-dedup pr.
   `kind:server:id`. Lumi/private notificerer aldrig: PC via
   `pcBotTools?.owner != VillageBot.lumiID`, iPhone fordi notifikationen kun
   sendes i `persistResult`-grenen, og private sessioner kører med
   `persistResult: false`.
5. **Seed-bagudkompatibilitet (d).** `ResultContext.seed` er `Int64?`;
   syntetiseret Codable dekoder en manglende nøgle som `nil`, så en gammel
   `last-result.json` uden seed læses fortsat. Seed vælges ét sted pr. forsøg
   og genbruges til motoren; UInt32-konverteringen til base-motoren er
   sikker, fordi værdien tegnes i UInt32-området.
6. **Favoritter (e).** `removeStaleEntries()` kaldes ved hver
   `reloadSavedVideos()` og fjerner poster, hvis fil ikke findes; sletning
   af en video fjerner dens favorit eksplicit. Nøglen er den fulde sti,
   som er stabil for alle tre mapper.
7. **Gem i Fotos (f).** Succes-teksten returneres først efter
   `try await PHPhotoLibrary.performChanges` er gennemført; fejl giver
   ærlig fejltekst i en alert. Samme mønster som `OfflineStudioGallery`.

### Fundet — bevidst IKKE rettet her

8. **iPhone-sporet sender kun færdig-, ikke fejl-notifikation** (PC-sporet
   sender begge). Fejl vises i visningen, men en fejl-notifikation kræver
   aktiv-sporing som på PC — ny funktionalitet, ikke en smårettelse, så den
   hører til Codex-sporet (08) i stedet for selvkritik-trinnet.
9. **Sletning af en Veo-video fra »Gemte videoer« efterlader jobposten** i
   Veos `jobs.json` (`hasVideo` bliver falsk, posten består). Samme mønster
   som hidtil for telefon-output; en rettelse ændrer Veo-bibliotekets
   livscyklus og er derfor ikke taget med her.
10. **09-kvalitetsvurdering er ikke justeret.** Gennemgangen fandt én reel
    kodefejl (punkt 1), som er rettet i samme runde; »efter«-tallene var i
    forvejen konservative og statisk baserede, så der er ingen konkret grund
    til at flytte dem.

### Dokumentationsholdets tre kendte svagheder — gentaget, fordi de står ved magt

- **Andenhånds-kortlægning:** kun stikprøver er efterprøvet i koden; resten
  af 01–10 står på fire holds opgivelser (se også ovenfor).
- **Avatar-ikoner i forside-skitsen:** skitsen i 04 viser avatar-ikoner på
  videostudiets forside, som ikke svarer til den byggede forside — skitsen
  er hensigt, ikke dokumentation af det byggede.
- **Skitsetekster lover for meget opløsning:** skitserne nævner 4K/720p,
  men motorerne leverer reelt lavere (iPhone-resultatet viser selv
  512 × 320 / FastWan-dimensionerne). Teksterne i skitserne må ikke læses
  som specifikation.

### Strukturspørgsmålene, kort besvaret

1. Lovet vs. leveret: alle 8 punkter i 05 er leveret som kode på grenen;
   punkt 1 havde den skjulte fejl ovenfor, nu rettet.
2. Kun statisk kontrolleret: alt. Intet i runden er kompileret,
   enhedstestet eller kørt på enhed — 07-testloggens scenarier står stadig
   som den udestående verifikation.
3. Kortlægningens fejl: se svaghederne ovenfor; selve gennemsynet fandt
   ingen kortlægningsfejl i de efterprøvede V1/V2-filer.
4. Beslutninger uden eksplicit ja: ingen nye — selvkritik-rettelserne er
   inden for rundens mandat (smårettelser + ærlige tekster).
5. Næste runde: kamera-preset-logikken burde have haft en enhedstest fra
   start; streng-logik i prompts er præcis den slags, der fejler stille.
