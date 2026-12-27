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

---

## Runde 05B — selvkritik over 05B-byggeriet (tilføjet 2026-12-27)

Gælder kun 05B-delen (projektbibliotek/kø, Lumi, editor, montage).
Udgangspunktet er det samme som for Runde 05 ovenfor, og det gentages,
fordi det er rundens vigtigste forbehold: **alt fra 05B er implementeret +
statisk kontrolleret — intet er kompileret, enhedstestet eller testet på
en fysisk iPhone.** De fire BYGGELOG.md i leveringen er kilden til
nedenstående; hvor en log selv markerer et punkt som ubekræftet, er det
ført videre her uden at blive blødgjort.

### a. Lumi `finishVideo`-filnavnsændringen — nødvendig adfærdsændring, fundet under byggeriet

`finishVideo` skrev før til det faste navn `"Lumi.mp4"`; den skriver nu
til `"Lumi-<jobid>.mp4"`. Ændringen var nødvendig: sessions-kæden
(`videoChain`) beholder én fil pr. klip, og med det faste navn ville et
senere — herunder et sammenføjet — resultat overskrive tidligere klips
filer, så alle miniaturer i »Denne session« ville vise samme klip.
Alligevel er det en **adfærdsændring, der først blev opdaget under
byggeriet**, ikke en del af den oprindelige plan for punktet: enhver kode
eller vane, der forudsætter det bogstavelige navn, brydes. I de læste
filer refererer ingen anden kode det bogstavelige navn — afspiller,
deling og sletning bruger `videoFile`-URL'en — men det er en statisk
påstand om de læste filer, ikke en enhedskørsel. Ændringen står derfor
åbent her og i 05, så den ikke opdages som en tavs bivirkning senere.

### b. VideoEditorKit-kontraktrettelsen — bevidst beslutning, ikke stiltiende overtrædelse, men en afhængighed

Ægte kladde-autosave krævede en ny udsendelse fra pakken, som pakkens
hidtidige kontrakt ikke rummede. Løsningen — den nye valgfrie callback
`onEditingConfigurationChanged` — er en **bevidst beslutning efter
brugerens ønske om autosave**, dokumenteret tre steder i selve pakken,
alle dateret 2026-12-27 med henvisning til Plan 11 Runde 05B:
`Dependencies/VideoEditorKit/README.md` (nyt underafsnit under
Save Behavior), `Dependencies/VideoEditorKit/AGENTS.md`
(Must Preserve-linjen om `onSaveStateChanged` udvidet med
FadedAI-undtagelsen) og `Dependencies/VideoEditorKit/FADEDAI-INTEGRATION.md`
(nyt afsnit i listen over lokale ændringer). Det er altså ikke en
stiltiende overtrædelse: `onSaveStateChanged` er fortsat fraværende og
bruges ikke nogen steder i Swift-kode, og `onSavedVideo` er fortsat den
eneste renderede gemning. Selv­kritikken er en anden: pakken er ikke
længere en ren upstream-kopi. **Codex skal kende afhængigheden** — en
fremtidig pakkeopdatering, der overskriver de tre dokumenter eller
`VideoEditorPublicTypes.swift`/`VideoEditorView.swift` uden at læse
beslutningsnoterne, fjerner autosave-callbacken og bryder hostens
kladde-autosave stille. Beslutningen er dokumenteret, men den er ikke
beskyttet af nogen test.

### c. `GamingMontage.shared` — viewets `onDisappear`-annullering virker nu på den delte instans

For at kø/status-sektionen kan læse montage-status, skiftede
`GamingMontageView` fra sin egen `@StateObject` til
`@ObservedObject … = GamingMontage.shared`. Viewet beholder sine
uændrede `onChange(scenePhase)`/`onDisappear { montage.cancel() }`-linjer.
Med den delte instans betyder det nu, at **lukning af montage-arket også
afbryder den delte eksport, som kø/status-visningen observerer**.
Adfærden er den samme som før — viewet annullerede altid sin eksport ved
luk — men virkningen er blevet synlig et andet sted i appen: en eksport,
brugeren følger i kø-visningen, kan forsvinde, fordi arket blev lukket.
Det er eksisterende view-adfærd på en ny, delt instans, aftalt som
beskrevet — men koordinatoren og Codex bør være opmærksomme på det ved
fletning og enhedstest, for det er præcis den slags kobling, der
overrasker i brug. Montage-motorlogikken selv er ikke ændret af punktet.

### d. To kompileringspunkter kan først bekræftes ved build

To steder er skrevet efter mønstre, der er efterprøvet statisk, men hvis
endelige accept kun compileren kan afgøre:

1. **`static let shared` som `@ObservedObject`-initialværdi på en
   `@MainActor`-klasse.** `GamingMontage` er
   `@MainActor final class … : ObservableObject` uden eksplicit init;
   `static let shared = GamingMontage()` bruges både som
   `@ObservedObject private var montage = GamingMontage.shared` i
   `GamingMontageView` og som læsekilde (`working`/`fraction`/`status`/
   `result`) i kø/status-sektionen. Isolations- og initialiseringsreglerne
   for den kombination kan først bekræftes ved build.
