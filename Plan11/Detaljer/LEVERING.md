# Levering: Detalje-tjekkets rettelser + "Styr besked ind"

**Gren:** `muse/qol-ret` (fortsættelse af QoL-grenen, baseline-head før runden: `4235e85`)
**Status:** Kun statisk kontrol — intet er kompileret eller enhedstestet. Klammer/parenser er afbalancerede i alle ændrede filer; ingen opfundne API'er.

## Commits i denne runde

| Commit | Indhold |
|---|---|
| `ed4d447` | A: Danske rammer om rå fejltekster |
| `ced58e2` | B: Delt succes-haptik (C fandtes allerede) |
| `e85d18a` | D+E: Tomme sanglister som FadedEmptyState + VoiceOver-navn |
| `18de67c` | F: "Styr besked ind" i chatten (UI + kø) |

## A. Rå fejl → dansk ramme — RETTET

Steder, hvor ren `error.localizedDescription` blev vist uden dansk ramme, har nu en dansk hovedtekst foran og den tekniske detalje bagefter (samme mønster som resten af appen):

- `EntertainmentView.swift` (4): gem af post ("Posten kunne ikke gemmes."), fjern påmindelse, `change(_:)`-gem ("Ændringen kunne ikke gemmes."), `perform(_:)` ("Handlingen kunne ikke gennemføres.")
- `ArcadeView.swift` (2): filvælgerfejl ved spilimport ("Spilfilen kunne ikke vælges.") og læsefejl i `checkBeforeImport` ("Spilfilen kunne ikke læses.")
- `GamingClipsView.swift` (2): fotoimport ("Klippet kunne ikke importeres.") og filvælger ("Klippet kunne ikke vælges."). `saveFailure`-stederne er urørte: de vises allerede under den danske alert-titel "Kunne ikke gemme".
- `PhoneVideoStudio.swift` (3): VACE-prøvens nødløsning ("Videoprøven kunne ikke gennemføres."), VACE-modelimport ("VACE-modellen kunne ikke importeres."), opsætningsfejl ("Opsætningen kunne ikke gennemføres."). De to `localizedDescription`-returneringer i `promptProblem`/`startProblem` er urørte med vilje: de returnerer appens egne valideringsfejl (PhoneVideoPrompt), hvis tekster allerede er danske brugertekster.

## B. Succes-haptik — RETTET

- Ny delt hjælper `FadedHaptics.success()` i `App/UIFeedbackViews.swift` (samme fil som FadedToast/FadedSkeleton). Én `.success`-vibration via UINotificationFeedbackGenerator, styret af den eksisterende indstilling `AppStorageKeys.qolHaptics` (samme nøgle som billedstudiets `offlineSuccessHaptic` bruger; til som standard).
- Kaldsteder (få og sikre, alle @MainActor): sang færdig på iPhone-ruten (`PhoneSongStudio`, samme sted som JobNotifications registreres), sang færdig på PC-ruten (`SongStudioSession.recordSongCompletions`), musik-download færdig (`MusicLibrary.download`), titel tilføjet til se-listen (`EntertainmentView`, efter vellykket `add(...)`).

## C. Notifikation ved færdig sang — FANDTES ALLEREDE (gennemgangsfejl, intet bygget)

Detalje-tjekket konkluderede "ingen systemnotifikation fundet", fordi det ledte efter `UNMutableNotificationContent` i sangfilerne. I virkeligheden findes den delte tjeneste **`JobNotifications`**, som sender ægte UNUserNotificationCenter-notifikationer med tilladelsesflow, dedupe pr. (type, server, job) og pr.-type-indstillinger (`AppStorageKeys.notificationsEnabled(kind)`), dækket af `Tests/JobNotificationsTests.swift`. Den kaldes ved sangfærdiggørelse på begge ruter: `PhoneSongStudio.swift` (iPhone), `SongStudioSession.swift` + `SongStudioAPI.swift` (PC). Ingen ændring nødvendig.

## D. Sangstudiets tomme lister — RETTET

`SongStudioView`: caption-teksterne ved "Seneste" (ingen færdige sange) og "Igangværende" (ingen sange i gang) er erstattet af `FadedEmptyState` (samme komponent som Arkade/galleri) med ikon og kort vejledende tekst.

## E. Tilgængelighed — DELVIST RETTET, RESTEN SPRUNGET OVER MED GRUND

- Rettet: `VideoStudioView.framingChoice` har fået eksplicit `.accessibilityLabel(title)`, så VoiceOver-navnet er entydigt.
- Sprunget over: I `PhoneVideoStudio.swift` og `VideoStudioView.swift` bærer stort set alle knapper teksttitler og er dermed VoiceOver-læselige uden eksplicit label — detalje-tjekkets labeloptælling undervurderede det. Der blev ikke fundet rene ikon-knapper uden titel i de to filer.
- Sprunget over: ReduceMotion i ArcadeView/GamingClipsView/LumiStudio — de tre filer indeholder **ingen** egne animationer (0 hits på withAnimation/.animation/repeatForever/PhaseAnimator/TimelineView). Animationerne kommer fra det delte tema, som allerede læser `accessibilityReduceMotion`. Ingen konkret animation at gøre rolig = ingen ændring.

## F. "Styr besked ind" — BYGGET (UI + kø). Ægte indsprøjtning = Codex-spec nedenfor

