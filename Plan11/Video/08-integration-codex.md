# 08 — Integrationsopgaver til Codex

Præcise opgaver med fil/symbol. Rækkefølge = foreslået prioritet.

> **Runde 05B-opdatering (2026-12-27):** Listen er reduceret til det, der
> **beviseligt** kræver motor/backend, med kodebegrundelse pr. punkt.
> Alt fra 05B er implementeret + statisk kontrolleret — intet er kompileret,
> enhedstestet eller testet på en fysisk iPhone. Punkter, 05B har bygget,
> er fjernet nedenfor og samlet under »Løst i Runde 05B«; ved delvist løste
> punkter står præcis, hvilken rest der er tilbage.

## Løst i Runde 05B — fjernet fra listen

- **Projektbibliotek-delen af gl. #7 (Ægte projektbibliotek)** — bygget:
  kilde-typede poster (`SavedVideoEntry`/`SavedVideoSource`), GamingClips
  som 4. kilde, duplikering pr. type og Fortsæt hvor metadata findes
  (se 05, Runde 05B pkt. 1). Tilbage står kun de to backend-rester i
  pkt. 9 og 12 nedenfor (PC-resultatliste + Lumi-resultater).
- **Storyboard-delen af gl. #2 (Storyboard)** — sessions-delen er bygget:
  Lumi-kæden (`videoChain`) med »Denne session«-strimmel og live-miniaturer
  (se 05, Runde 05B pkt. 2). Tilbage står kun vedvarende storyboard på
  tværs af sessioner — pkt. 7 nedenfor. Den oprindelige accept (3 scener
  genereret i rækkefølge og eksporteret som én montage via
  `prepareContinuation`-kædning i PC-studiet) er **ikke** bygget og er
  ikke medtaget som selvstændigt punkt, fordi den forudsætter samme
  backend-persistens som pkt. 7; den bør genformuleres sammen med pkt. 7,
  når liste-endpointet findes.
- **Lumi-continue-kalderen, gl. #3** — bygget: `lumiContinueVideo` +
  whitelist + »Forlæng videoen« på den private vej (se 05, Runde 05B
  pkt. 2). Tilbage står kun forlængelse af ikke-private klip — pkt. 8
  nedenfor.
- **Montage-overgange, del af gl. #5** — bygget: ægte crossfade med to
  spor, opacity- og lyd-ramps og D-regel, »Ingen« som standard
  (se 05, Runde 05B pkt. 4). Tilbage står kun split ved playhead —
  pkt. 2 nedenfor.
- **Editor-autosave, gl. #6** — bygget: chat-plan-autosave
  (`chatPlan` + debounce + gendannelse ved åbning) og ægte kladde-autosave
  i den manuelle editor via den nye pakke-callback
  `onEditingConfigurationChanged` + `draftSettings`/`draftUpdated` +
  stemmekopi, samt versionsliste med `savedAt`/`restoreRevision(at:)`
  (se 05, Runde 05B pkt. 3). Tilbage står kun musik-autosave i
  chat-planen — pkt. 13 nedenfor.

---

## 1. PC cancel-endpoint (uændret fra Runde 05)

- **Backend:** tilføj et cancel-endpoint til studio-video-tjenesten (ComfyUI-afbrydelse af kørende job).
- **App:** `App/PCVideoGenerationView.swift` — tilføj "Annuller"-knap, der kalder endpointet, og en "annulleret"-tilstand i statusvisningen.
- **Accept:** en kørende LTX/Wan-generering kan stoppes fra appen, og PC'en frigiver jobbet (verificeres i ComfyUI-køen).
- **Kodebegrundelse for, at det kræver backend:** Der findes intet
  cancel-endpoint at kalde fra appen i dag; 05B's kø/status-sektion kan
  derfor kun *læse* PC-status via kvittering + `api.studioVideo(receipt.wireID)`-poll
  hvert 4. sekund — den kan ikke afbryde jobbet. Uden endpoint er en
  klient-knap et løfte uden virkning.

## 2. Split ved playhead (rest af gl. #5 — stadig ikke bygget)

- `GamingClipEditor` (VideoEditorKit-host): tilføj split ved playhead på tidslinjen.
- **Accept:** et klip kan deles i to ved playhead og redigeres hver for sig.
- **Kodebegrundelse:** Montage-delen af gl. #5 er løst i 05B, men split er
  en anden operation: den kræver, at editorens tidslinje/segmentmodel kan
  dele ét klips konfiguration i to uafhængige klip med hver sin
  vedvarende identitet i `GamingClipStorage`. 05B's kladde-autosave gemmer
  én `VideoEditingConfiguration` pr. klip (`draftSettings`) — der findes
  ingen split-operation i hverken host eller pakke at bygge videre på
  uden en modelændring i motor/pakke.