2. **`editor.$plan`-adgangen på `@Published private(set)`.**
   Chat-plan-autosave læser den projicerede publisher udefra
   (`editor.$plan.debounce(…)` i `GamingClipChat`), mens
   `GamingClipRevision.plan` er `@Published private(set)`. Læsningen er
   den foreskrevne vej, men kan først endeligt bekræftes ved kompilering.

Begge punkter er markeret i de respektive byggelogger. Indtil
koordinatorens build har kørt, er Editor-, Montage- og Kø/status-scorerne
i 09 lofter, ikke mål — det er indregnet i det samlede interval dér.

### e. Montage: nul-varighedsvinduer + ekstra `setVolume` ved vinduesslut

Crossfade-implementeringens lydside hviler på en konvention, der skal
læses som den workaround, den er: `transitionWindows` indeholder **ét
vindue pr. grænse i rækkefølge — også nul-varighedsvinduer ved hårde
klip (D = 0)** — udelukkende for at bevare lyd-pariteten, fordi
`GamingAudioComposer.apply` udleder det udgående/indgående spor af
grænseindekset (`grænse % 2`). Sprang listen et hårdt klip over, ville
alle efterfølgende ramps ramme det forkerte spor. Kun vinduer med
varighed > 0 får ramps. Dertil kommer den **ekstra
`setVolume(gameVolume, at: window.end)`** efter hver udgående ramp:
uden den ville næste klip på samme spor arve volumen 0, hvis dets egen
indgående grænse er et hårdt klip uden ind-ramp. Den sættes, mens sporet
er stumt, så intet hørbart bør ændres i selve overgangen — men i det
teoretiske tilfælde, hvor næste klip starter præcis ved `window.end` og
samtidig er indgående i en aktiv overgang, falder den sammen med den
indgående ramps starttidspunkt. Forventet effekt er ingen; **ikke
verificeret på enhed**. Konventionen gælder kun montage-crossfade-kaldet;
andre kald bruger standard `[]` og er uændrede.

### f. Scratch-forurening af `GamingClipsView` under byggeriet — procesfund

Den delte scratch-mappe under editor-byggeriet (`/tmp/05b`) indeholdt en
fremmed, igangværende redigering af `GamingClipsView.swift`
(montage-crossfade fra et andet holds rundearbejde — samme fil berøres
af både editor- og montage-delen). Den første leverede editor-kopi var
forurenet af den. Fejlen blev **opdaget før levering**: filen blev bygget
forfra udelukkende fra grenens version + 05B-ændringerne og
diff-verificeret (0 fremmede linjer), og de øvrige filer blev
diff-verificeret rene på samme måde; montage-holdets egen diff af samme
fil ligger tilsvarende kun inden for `GamingMontageView`-structen.
Fundet rettes altså i leveringen, men processen er svagheden: to hold,
der redigerer samme fil fra en delt scratch-mappe uden adskillelse, kan
blande hinandens halvfærdige arbejde ind i en levering, og kun den
efterfølgende diff fangede det. Næste runde bør hvert hold have sin egen
scratch-mappe, og fælles filer bør flettes af koordinatoren fra rene
hold-leveringer — ikke via en delt mappe.

### g. Den nye projektskitses »4K«-mærke er pynt — må ikke blive et UI-løfte

Dette er Runde 05-svagheden om skitsetekster, gentaget for 05B's nye
materiale, fordi den stadig står ved magt: den nye projektskitse bærer
et »4K«-mærke, som er **pynt i skitsen, ikke en specifikation**.
Motorerne leverer reelt 512×320 (iPhone/FastWan) og 848×480 (PC) —
samme størrelsesorden som Runde 05's iPhone-resultat selv viste.
Mærket må ikke vandre fra skitse til UI, indstillinger eller
markedsføring som et løfte om outputopløsning; format-/opløsningsvalg
er fortsat en åben Codex-opgave (08, pkt. 4), netop fordi motorerne
ikke leverer det i dag.

### h. Kortlægningens stikprøve-karakter fra Runde 05 gælder stadig

05B-dokumentationen (05, 08, 09 og dette dokument) bygger på de fire
holds byggelogger og de frisk læste filer, de henviser til — ikke på en
ny, fuldstændig gennemlæsning af hele videotræet. Som i Runde 05 er der
tale om **stikprøver og krydstjek af de berørte signaturer**, ikke en
total kortlægning: fejl eller udeladelser i byggeloggernes beskrivelser
vil stå her som fakta, og kode uden for de berørte filer er ikke
genkortlagt. Særligt gælder det påstande af typen »ingen anden kode
refererer X« (fx Lumi-filnavnet i pkt. a) — de dækker de læste filer,
ikke hele repoet. Det er den samme kendte svaghed som i Runde 05, og
den er ikke blevet mindre af, at 05B-runden var større.