**Verificeret udgangspunkt:** Skrivefeltet i chatten var *ikke* låst under generering — man kunne allerede skrive. Det, der manglede, var en vej til at sende uden at stoppe svaret: den runde knap skifter til Stop under generering.

**Bygget (kun chat-UI-laget, `ChatView.swift` + `ChatComposer.swift`):**

- `@State var steeredMessage: String?` i ChatView.
- Mens et svar kører (`task != nil`) og der står tekst, vises en **"Styr besked ind"**-knap (`chat.steer`, ikon `tray.and.arrow.up.fill`) ved siden af stopknappen. Tryk flytter kladden til venteposition og rydder feltet, så man kan skrive videre. Venter der allerede en besked, lægges den nye til under den — intet går tabt. Vedhæftninger i skrivefeltet bliver stående og følger med ved afsendelsen, som ved et almindeligt send.
- Den ventende besked vises som **chip over skrivefeltet** ("Styres ind, når svaret er færdigt" + teksten, maks. 2 linjer) med **fjern-knap** og **"Styr ind nu"**-knap.
- **Auto-send:** En `.onChange(of: task != nil)`-vagt i `ChatView.observeChatEvents` kalder `sendSteeredMessageIfReady()`, som flytter den ventende besked i kladden og bruger den almindelige `send()`. Afsendelsen sker først, når den kørende sti *selv* har ryddet `task` — der startes aldrig en ny afsendelse oven i den gamle (det er derfor, "Styr ind nu" ikke kalder send() direkte).
- **"Styr ind nu":** Bruger den eksisterende stopvej — samme to kald som stopknappen (`PhoneAgentCoordinator.shared.stop(activePhoneTaskID)` + `stop()`) — hvorefter vagten sender den ventende besked, så snart `task` er ryddet.
- `ChatTransport`/`PhoneAgentLoop`-logik er **ikke** rørt.

### Spec til Codex: ægte indsprøjtning midt i en kørende generering

Mål: en styret besked skal kunne nå den *igangværende* løkke, så svaret kan skifte retning uden at blive stoppet.

1. **Krog i den generiske løkke:** `AssistantToolLoop.run(...)` i `App/AssistantToolLoop.swift`. Løkken (`rounds: while true`) har `try Task.checkCancellation()` øverst i hver runde og før hvert værktøjskald. Tilføj en valgfri lukning i samme stil som de øvrige (`first`/`parse`/`resolve`/`followUp`), fx `steering: () -> String?`. Tjek den øverst i hver runde, lige efter `checkCancellation()`: returnerer den en tekst, afsluttes den aktuelle svartekst pænt, og den styrede besked lægges som nyt bruger-input til næste `followUp(...)`-kald i *samme* løkke og historik — løkken returnerer ikke.
2. **Kalder:** `PhoneAgentCoordinator.respond(...)`/`start(...)` i `App/PhoneAgentCoordinator.swift` ejer iPhone-løkkens liv og skal forsyne steering-lukningen.
3. **Delt indbakke:** En lille `@MainActor`-tjeneste (fx `ChatSteeringInbox`) nøglet på (ejer, session). ChatView skriver til den fra `steerInDraft()` i stedet for den lokale `@State`, og løkken tømmer den ved checkpointet. UI-delen fra denne gren (knap, chip, vagt) kan genbruges uændret; kun lagring og afsendelsesvej skifter. Når krogen findes, kan chippens tekst skifte til "Styres ind i det kørende svar", og "Styr ind nu" kan opgraderes fra stop+send til ægte indsprøjtning.
4. **PC/cloud-vejen:** `ChatTransport.send(via:replacing:)` i `App/ChatTransport.swift` streamer PC/cloud-svar uden om AssistantToolLoop. Her er det naturlige checkpoint mellem afsluttede svarafsnit i transportens modtageløkke — samme indbakke, tjek ved hvert afsluttet afsnit.
5. **Sikkerhedsregler (følg løkkens egne):** En styret besked må aldrig få et allerede udført eller usikkert netværkskald gentaget (jf. repair-reglerne i `AssistantToolLoop.run`); den må ikke videresende private data til en ny tjeneste; brugerens Stop vinder altid over styring; dedupe pr. besked-id, så samme besked ikke indsprøjtes to gange ved genoptagelse af en opgave.

## Ærlige forbehold

- Alt er kun statisk kontrolleret (afbalancerede klammer/parenser, eksisterende mønstre genbrugt). Intet build, ingen enhedstest, ingen enhedstest på telefon.
- L03 på PC'en er 35 filer foran grenen; ingen af de ændrede filer viste konflikttegn mod det, gennemgangen så i L03, men Codex bør vente de sædvanlige flettekonflikter ved integration, især i chatfilerne.
- `FadedHaptics` respekterer kun QoL-haptikindstillingen — ikke billedstudiets ekstra sessionslås (`studioPhase == .active`), som er studiespecifik.
- Den styrede besked er ren UI-tilstand: skifter brugeren tråd/bot, mens et svar kører, er skiftet i forvejen spærret af `guard task == nil`; efter svarslut sender vagten med det samme. Lukkes chatvisningen, mens en besked venter, bortfalder den (samme som en usendt kladde før; kladdelagring pr. tråd er urørt).