## 3. Editor-transskription via lokal Whisper (uændret fra Runde 05)

- **Host:** VideoEditorKit via `GamingClipEditor` — aktivér transskription med den lokale whisper.cpp (allerede i træet) som provider i stedet for ingen provider.
- **Accept:** undertekster kan genereres, **vises som overlay** og redigeres i editoren (i dag kan Whisper-SRT fra `GamingAssistantClip`-flowet kun deles).
- **Kodebegrundelse:** Uændret i 05B — editoren har fortsat ingen
  transskriptions-provider koblet på; SRT-flowet uden for editoren kan
  ikke genbruges som overlay/redigering uden provider-integrationen.

## 4. Format-/opløsningsvalg i motorer/eksport (uændret fra Runde 05)

- Eksport: format (MP4 + evt. MOV) og opløsning som valg ved eksport, i stedet for fast MP4 (PC-klips 9:16-framing og editor-crop-presets bevares).
- Generering: eksponér seed/steps/CFG/opløsning som "Avanceret"-felter på PC studio-video og iPhone, hvor motoren understøtter dem (seed vises allerede på iPhone-resultat efter Runde 05).
- **Kodebegrundelse:** Valgene skal bæres gennem motorernes parametre og
  eksportpipelinen; et UI-valg alene ændrer intet output. Motorerne
  leverer i dag faste formater (iPhone 512×320, PC 848×480 — se 11), så
  både motor- og eksportleddet skal ændres, før valget kan loves i UI.

## 5. Dansk → engelsk prompt (uændret fra Runde 05)

- Videomotorerne er trænet på engelske prompts; tilføj valgfri automatisk oversættelse af danske prompts før afsendelse (vis altid den engelske tekst, der faktisk sendes).
- **Accept:** dansk prompt → engelsk prompt vises før generering og kan redigeres.
- **Kodebegrundelse:** Oversættelsen skal ske i afsendelsesvejen for alle
  motorer (iPhone, PC, Veo, Lumi) med den oversatte tekst synlig før kald;
  der findes ingen fælles prompt-pipeline i appen i dag at hænge den på
  uden et backend-/serviceled.

## 6. Designoprensning (uændret fra Runde 05)

- `PCVideoGenerationView`: erstat `MuseStudioBackground`/`MuseStudioButtonStyle` med Faded-systemet.
- Widget/Live Activity: erstat hårdkodet gradient med Faded-systemets farver.
- Maskot-regel (se 02): ingen maskot/badge på sider — maskotten bor kun i Dynamic Island.
- **Kodebegrundelse:** Uændret i 05B — 05B har bevidst kun tilføjet
  visninger i det eksisterende Faded-system (`FadedCard` m.m.) og ikke
  rørt de to fremmede stilsystemer ovenfor.

## 7. NY: Vedvarende Lumi-storyboard kræver backend-persistens + liste-endpoint (rest af gl. #2)

- **Backend:** persister Lumi-videokæden på PC'en og udstil et
  liste-endpoint over en sessions (eller brugers) færdige klip med prompt,
  rækkefølge og filreference, så storyboardet kan gendannes efter luk.
- **App:** lad `videoChain` i `LumiStudio`/`LumiStudioActions` indlæse fra
  endpointet i stedet for kun at blive bygget i sessionen.
- **Accept:** luk Lumi-studiet, genåbn — »Denne session« (eller en navngivet
  kæde) står der stadig med samme klip i samme rækkefølge.
- **Kodebegrundelse:** Lumi-jobs er **in-memory på PC'en og udløber 300 s
  efter færdiggørelse**; der findes intet liste-endpoint. På iPhone ligger
  kædens filer i scratch, som slettes ved sessionsluk
  (`discardStudioSession()` nulstiller `videoChain` og sletter
  scratch-mappen). Uden backend-persistens er der intet varigt at gendanne
  fra — 05B's storyboard er derfor bevidst kun i sessionen.

## 8. NY: Forlængelse af ikke-private klip kræver backend-ændring (rest af gl. #3)

- **Backend:** udvid `private-video-continue`-vejen (eller tilføj en
  tilsvarende vej), så også ikke-private/offentlige Lumi-klip kan
  forlænges, eller udstil entydigt, hvilke jobtyper der kan fortsættes.
- **App:** vis »Forlæng videoen« for de jobtyper, backend understøtter
  (i dag kun `videoOnly && videoResultID != nil` på den private vej).
- **Accept:** et ikke-privat Lumi-klip kan forlænges fra appen uden 404.
- **Kodebegrundelse:** **404 er bevist** for den ikke-private vej — det er
  derfor, 05B's sektion kun vises på den private vej, hvor
  `privateSession` bruges. Klienten kan ikke kalde sig ud af en
  backend-404; endepunktet skal ændres på PC'en først.

## 9. NY: PC studio-video resultatliste-API (rest af gl. #7)

- **Backend:** udstil en resultatliste over færdige PC studio-videoer
  (id, prompt, tidspunkt, filreference/download) pr. PC/target.
- **App:** flet listen ind i projektbiblioteket som PC-poster med
  Fortsæt/download, på linje med de øvrige kilder.
- **Accept:** en PC-video genereret tidligere (også fra en anden session)
  findes i biblioteket på iPhone uden at være hentet i samme session.
- **Kodebegrundelse:** Resultaterne findes **kun på PC'en**. Appen kender
  i dag kun den enkelte kvittering pr. `queueTarget`
  (`PCStudioVideoReceipt.Store().read(for:)`) + statuspoll på det ene
  `wireID` — der findes ingen liste at læse. 05B's bibliotek og kø-sektion
  bruger netop kvittering + poll, fordi mere ikke findes klientside.

## 10. NY: WanGP jobmodel/status

- **Backend/motor:** giv WanGP-kaldet et jobbegreb (job-id + statuspoll),
  eller dokumentér en statusvej, appen kan følge asynkront.
- **App:** kob WanGP på kø/status-sektionen og biblioteket på linje med
  de øvrige motorer, når jobmodellen findes.
- **Accept:** et kørende WanGP-job vises i kø/status med status og ender
  som post i biblioteket.
- **Kodebegrundelse:** WanGP kaldes i dag **synkront uden jobbegreb** —
  der er intet job-id at polle og ingen status at vise. 05B's kø-sektion
  læser kun kilder med delte stores/job-id'er (Phone, Veo, AssistantJobs,
  PC-kvittering, Lumi-id, Montage); WanGP har ingen af delene og er
  derfor bevidst udeladt (temp/synkron).

## 11. NY: Seed-genkørsel på iPhone kræver motorparameter

- **Motor:** eksponér seed som inputparameter til iPhone-motoren
  (FastWan-vejen), så et vist seed kan genbruges til en ny kørsel.
- **App:** tilføj »Kør igen med samme seed« på iPhone-resultater og i
  bibliotekets Fortsæt, når parameteren findes.
- **Accept:** samme prompt + samme seed giver et reproducerbart nyt
  forsøg fra appen.
- **Kodebegrundelse:** Runde 05 viser seed på resultatet (`resultSeed`),
  men seed er kun et *output* i dag — motoren tager det ikke som input.
  05B bygger bevidst ingen genkørsel-knap på et output-felt; knappen uden
  motorparameter ville være et UI-løfte uden virkning.

## 12. NY: Lumi-resultater i biblioteket kræver varigt Lumi-lager

- **Backend/lager:** giv Lumi-resultater et varigt lager (på PC'en med
  liste/download som i pkt. 9, eller en bevidst iPhone-kopi uden for
  scratch med livscyklusregler).
- **App:** flet Lumi-resultater ind i projektbiblioteket som kilde-typede
  poster, når lageret findes.
- **Accept:** et færdigt Lumi-klip findes i biblioteket efter sessionsluk.
- **Kodebegrundelse:** Lumi-resultater bor i dag i **scratch**, som
  slettes, når sessionen lukkes — det er samme livscyklus, der gør 05B's
  storyboard sessionsbundet (pkt. 7). Uden et varigt lager er der efter
  luk ingen fil at pege en bibliotekspost på; kun status indgår derfor i
  05B's kø-sektion (poll uden procent).

## 13. NY: Musik-autosave i chat-plan kræver identifikation af GamingAudioMix-valg

- **App/model:** gør musikvalget identificerbart og vedvarende som en del
  af den gemte chat-plan — dvs. afgør, hvordan et `GamingAudioMix`-valg
  (lydspor/mix) repræsenteres med en stabil identitet, der kan gemmes i
  og gendannes fra `GamingClip.chatPlan`.
- **Accept:** luk og genåbn »Ret i chat« på samme klip — både plan og
  musikvalg er bevaret.
- **Kodebegrundelse:** 05B autosaver kun selve `GamingEditPlan`
  (trim/slow/volumener/useMusic-flag) via det nye `chatPlan`-felt.
  Musikvalget er en **separat type** (`GamingSoundtrack`/`audio.mix`,
  `GamingAudioMix`) uden for `GamingEditPlan` og uden en gemt identitet
  at persisterere — flaget `useMusic` siger, *at* musik bruges, ikke
  *hvilken*. Før valget kan identificeres entydigt, kan det ikke gemmes
  ærligt.
