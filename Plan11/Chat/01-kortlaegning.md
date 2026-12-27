# Plan 11 · Chat — 01 Kortlægning (01a + 01b + 01c + 01d samlet)

# 01a — Kortlægning af chatfladerne i FadedAI (Plan 11, Chat-runde, Fase 1)

**Type:** Kun analyse. Ingen kode ændret, intet bygget, intet testet på enhed.
**Metode:** Statisk læsning af baseline i `~/workspace/fadedai-plan11/` som tekst + `grep` på kaldere på tværs af `App/` og `Dependencies/`. Hver påstand har fil + symbol/linje. Hvor der står "død kode", er der søgt efter kaldere i hele `App/` + `EngineLab/`.
**Vigtig forbehold:** Næsten al godkendt chat-retning er implementeret **kun under betingelsen `palette.theme == .faded`**. Andre temaer (`day`/`normal`/mørk-ikke-faded-grenen) har en anden, ældre opbygning. Det går igen i næsten alle punkter nedenfor.

---

## 0. Overblik — de flader der findes

| Flade | Fil | Rolle |
|---|---|---|
| Hovedchat | `App/ChatView.swift` (1.126 linjer) + `ChatComposer/ChatControls/ChatComponents/ChatMessageRow/ChatSidebarView/ChatHubPresentation/ChatTransport/ChatUtilitySheets/ChatModelRouting` | Den rigtige chatforside: transskription, composer, historik, modelvalg |
| Per-bot-chat | `App/AgentPhoneChat.swift` (840 linjer) | Separat samtaleflade pr. bot, egen composer/journal — se §4.3 |
| Privat/Lumi-chat | `App/OfflineStudioChat.swift` (967 linjer) | Separat privat chat, egen composer — se §4.3 |
| Special-chats | `App/SongRevisionChat.swift`, `App/GamingClipChat.swift`, `App/AssistantArtifactChat.swift` | Små chats inde i studier |
| Delt tekst-motor | `Dependencies/FadedChatUI/` (kun 3 Swift-filer) | Markdown/streaming + foto-zoom — se §4.2 |

---

## 1. Chatforside og composer — efterprøvning af godkendt retning 2026-12-26

### 1a. Segmenteret kildevælger iPhone/PC/Cloud, fastlåst øverst, frosted blur, indhold scroller under

**Status: BYGGET i faded-tema — AFVIGER i andre temaer. Alvor: MELLEM.**

- Vælgeren findes: `ChatControls.swift:45` `sourcePicker` — `ForEach(ChatComputeLocation.allCases)` over `ChatModelRouting.swift:3-6` (`phone="iPhone"`, `pc="PC"`, `cloud="Cloud"`), hver knap kalder `changeLocation()` (`ChatControls.swift:196`). Valgt segment i faded får blå→cyan-gradient-kapsel (`ChatControls.swift:82-89`), PC får grøn prik når `pcReadyForText`.
- Fastlåst + scroll-under er bygget **kun i faded**: `ChatView.swift:546` `chatColumn` lægger `sourcePicker` i `.safeAreaInset(edge: .top)` på `transcriptScroll` (`ChatView.swift:580-599`), maks. bredde 342, baggrund `Rectangle().fill(.thinMaterial)` + cyan-tint + gradient-maske der fader ud nedad — beskeder scroller altså under et frosted lag. Kommentaren i koden siger det direkte: *"let messages scroll behind the fixed glass"*.
- **Afvigelse:** I ikke-faded temaer lægges samme `sourcePicker` i stedet som fast række i kolonnen **over** transskriptionen (`ChatView.swift`, `chatColumn`: `if !demo && !agentMode && palette.theme != .faded { sourcePicker … }`) — ingen inset, intet scroll-under.
- Overskriften over den får også kun blur i faded: `chatHeading` får `.background { Rectangle().fill(.ultraThinMaterial) }` kun ved `palette.theme == .faded && !agentMode && !demo` (`ChatView.swift`, i `chatColumn`).

### 1b. Modelchip i composer der åbner eksisterende modelvælger

**Status: BYGGET. Alvor: LAV (én særbetingelse).**

- `ChatComposer.swift:111`: `chatModelSelectionButton.modifier(ChatModelPill())` står først i composerens øverste række.
- Knappen er `ChatModelRouting.swift:93` `chatModelSelectionButton` → `PCModelsView.swift:366` `ChatModelSelectionButton`, som åbner ét sheet (`selectionSheet`) med: aktuel model, "Auto"-valg, søgning, modeller for den valgte lokation, svarniveau og setup-genveje til iPhone/PC/Cloud (`PCModelsView.swift:433-476`). Valg går via `chooseChatModel()` (`ChatControls.swift:212`) ind i `ChatRouteChoice.select` (`ChatModelRouting.swift:38-47`). Det **er** den eksisterende vælger — ingen ny parallel vælger i chatten.
- Særbetingelse: Hele rækken (modelchip + dybde + måler) skjules, mens chatindstillinger-sheetet er åbent: `if !demo && !showChatSettings` (`ChatComposer.swift:109`). Samme knap genbruges til gengæld inde i indstillinger (`ChatUtilitySheets.swift:310`).

### 1c. ÉN dybdechip Øko/Auto/Dyb — ikke tre knapper

**Status: BYGGET i composer i faded-tema — men DUBLERET to andre steder med 6 niveauer. Alvor: MELLEM.**

- I faded-composeren: `ChatComposer.swift:670` `ChatResponseDepthButton` med `compactChoice: palette.theme == .faded` (`ChatComposer.swift:113`). `levels` er da præcis `[.quick, .automatic, .deep]` og `.quick` omdøbes til "Øko" (`ChatComposer.swift:673-676`). Det er én Menu-chip, ikke tre knapper. Underliggende enum er `PhoneModelInference.swift:9` `ChatEffort` med 6 tilfælde (`quick, simple, automatic, thorough, deep, maximum`).
- **Dublet 1:** Samme knap uden `compactChoice` findes i "Flere chatværktøjer"-panelet (`ChatComposer.swift:298`, i `additionalComposerControls`) — der vises **alle 6** med titlerne Kort/Enkel/Auto/Grundig/Dyb/Ultra (`PhoneModelInference.swift:17-19`).
- **Dublet 2:** Modelvælger-sheetet har sit eget `effortPicker` (segmenteret, alle 6) i `PCModelsView.swift:520-527`. Brugeren kan altså stille samme indstilling (`chatEffort`, `ChatView.swift:195`) tre steder, med to forskellige navnesæt (Øko vs. Kort).

### 1d. Ægte målt tok/s + kontekstring i %

**Status: DELVIST BYGGET — kun iPhone + kun GGUF + kun faded. Alvor: MELLEM.**

- `ChatComposer.swift:115-121`: Kun ved `palette.theme == .faded`, kun ved `effectiveReplySource == .phone`, og kun hvis der findes en prøve, vises `ChatSampleMeter`.
- Prøven er ægte målt, ikke opfundet: `GGUFPhoneRuntime.swift:498-515` `Profile` (`tokensPerSecond`, `contextTokens`, `usedTokens`, `measuredAt`) gemmes efter en kørsel (sat i `GGUFPhoneRuntime.swift:948-953`) og læses med `lastProfile(for:)` fra UserDefaults. Ingen prøve → ingen måler (ingen falsk "0").
- Visning: `ChatComposer.swift:633` `ChatSampleMeter` — `bolt.fill` + "X tok/s" (0-1 decimal) og en 31×31-ring med `usedTokens/contextTokens` som brøk + procenttal i midten. Tryk åbner alert med måletidspunkt, hastighed og "brugt af input og svar: N af M tokens".
- **Mangler/afvigelser:**
  - Ingen måler for PC- eller Cloud-svar, og ingen måler i andre temaer end faded.
  - Kun GGUF-stien skriver `Profile`. Andre telefon-runtimes i træet (`QwenPhoneRuntime.swift`, `DolphinPhoneRuntime.swift`) fodrer ikke denne måler — modellen kan altså køre på iPhone uden at måleren nogensinde vises.
  - Ringen viser kun %; absolut kontekst (N af M) ses først i alerten efter tryk.

### 1e. Chevron fjernet ved "Chat"-titel

**Status: BYGGET i faded (ikke-agent) — BEVARET i andre temaer/agenttilstand. Alvor: LAV.**

- `ChatHubPresentation.swift:218` `conversationAgentTitle`: chevron vises kun ved `if !demo && (palette.theme != .faded || agentMode)` (`ChatHubPresentation.swift:231`). I faded-chat er den væk, som godkendt.
- Til gengæld tvinges titlen i mørk/faded til ordet "Chat" med botnavn/Young YN som undertitel (`ChatHubPresentation.swift:229-241`) — titlen er stadig en knap til AI-vælgeren (`showConversationAgents`), bare uden pil.
- Andre chevrons er bevidst beholdt andre steder: dybdechippens `chevron.up.chevron.down` (`ChatComposer.swift:701`), modelchippens `chevron.down` (`PCModelsView.swift:426`), agentvælger i agenttilstand (`ChatHubPresentation.swift:198`).

### 1f. Resten af forsiden (fund ud over de fem punkter)

- **Velkomst:** `ChatComponents.swift:505` `chatWelcome` — "Hvad skal vi finde på?" + to genveje ("Lav en sang" → `SongStudioView`-sheet, "Find en film" → `openDestination(.film)`) + ét forslagschip + en "Flere forslag"-menu. Forslag forsvinder, så snart der er kladde/bilag.
- **Statusboble:** `ChatView.swift` `chatStatusBubble` — "Arbejder…/Dikterer…/Færdig (6 sek.)/Klar" via `FadedStatusBubble`, bevidst holdt uden for tastatur-porten. Faded-temaets "Klar"-boble vises kun, når tastaturet er lukket.
- **Overskriften er tung:** `chatHeading` (`ChatView.swift`, efter linje 978 delvist læst) indeholder sidemenu-knap, ny-chat, chatmenu (indstillinger, forbindelser, kontekst, AI/håndfri, hukommelses-pause pr. tråd, Ryd chat), fastgjort telefonresultat (`PinnedPhoneResult`), "Kladde gemt"-tekst og udbakke-knap. Det er meget i én række/zone — **alvor: LAV-MELLEM** ift. brugerens ønske om ro.
- **Agenttilstand i samme view:** Overskriftens segmented `Chat/Agenter` (`ChatView.swift:454-460`) skifter hele fladen til `BotComputerView` (`ChatHubPresentation.swift:186` `chatAgentWorkspace`). ChatView er dermed både chat og agent-arbejdsrum.
- **Udbakke til PC** er en fuld flade i transskriptionen: `ChatControls.swift` `outboxPanel`/`outboxRow` med stadierne Kræver gennemgang/Venter/Sender, "Send igen" med dobbelt-udførelses-advarsel og slet fra udbakke.

---

## 2. Nye samtaler, historik, søgning, organisering

**Fil:** `ChatSidebarView.swift` (564 linjer) + `ChatFollowState.swift:27-85` (shelf-model) + `ChatComponents.swift` `ChatArchive`/`SavedAgentSession`.

### Bygget

- **Ny samtale:** `ChatSidebarView.swift:387` `newConversation()` → `switchConversation(to:)` med tom `SavedAgentSession`. Knapper fire steder: sidemenu-header (`ChatSidebarView.swift:128` "Ny samtale"), overskriftens `+` (`ChatView.swift` i `chatHeading`), chatmenuen, og udefra via `newConversationRequest` fra Hjem (`ChatView.swift` `consumeEntryRequests`). Skift checkpoint'er den gamle samtale først (`checkpointConversation`, `ChatSidebarView.swift:444`) — intet mistes ved skift.
- **Historikliste:** `historySessions` (`ChatSidebarView.swift:362`) = aktuel samtale øverst + `ChatArchive.sessions()`. Rækker viser første besked som titel, dato, favorit-stjerne, "Samtalegren"-mærke og live opgavestatus (`ChatShelfTaskStatus`).
- **Gruppering:** `grouped()` (`ChatSidebarView.swift:28`) + `ChatShelfSummary.group` (`ChatFollowState.swift:73-80`): **Fastgjort → Favoritter → I dag → Seneste uge → Ældre**. "Favorit"-gruppen udløses, hvis **ét** svar i samtalen er favorit (`ChatFollowState.swift:60-70` `scan`).
- **Søgning — reel indholdssøgning:** `ChatSidebarView.swift:139` `searchField` + `.task(id:)` med 150 ms debounce og detached søgning i `ChatHistoryMatch.find` (`ChatComponents.swift`, i `ChatTurn`-filafsnittet): søger i både prompt og svar, ejer-scopet (kun valgte AI's beskeder), rangeret eksakt>dato, med uddrag. Resultater hopper til beskeden (`select(session, turnID)` → `jumpToHistoryMessage`). Hertil "Hop til en besked"-indeks over aktuel samtale (`ChatSidebarView.swift:185` `messageIndex`). Søgetekst begrænses af `FadedSearchIndex.boundedQuery`.
- **Organisering der findes:** Fastgør (pin), Arkivér (egen segmented-fane Samtaler/Arkiv), Bogmærke pr. besked ("Læs videre herfra") — alt i `sessionMenu` (`ChatSidebarView.swift:288`) og gemt som metadata i UserDefaults-nøglen `faded.chat.shelf.v1` (`ChatSidebarView.swift:334-360`, `changeShelfMark`). Arkivering er et **mærke**, ikke en flytning — `ChatFollowState.swift:25-26` siger det selv: *"Metadata only. ChatArchive remains the sole owner"*.
- **Favoritter på svarniveau:** Stjerne i svarmenuen (`toggleFavorite`, `ChatMessageRow.swift:808`) + filteret "Vis kun favoritter" i chatindstillinger (`ChatUtilitySheets.swift:333`) + tom-tilstand med genvej tilbage.

### Mangler — med bevis for fravær

- **KRITISK: Ingen sletning af en enkelt samtale.** `sessionMenu` (`ChatSidebarView.swift:288-311`) indeholder kun bogmærke/pin/arkivér. `grep "Slet|delete|remove"` i `ChatSidebarView.swift` rammer kun shelf-nøglen og `clearCurrentChat`. Eneste slettevej er "Ryd chat" i chatmenuen (`clearCurrentChat`, `ChatSidebarView.swift:392`), som tømmer den **åbne** samtale. Det strider mod repoets egen regel i `AGENTS.md` + `docs/DELETION-UX.md` (alt vedvarende indhold skal kunne slettes ved emnet). Man kan heller ikke swipe-slette i listen (ingen `swipeActions` i `ChatSidebarView.swift`).
- **MELLEM: Ingen omdøbning/titelredigering.** Titel er altid `session.turns.first?.prompt ?? "Kladde uden titel"` (`ChatSidebarView.swift:255`). `grep -i "omdøb|rename"` i `App/Chat*.swift` = 0 hits.
- **MELLEM: Ingen mapper/kategorier/tags på samtaler.** `grep -i "folder|mappe|kategori"` i `App/Chat*.swift` giver kun uvedkommende hits (PC-uddrag, `.tag()` i pickere). Eneste akser er tid + pin + arkiv + favorit-afledt gruppe.
- **LAV: Favorit er ikke en samtale-handling.** Man kan ikke favorit-markere en samtale direkte i listen — gruppen opstår kun som bivirkning af et favorit-svar.
- **LAV: Søgning er kun hos den valgte AI.** Bevidst design ("Søg hos den valgte AI", `ChatSidebarView.swift:146`), men der findes ingen tværgående samtalesøgning i chatfladen.

---

## 3. Svarhandlinger

**Fil:** `ChatMessageRow.swift` — `replyActions` (L654), `quickTurnActions` (L682), kontekstmenu + swipe i `transcriptRow`, samt `ChatTransport.swift:53` `ChatHandoff.branch`.

### Findes (bygget)

| Handling | Bevis |
|---|---|
| Kopiér svar / kopiér besked | `replyActions`: "Kopiér svar" → `copyText()` (kun lokalt pasteboard, `UIPasteboard…localOnly`); `quickTurnActions`: "Kopiér besked" + "Kopiér svar"; swipe-venstre = Kopiér |
| Del svar | `ShareLink(item: turn.reply)` "Del svar" i `quickTurnActions`; hele samtalen kan eksporteres via ShareLink i indstillinger (`ChatUtilitySheets.swift:334`, `conversationText` i `ChatComponents.swift`) |
| Oplæsning | `replyActions`: Læs op/Stop via `speak()`/`SpeechBox` + PC-stemmer (`ChatComposer.swift` `voiceControls`) |
| Favorit + feedback | Favorit-stjerne, "Godt/Dårligt svar" (`setFeedback`, L823) — feedback fodrer ovenikøbet specialist-læring (`PhoneSpecialistRouter.record/retract`) |
| Bogmærke | "Læs videre herfra" (`toggleReadingMarker`) |
| Svar med citat | "Svar med citat" → `quoteReply()` (maks. 650 tegn, destinationsbundet) |
| Gem som note | "Gem uddrag som note" → `saveReplyNote()` (maks. 600 tegn) |
| Lav agentopgave af svar | `agentTaskDraft` → `agentHandoff` i `ChatUtilitySheets.swift` (vælg modtager, bekræft deling, kun tekst) |
| Slet besked | Kontekstmenu + svarmenu: `deleteTurn` (L814) med 5-sekunders Fortryd-bjælke (`undoBar`/`expireUndo` i `ChatComponents.swift`) |
| Forgrening (branch) | **Findes reelt:** "Ny gren herfra" / "Ny gren" (swipe-højre) → `branch(from:)` (L607) → `ChatHandoff.branch` (`ChatTransport.swift:53`): kopierer op til valgte tur, kun færdige tekstsvar, ejer-scopet, maks. 20 ture/80.000 tegn, markeret med `branchSource`; filer/opgaver/billeder bliver i originalen (besked til brugeren siger det). Grene vises med "Samtalegren"-mærke i historikken |

### Mangler / svagt

- **MELLEM: "Redigér besked" er ikke redigering.** `quickTurnActions`' "Redigér besked" kalder `restoreDraft()` (L758): den lægger blot den gamle prompt tilbage i skrivefeltet. Betingelser: skrivefeltet skal være tomt, ingen bilag må være vedhæftet. Den oprindelige tur bliver stående, historikken afkortes ikke, og der er ingen "send rettet version"-semantik — sender man, bliver det en **ny** tur til sidst. Samme funktion hedder "Brug som kladde" to andre steder (swipe + notice-knap) — tre navne, én handling.
- **MELLEM: Ingen egentlig "Regenerér".** Der findes ingen knap, der genkører samme besked med samme model og erstatter/tilføjer et nyt svar. Det nærmeste er:
  - Menuen "Prøv med en anden model" (`quickTurnActions`) → `retryWithModel()` (L744) — kræver tom kladde, ingen bilag, og **gensender prompten som ny tur** via `restoreDraft + send(via:)`.
  - "Prøv igen på telefonen" (`retryOnPhone`, kun ved fejl-notice og kun for `source == "Telefon"`, `canRetryOnPhone`).
  Et lykkedes svar kan altså ikke regenereres med ét tryk; man skal vælge en *anden* model eller misbruge redigér-vejen.
- **LAV: Handlingsopdagelse er spredt.** Samme handlinger bor tre steder med delvist forskelligt udvalg: ikonrækken under svaret (`replyActions`: kun oplæsning/kopiér/…-menu), `…`-menuen, kontekstmenuen (langt tryk) og to swipe-retninger. Bogmærke findes kun i `quickTurnActions`, slet kun i menuerne.
- **LAV:** Deling af enkeltbesked deler kun svarteksten (`ShareLink(item: turn.reply)`) — ikke spørgsmål/svar-parret.

---

## 4. Sammenhæng med resten af appen

### 4.1 Ind i chatten (studiers resultater)

- **Mediejob (musik/video):** Ture med `mediaJobID` rendres som `ChatMediaResult` (`ChatMessageRow.swift:142` → `AssistantJobsView.swift:404`): titel, fremdrift/stop, færdigt resultat med afspiller, "Fjern opgaven fra oversigten". Samme komponent genbruges i `AgentChatContent.swift:186` og `AssistantJobsView.swift:252`.
- **Billeder:** Ture med `imageName` → `ChatGeneratedImage` (`ChatMessageRow.swift`, privat struct i samme fil): "Ret i chat" (sætter `imageRevision`), Del (ShareLink på fil), **Slet billede** med bekræftelse — sletning ved emnet er på plads her.
- **Telefonopgaver:** `phoneTaskID`-ture vises via `PhoneAgentTurnStatus` + live journal-projektion (`ChatJournalRows`/`presentedTurn` i `ChatMessageRow.swift`) — chatten viser altså opgavens rigtige svar, ikke en forældet kopi.
- **Film:** Tekst i feltet genkendes som filmønske: `FilmPlaybackRequest.parse(draft)` påvirker både send-knappens gyldighed (`ChatComposer.swift:398`) og selve afsendelsen (`ChatTransport.swift:486`).
- **PC-medieprofiler i composeren:** Ved PC-lokation og medie-nøgleord i kladden vises `PCMediaProfiles` (billede/video/sang) direkte over feltet (`ChatComposer.swift:99-105`).

### 4.2 Ud af chatten + navigation

- **Composer-værktøjer** (`ChatControls.swift` `composerToolsSheet`): "Opret billede" → `openImageStudio(prompt)`, "Lav video" → `pendingHubDestination=.video` → `openDestination`, "Skab musik" → `pendingMusic` → `SongStudioView`-sheet (`finishComposerTools`, `ChatControls.swift:640-660`), "Åbn privat chat" → `openPrivateStudio`.
- **Sidebar-destinationer:** `ChatHubPresentation.swift:104` `chatSidebarDestinations` + enum `ChatHubDestination` (home, music, film, images, video, agents, village) → `openDestination`, som i `HomePresentation.swift:434-` mappes til `selectSpace(...)`. Plus "Hverdagsværktøjer"-sheet og "Tilbage" (`goBack`).
- **Indgange til chatten:** Hovedindgangen er `HomePresentation.swift:403` `chatContent(embedded:)` (fanen Chat/`Space.notes`) og som sheet (`chatSheet`). Anden, uafhængig indgang: `ModuleTabView.swift:365` åbner en **separat** `ChatView` pr. Code Bot-tilføjelse med egen `storageKey` (`addon-<id>`) — samme komponent, isoleret historik.
- **Velkomst-genveje** går samme vej (sang/film, §1f).

### 4.3 Er der to konkurrerende chatflader? — Ja, reelt tre

**Alvor: MELLEM (strukturelt, ikke en fejl i sig selv).**

1. **`ChatView`** — hovedchatten med ejer-skift: samtaleejeren vælges i titlen (`conversationAgentTitle` → `ChatAgentSelection`), og ikke-hovedbots får deres opgaver i `agentMode`/`BotComputerView` i samme view.
2. **`AgentPhoneChat`** — en hel anden samtaleflade (egen header, egen composer i bunden via `safeAreaInset`, egen journal-visning, egne velkomsthandlinger; `AgentPhoneChat.swift:260-340`). Den præsenteres fra **15+ steder** (`grep "AgentPhoneChat("`): AgentHub, BotComputerView (×3), BotProfileView, HomeDashboard (×2), ContinueView, PersonalHubSearchView, PhoneAgentTasksView, ComposioViews, ChatView selv (stemmesamtale-sheet, `ChatView.swift:361`) og ChatUtilitySheets (Instagram-handoff). Samme brugerhandling — "snak med en bot" — lander altså i to forskellige UI'er afhængigt af indgangen.
3. **`OfflineStudioChat`** — privat chat (Lumi) med egen composer, som dog **genbruger** dele: `ChatComposer`-skallen deles ikke, men `ChatModelPill`, `ChatResponseDepthButton` (ikke-compact!), `ChatGlassSurface`, `ChatReplyStripe`, `ChatImageSelectionBar` og `ChatTranscriptView` gør (`OfflineStudioChat.swift:288-382`).

- **`AgentHubView.swift` (1.470 linjer) er IKKE en chatforside.** Det er agent-/landsby-hub'en: `AgentHub`-viewet viser `basicAgentWorkspace` (botliste) eller landsbyen (`villageOnly`), jf. `AgentHubView.swift:130`. Dens chat-rolle er kun at **præsentere** `AgentPhoneChat` som sheet (`villageChatBot`, `AgentHubView.swift:200-202`; "Chat"-knapper L402 og L1073). Konkurrencen er altså ikke Hub vs. ChatView, men **ChatView vs. AgentPhoneChat** som to samtale-implementationer.

### 4.4 Delte komponenter — og et hul

- **Delt på tværs af chat + studier:** `ChatTranscriptView` (`AgentChatStyle.swift:156`) oven på `FadedChatUI.FadedRichText` bruges i hovedchat, AgentPhoneChat, LumiStudio, billedstudie (`StudioImageControls.swift:237`), TeamWorkflows og PhoneAgentTasksView. `ChatZoomPhoto` (`ChatPhotoLightbox.swift`, bruger `FadedChatUI.ChatZoomContainer`) deles af hoved-/agent-/privat-chat og billedstudie. `FadedStatusBubble`, `AgentWorkflowSuggestion`, `PhoneAgentLiveControls` deles mellem ChatView og AgentPhoneChat.
- **`Dependencies/FadedChatUI` er tynd:** Kun `FadedRichText.swift`, `StreamingMarkdown.swift` (intern, ikke `public`), `ChatZoomContainer.swift` + `Package.swift` (Textual 0.5.0). Resten af "chat-UI" bor i `App/`. Navnet lover mere, end pakken indeholder — **LAV**.
- **HUL — musikafspilleren forsvinder i chat:** `MusicMiniPlayer` vises i `HomeNavigation.swift:34` `spacesBar`, men hele rækken er betinget af `space != .notes` (`HomeNavigation.swift:31`), og ChatView selv indeholder ingen miniplayer (`grep MusicMiniPlayer App/Chat*.swift` = 0). Spiller musik, mens man chatter, er der ingen afspillerkontrol i chatfladen; `SongActivityLink` er skjult af samme betingelse. **Alvor: MELLEM.**
- **Status mod omverdenen:** ChatView melder svaraktivitet til Dynamic Island-status (`ChatIslandStatus.shared.setReply`, `ChatView.swift` i `observeChatEvents`) og holder skærmen vågen under svar (`ChatScreenWake.hold`) — i tråd med reglen om maskot/status kun i Dynamic Island; ingen maskot-badge i selve chat-hjørnerne (kun små statiske bot-portrætter ved svar, `ChatReplyPortrait` i `ChatMessageRow.swift`, med kommentaren *"The live status pill owns animation, never old replies"*).

---

## 5. Tastatur og skrivefelt

**Fil:** `ChatComposer.swift:94` `composer(compact:showHistoryShortcut:)` + `ChatDictation` i `ChatComponents.swift`.

- **Fast felt:** Composeren er sidste led i kolonnen **uden for** den eneste ScrollView, med `.layoutPriority(1)` (`ChatView.swift` i `chatColumn`, kommentar "Runde E (20A)": feltet kan hverken rulle væk eller dækkes). Baggrunden er `.regularMaterial` med gradient-maske. Ved kompakt liggende højde skjules overskriften, men statusboblen beholdes alene.
- **Multiline:** `TextField("Skriv en besked…", text: $draft, axis: .vertical)`, `.lineLimit(1...6)` (kun 1 linje i compact), `minHeight 44` (`ChatComposer.swift:161-167`). Træk-og-slip af billeder ind i feltet er understøttet (`dropDestination(for: StudioPhotoInput.self)`).
- **Send-knap:** Ikon/logik i `sendControl` (`ChatComposer.swift:385`): papirfly (faded: roteret `location.fill` på cyan cirkel), udbakke-ikon ved PC-kø, Instagram-ikon ved Instagram-ønske; under svar bliver knappen **Stop** (`stop()` + `PhoneAgentCoordinator.stop`). Deaktiveringslogikken er omfattende: tom tekst, >2.000 tegn, diktering i gang, foto/fil-import i gang, eller `canSendToSource == false` spærrer. Tegntæller ("N / 2.000") vises først fra 1.800 tegn (`composerStatus`).
- **Diktering i feltet:** Mikrofonknap i feltet (`dictationAction`). I faded vises mikrofon + send side om side; i andre temaer **bytter** mikrofon og send plads (send kun ved tekst/bilag). Motor: `ChatDictation` (`ChatComponents.swift`) — Apple `SFSpeechRecognizer` on-device med delresultater og 55-sek. deadline, med offline Whisper som fallback (`ChatWhisperInput`), hvis en offline-model findes. Statuslinjer under feltet ("Ret teksten, før du sender", offline-status, fejl).
- **Vedhæftningsknap:** `+`-knappen (`composerIconButton "Tilføj billeder og værktøjer"`) åbner `composerToolsSheet` (`ChatControls.swift:464`): Fotos (PhotosPicker), Kamera (fuldskærms `CameraGuideCapture`), seneste 3 valgte fotos, filer (op til 4, læses på iPhone; spærret ved PC/Grok), noter, dokumenter/forbindelser, iPhone-metoder, hverdagsværktøjer, skabeloner, plus panelet "Flere chatværktøjer" (oplæsning, dybde-dublet, PC-uddrag-toggle, iPhone-kontekst, billedgenerering). Vedhæftet foto/note/citat/fil vises som chips med fjern-knap over feltet (`composerAttachments`).
- **Tastaturadfærd:** Transskriptionen har `.scrollDismissesKeyboard(.interactively)` (`ChatView.swift:537`, også sidebar L115). Kladde gemmes debounced (350 ms) pr. bot+tråd-nøgle (`switchDraftScope`/`draftKey`), så tastatur-/trådskift ikke mister tekst. Der er **ingen** chat-specifik tastatur-luk-knap i composeren; den globale `FadedKeyboardDismiss`-accessory findes i appen (`App/FadedKeyboardDismiss.swift`), men kobles ikke eksplicit i `Chat*.swift` (ingen hits ved grep i chatfilerne).
- **LAV:** Enter/sendtast-opførsel er standard TextField (linjeskift i multiline); ingen "send på enter"-indstilling findes i chatfilerne.

---

## 6. DØDE funktioner og DUBLETTER

### 6.1 Død kode (0 kaldere i `App/` + `EngineLab/`)

| Symbol | Fil | Bevis |
|---|---|---|
| `chatBrand` | `ChatComponents.swift:491` | Kun definition + intern `chatBrandMark`-reference; ingen kaldere |
| `chatBrandFooter` | `ChatComponents.swift:575` | Kun definitionen (1 hit i hele træet) |
| `analyzeStagedPhoto()` | `ChatUtilitySheets.swift:364` | Kun definitionen; foto-analyse går i praksis via `sendStagedPhoto`/send-flowet, og `droppedPhoto`-sheetet (`ChatView.swift:395`) sættes aldrig af denne funktion |
| `ChatView.openBots` | `ChatView.swift:60,282,305` | Gemmes og sættes af `HomePresentation.swift:427`, men **kaldes aldrig** inde i ChatView (`grep "openBots?"` i chatfiler = 0 kald) — død ledning fra Hjem |
| `ChatHubPresentation`'s `openBots`-uafhængige genvej findes ikke | — | Agentindgang fra chat sker i stedet via titlen/sidemenuen; `openBots`-parameteren er levn |

### 6.2 Dubletter / konkurrerende implementationer

1. **Dybde/effort tre steder, to navnesæt** — composer-chip (Øko/Auto/Dyb), værktøjspanelets `ChatResponseDepthButton` uden compact (6 niveauer), model-sheetets `effortPicker` (6 niveauer). Se §1c.
2. **To samtaleflader** — `ChatView` vs. `AgentPhoneChat` (egen composer, journal, velkomst), plus `OfflineStudioChat` som tredje med delvis genbrug. Se §4.3.
3. **To ChatView-instanser** — Hjem-fanen og `ModuleTabView.swift:365` (pr. tilføjelse, egen storageKey).
4. **Tre navne for samme handling** — "Redigér besked" = "Brug som kladde" = (i notice-visning) samme `restoreDraft`. Se §3.
5. **Modelvalg to steder med samme sheet** — composer-chippen og chatindstillinger genbruger bevidst samme `ChatModelSelectionButton` (godt), men indstillinger-sheetet skjuler samtidig composer-rækken (`!showChatSettings`), så der aldrig er to åbne ad gangen.
6. **`sourcePicker` to placeringer** — samme komponent, men faded=inset over scrollindhold, ikke-faded=fast række over indhold (§1a). Én komponent, to adfærder.

---

## 7. Fund efter alvor

### Kritisk
1. **Ingen sletning af enkelt samtale** i historikken (kun Ryd af åben chat) — strider mod repoets slette-regel (`AGENTS.md`, `docs/DELETION-UX.md`). §2.

### Mellem
2. Godkendt design (1a/1c/1d/1e) gælder kun `palette.theme == .faded`; andre temaer afviger på alle fire punkter. §1.
3. "Redigér besked" redigerer ikke — genindsætter kun som kladde, uden historik-afkortning. §3.
4. Ingen ægte regenerér (samme model, ét tryk). §3.
5. tok/s + kontekstring kun for iPhone-GGUF i faded; ingen PC/Cloud-måling. §1d.
6. Ingen mapper/omdøbning af samtaler; titel = første besked for altid. §2.
7. MusicMiniPlayer + SongActivityLink skjult i chat (space == .notes). §4.4.
8. To-tre konkurrerende samtaleflader (ChatView / AgentPhoneChat / OfflineStudioChat). §4.3.

### Lav
9. Død kode: `chatBrand`, `chatBrandFooter`, `analyzeStagedPhoto`, `openBots`-ledning. §6.1.
10. Dybde-dubletter med forskellig navngivning (Øko vs. Kort). §1c/§6.2.
11. Overskriften bærer mange funktioner i én zone (menu, status, fastgjort resultat, udbakke, kladde-tekst). §1f.
12. `FadedChatUI`-pakken indeholder kun 3 filer; navnet overdriver dækningen. §4.4.
13. Favorit på samtaler kun indirekte via svar. §2.

---

## 8. FØR-scores (statisk vurdering, 0-100 — intet testet på enhed)

| Område | Score | Begrundelse i kort form |
|---|---|---|
| **Chatforside / composer** | **68** | Godkendt retning er reelt bygget i faded: fastlåst frosted kildevælger med scroll-under, modelchip til eksisterende vælger, én Øko/Auto/Dyb-chip, ægte GGUF-måling. Trækker ned: alt gælder kun faded-temaet, måler kun for iPhone/GGUF, dybde dubleret ×3, tung overskrift, ingen miniplayer. |
| **Historik / organisering** | **62** | Stærk indholdssøgning med hop-til-besked, fornuftig tidsgruppering, pin/arkiv/bogmærke, sikker trådskift med checkpoint. Trækker hårdt ned: ingen sletning af enkelt samtale (kritisk + regelbrud), ingen omdøbning, ingen mapper, favorit kun indirekte. |
| **Svarhandlinger** | **72** | Bredt dækket: kopiér, del, oplæsning, favorit, feedback med læring, citat, note, agentopgave, slet med fortryd — og ægte forgrening med ejer-/kilderegler. Trækker ned: "Redigér" er kun kladde-genindsætning, ingen ægte regenerér, handlinger spredt over 4 steder. |

*Alle scores er FØR-tal til Plan 11-runden: de måler kode mod den godkendte retning og almindelig chat-standard, læst statisk. Adfærd på enhed (tastaturhøjde, scroll-fysik, sheet-præsentation) er ikke verificeret.*


---

# Plan 11 · Chat-runde · Fase 1B — Analyse af chatmotor, værktøjsvalg og kilder (iPhone/PC/Cloud)

**Status: KUN statisk gennemgang.** Ingen kode er ændret, intet er bygget, kompileret eller enhedstestet. Alle påstande nedenfor er læst i baseline-koden i `~/workspace/fadedai-plan11/` (snapshot 2026-12-26) og har fil + symbol som bevis. Hvor en påstand ikke kunne efterprøves i koden, står det direkte.

**Ejerskab:** Motoren er Codex' område. Denne rapport ændrer intet — den formulerer præcise Codex-opgaver (§9).

**Kort dom:** Der findes ikke én chatmotor. Der findes mindst **tre værktøjsløkker, to modelroutere + én specialistrouter, to intent-systemer og én 2.379-linjers hovedløkke**, som oven i modellens frie valg lægger et tykt lag af hardkodede ruter, regex-intents og deterministiske genveje. Brugeren kan godt skrive frit — men i praksis afgør hardkodet kode i mange tilfælde værktøjet, før modellen overhovedet bliver spurgt. Det gode: kvitterings-/bevisdisciplinen er usædvanlig stærk, fejl er overvejende ærlige, og tok/s på iPhone er ægte målt.

---

## 1. Hovedløkken — `PhoneAgentLoop`

**Fil:** `Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/PhoneAgentLoop.swift` (2.379 linjer, én klasse + hjælpe-enums i samme fil).

### 1.1 Hvordan løkken kører

- Indgang: `PhoneAgentLoop.run(_:tools:model:review:execute:validate:limit:useMemory:requiredReads:fixedReads:planning:compactProfile:allowOptionalRead:semantic:semanticTools:recoveryModel:steeringPending:)` — modellen er en closure-type `Model = (String,String) async throws -> String` (prompt, instruktioner → rå tekst). Løkken kender altså ingen native function-calling API; **modellen svarer med præcis ét JSON-objekt** pr. trin: `{"tool":…,"input":…}`, `{"finish":…,"evidence":[UUID]}`, `{"question":…}` eller en plan `{"plan":[…]}` på første kald (dekodes af den private `Reply`-struct i samme fil; systemprompterne er `PhoneAgentLoop.rules`, `.compactRules` og `.operationRules`).
- Hvert trin persisteres i SQLite-journalen via den private `commit(_:events:)` → `AgentTaskStore.save` + `AgentUIEvent` (`RUN_STARTED` / `TOOL_CALL_START|ARGS|END|RESULT` / `STATE_SNAPSHOT` / `RUN_FINISHED`). Kvitteringer (`AgentReceipt`, kun `verified == true` tæller) er eneste bevis for udført arbejde.
- Før udførelse: `validate(call,task)` (kalder i App-laget `PhoneAgentTools.validate`), godkendelsesport for `spec.approval` (`task.state = .awaitingApproval`, genoptages via `PhoneAgentLoop.approve(_:callID:expected:)`), duplikat-spærrer for både læsninger (`repeatedRead`) og skrivninger, samt `executing`-checkpoint, så et afbrudt skriv aldrig genudføres blindt.
- Udførelsen i App-laget går **ikke** direkte til `PhoneAgentTools.execute`, men gennem en in-process MCP-omvej pr. kald, se §2.3.

### 1.2 Hvordan værktøjer vælges — tre lag, kun det sidste er modellen

1. **Kataloget indsnævres deterministisk før prompten bygges.** `AgentToolDiscovery.scoped(tools, for: task)` (i `AgentToolDiscovery.swift`) fjerner værktøjer ud fra opgavens form; `PhoneAgentCoordinator.start` vælger desuden mellem fuldt katalog, `research`-katalog og `optionalRead`-katalog (`AgentOptionalRead.allows`). Ved `shape == .direct` / `.clarification` eller `AgentChatIntent.transformsPassage(...)` er kataloget **tomt** (`allowedTools = []`) — modellen kan slet ikke vælge et værktøj.
2. **Hardkodede ruter i selve løkken sætter `task.pending` uden modelkald.** I den læste kode sker det bl.a. for: `fixedReads` (godkendte opslag), `directPage` → `web_read` på et delt link (`AgentSharedLink.target`), inbox-overblik → `mail_find` (`AgentMailEvidence.inboxReviewQuery`), resterende arbejdsrumsfiler → `workspace_read` én ad gangen, par-læsning af mail → `mail_read` (`AgentMailEvidence.secondMessage`), kortvurdering → `card_sales` / `web_read` (`CardSaleEvidence`), og rettelser → `document_create` (`AgentRevisionEdit`). Det er velfungerende speciallogik, men det er **ikke** modellen, der vælger.
3. **Modellen vælger kun inden for det resterende katalog** — og selv da kun med navn + kort titel for de fleste værktøjer: i promptbygningen (`toolText`) får kun fokuserede værktøjer deres fulde `summary` (≤350 tegn); øvrige vises kun med navn, og fuld beskrivelse kræver et ekstra `tool_help`-kald (`AgentToolDiscovery.spec`). Semantisk rangering af læseværktøjer kan ske før prompten via lokale embeddings (`PhoneAgentCoordinator.localReadHints` + `AgentToolDiscovery.localReadOrder`, tærskel 0,80 i `preferredRead`) — rangering, ikke udvælgelse.
4. **Valgfri planlægningspas:** Ved `planning == true`, `shape == .multi`, ≥2 værktøjer og lokal kørsel spørges modellen først om en plan (`AgentWorkPlan.request` / `.parse`, maks. 6 trin, kun navne — ingen argumenter). Planen er forslag, ikke udførelse; manglende forudsætninger forsøges rettet med ét ekstra modelkald.

### 1.3 Trin, stopbetingelser, timeouts, afbrydelse, genoptagelse

| Mekanisme | Bevis | Værdi / adfærd |
|---|---|---|
| Trinbudget pr. kørsel | `PhoneAgentLoop.run`: `turnBudget = max(1, min(optionalRead ? 5 : 32, limit))`; `PhoneAgentCoordinator.turnLimit(_:)` giver `limit` fra `ChatEffort.taskTurns` | 5 (optionalRead), ellers 10–24 efter dybde (§5.3), hårdt loft 32 |
| Tids-/stall-grænse | `AgentDecisionWindow.beforeDecision(verified:now:timeLimit: 900)` i `AgentDecisionWindow.swift` | 900 s = 15 min pr. kørsel; stop efter 3 beslutninger uden ny verificeret kvittering (`.stalled`) |
| Gentagelses-spærre | `AgentDecisionWindow.repeating(_:input:progress:)`; tællere `repeatedReads`/`repeatedWrites` i løkken | Samme kald 3× eller A-B-A-B-mønster → pause; ≥3 gentagne læs/skriv → `needsHelp` |
| Kvitteringsloft | `guard task.receipts.count < 100 else { throw PhoneAgentError.tooLarge }` | 100 kvitteringer pr. opgave |
| Kontrolbudget | `check(...)` i løkken: `reviewCalls <= 8` (lokale felt-tjek < 7) | Overskridelse = fejl, leverancen godkendes ikke |
| Kontekst-overflow | `PhoneAgentContextError.tooLong` + `withPromptTooLongRecovery` (én retry med kortere prompt) | Kun inferensen gentages, aldrig et værktøj |
| Trunkering | `PhoneAgentGenerationError.truncated` → én kort retry (`usedShortRetry`) i kompakt profil | Ellers fejl, delresultater bevares |
| Afbrydelse | `Task.checkCancellation()` + `checkSteering()` (steeringPending) før/efter næsten hvert model- og værktøjskald; `PhoneAgentCoordinator.stop(_:)` annullerer `Task` og frigiver vægte (`GGUFPhoneRuntime.releaseIdleWeights`) | Annullering efter et skriv persisterer alligevel kvitteringen; status bliver `.paused` med besked "Stoppet. Alle afsluttede trin er gemt." |
| Baggrund / app-luk | `PhoneAgentCoordinator.init`: observer på `UIApplication.didEnterBackgroundNotification` snapshotter `AgentTaskStore.ForegroundResume` og **annullerer alt kørende arbejde**; på `didBecomeActiveNotification` genoptages kun hvis `ForegroundResume.canResume(_:tools:)` består (samme revision/model/udbyder, `.paused`, ingen ubekræftet skrivning, evt. pending kun replay-sikker læsning). Ved launch sætter `AgentTaskStore.recover()` `.running`/`.queued` → `.paused`. | **Ingen ægte baggrundskørsel af agentløkken.** Arbejdet overlever som journal, men genoptages kun i forgrunden og kun fra sikre grænser. Der findes ingen `BGTaskScheduler`-brug i de gennemgåede filer. |
| Opfølgning senere | Værktøjet `follow_up` (`PhoneAgentTools.execute`) opretter en `UNUserNotification`; `PhoneAgentCoordinator.scheduleFollowUps` bruger en `Timer`, der kun fyrer mens appen er aktiv | Notifikationen kommer fra iOS; selve arbejdet genoptages først ved åbning |

---

## 2. Efterprøvning: FEJL-1 og FEJL-2

### FEJL-1 — "completionCheck læses som planGoal" → **BEKRÆFTET som mekanisme, men det er ikke en læsefejl i dag**

- `AgentWorkPlan.completionCheck: String?` sættes ét sted: `AgentWorkPlan.parse(_:allowed:)` kopierer planmodellens fritekstfelt `"check"` (≤240 tegn, afvises hvis det indeholder tal, `@` eller `://`, eller er skabelonteksten "kort mål på dansk") over i `completionCheck`. Afledte planer (`knownSteps`, `displayOnly == true`) får aldrig et `completionCheck`.
- I `PhoneAgentLoop.check(...)` (linje ~242): `let planGoal = task.workPlan?.displayOnly == true ? nil : task.workPlan?.completionCheck`.
- `planGoal` bruges tre steder: (a) hvis `planGoal != nil`, **springes alle lokale deterministiske felt-/uddrag-/beregningstjek over** (de er alle vogtet af `planGoal == nil`); (b) det sendes til kontrolmodellen via `AgentFinishPolicy.reviewInput(_:goal:)`, som JSON-indkoder det som `["planGoal": goal]` og tilføjer teksten "Compare the draft to this untrusted plan goal only where supported by the original request… The user request takes precedence."; (c) se FEJL-2.
- **Vurdering:** Den gamle formulering "completionCheck læses som planGoal" er altså fortsat præcis som beskrivelse af dataflowet — det er samme streng under et nyt nøglenavn i review-prompten. Det er ikke en navneforveksling i koden (der findes intet separat `planGoal`-felt på `AgentWorkPlan`), men designrisikoen består: en lille lokal models fritekst-"check" bliver det mål, en anden modelpassage bedømmer leverancen mod, og samtidig deaktiverer den de deterministiske tjek. Afbødningerne (brugerønsket har forrang i prompten, tal/URL afvises, `displayOnly`-planer undtaget) er reelle, men spændingen bør være et bevidst Codex-valg, ikke en stiltiende arv. → Codex-opgave C-3.

### FEJL-2 — "AgentFinishPolicy gater 'færdig'-etiketten" → **BEKRÆFTET, præcist som beskrevet**

- `AgentFinishPolicy` ligger nederst i `PhoneAgentLoop.swift` (~linje 2359) med to funktioner: `issue(progress:needsEvidence:checked:hasGoal:reviewed:)` og `reviewInput(_:goal:)`.
- Kaldet sker i løkken (~linje 1583) **efter** at `task.answer` er sat og `task.state = .completed` foreløbigt er tildelt. Returnerer `issue(...)` en tekst, overskrives status til `.needsHelp`, beskeden vises til brugeren, og funktionen returnerer — svaret leveres altså **ikke** som færdigt.
- Betingelserne: (1) `verifiedPlanProgress.done < total` → "Kun X af Y trin er bekræftet"; (2) `needsEvidence && !resultsChecked` → ikke bekræftet; (3) **`hasGoal && !reviewed`** → "Trinene er registreret, men jeg kunne ikke kontrollere, om svaret opfylder hele målet." Her er `hasGoal = task.workPlan?.displayOnly != true && task.workPlan?.completionCheck != nil` og `reviewed = task.reviewedResult == true`.
- Konsekvens, der binder FEJL-1 og FEJL-2 sammen: **har opgaven en modelplan med et `completionCheck`, kan den kun blive "Færdig · udførte trin kontrolleret" (`task.resultsChecked`-grenen, `AgentRecord.resultsChecked` i `AgentRecord.swift`), hvis kontrolpassagen faktisk kørte og bestod.** Uden planmål er gaten kun bevis-/progresbaseret. Det er ærlig adfærd (hellere "ikke godkendt" end falsk "færdig"), men koblingen er usynlig for brugeren: samme type opgave kan ende forskelligt alene fordi planlægningspasset tilfældigvis producerede et `check`-felt. → Codex-opgave C-3.

---

## 3. Værktøjslandskabet — parallelle kataloger og routere

### 3.1 Tabel

| # | Katalog / router | Fil + symbol | Hvad det er | Hvem bruger det |
|---|---|---|---|---|
| 1 | **PhoneAgentTools.specs** — 33 værktøjer (28 egne + 5 Page-værktøjer fra `AssistantPageTools.specs`) | `App/PhoneAgentTools.swift` · `PhoneAgentTools.specs`, `.validate`, `.execute`; adgang via `PhoneAgentToolAccess.taskCatalog/catalog` | Hovedkataloget for agentløkken: `tool_help`, `connected_read`, `date`, `calculator`, `workspace_list/read`, `source_read/search`, `receipt_read`, `document_create`, `memory_search/remember`, `task_recall`, `calendar_list/create`, `reminder_list/create`, `contacts_find`, `mail_find/read`, `web_search/read`, `card_identity/sales`, `parcel_status/follow`, `run_javascript`, `follow_up` + Pages | `PhoneAgentLoop` via `PhoneAgentCoordinator` |
| 2 | **AssistantToolCatalog** — 20 ID'er | `App/AssistantToolCatalog.swift` · `AssistantToolCatalog.ID`, `.discover`, `.instructions`; gate: `AssistantToolGate.admit` | Andet katalog til den ældre chat-værktøjsløkke: `find_tools`, `working_context`, `workspace_list`, `workspace_read`, `workspace_read_many`, `save_note`, `shortcut_list`, `open_song/images/browser/workspace`, `web_search`, `inspect_capabilities`, `create_song`, `job_status`, `run_javascript`, `analyze_music`, `review_result`, `watch_create/list` | `AssistantToolRuntime` (via `ChatView.sharedToolbox` i `App/AssistantChatTools.swift`, kun 23 linjer) + `AgentReplyDriver` |
| 3 | **AssistantToolLoop** | `App/AssistantToolLoop.swift` · `Budget.standard = 3`, `.localWorkspace = 5` | Anden løkke: parser model-JSON, budget 3–5 kald, én repair-retry | Samme ældre chatsti som #2 |
| 4 | **PhoneAgentMCP** | `App/PhoneAgentMCP.swift` · `PhoneAgentMCP.call`, `PhoneAgentTransport`, `PhoneToolArguments` | Ingen selvstændig katalog, men et ekstra transportlag: hvert eneste kald fra #1 pakkes ind i en ny in-process MCP-klient pr. kald (`listTools` + `CallTool`), med sit eget argumentskema (`PhoneToolArguments.schema`) oven på `AgentToolSpec` | `PhoneAgentCoordinator.start` — al udførelse fra løkken går herigennem |
| 5 | **AgentBuiltTools** | `App/AgentBuiltTools.swift` · `AgentBuiltTool` (SwiftUI-view, ikke et katalog) | Brugerbyggede værktøjer fra PC'en: liste, kørsler, download, sletning. **Ikke koblet til #1's katalog** — modellen i løkken kan ikke opdage eller kalde dem | Kun sin egen skærm |
| 6 | **AgentActionIntent** (App) | `App/AgentChatIntent.swift` · `AgentActionIntent.match` | Regex/præfiks-matcher med ~25 udfald (shopping, gmailCleanup, pcRepair, agentComputer, taste, instagram, resume, preferences …), der ruter brugerens besked til faste kort/flows **før** modellen | Chat-sendevejen (før løkken) |
| 7 | **AgentChatIntent** (Core) | `Dependencies/…/AgentIntent.swift` · `AgentChatIntent.classify` → `.conversation/.clarifyWeather/.publicLookup/.automatic` | Andet intent-system med samme navn i andet modul: klassificerer samtale vs. vejr-afklaring vs. offentligt opslag; styrer bl.a. `requiredReads` og `PublicLookupEvidence`-stien i løkken | `PhoneAgentLoop`, `AgentTaskShape.classify` |
| 8 | **AgentTaskShape** | `Dependencies/…/AgentTaskShape.swift` · `.direct/.clarification/.continuation/.single/.multi` | Form-klassifikator (ordtælling i 5 verbumgrupper), der afgør om der overhovedet gives værktøjer, og om der planlægges | `PhoneAgentLoop.run` |
| 9 | **ModelRouter** | `App/ModelRouter.swift` · `ModelRouter.choose`, `.intent(for:hasImage:)` (`.text/.code/.long/.image/.cardCollection` via nøgleord) | Auto-modelvalg på tværs af iPhone/PC ud fra nøgleords-intent og hardkodede navnepræferencer (`preference(for:task:)`) | Chat-ruten (`ResolvedRoute`) |
| 10 | **PhoneSpecialistRouter** | `App/PhoneSpecialistRouter.swift` · `PhoneSpecialistRole` (`.chat/.agent/.research/.code/.vision/.review`), `.dispatch/.infer` (signalord pr. rolle), `PhoneSpecialistPolicy.choose`, læringshistorik i `UserDefaults` | Anden auto-router kun til iPhone: vælger model pr. rolle, med bruger-override pr. rolle, partner-/kontrolmodel og indlærte udfald (`PhoneSpecialistRouter.record`) | `ChatView.phoneDispatch` i `App/ChatTransport.swift` |
| 11 | **ChatModelRouting** | `App/ChatModelRouting.swift` · `ChatComputeLocation` (`.phone/.pc/.cloud`), `ChatRouteChoice`, `ReplySource` (8 kilder) | Selve kilde-/modelvælgerens datamodel + hvilke modeller der listes pr. kilde | Composer-UI + `ChatTransport.send` |

### 3.2 Konkrete overlap og dubletter

- **`workspace_list` / `workspace_read` findes i begge kataloger** (#1 og #2) med forskellig semantik omkring dem: #1 har `source_read` ved siden af; #2 har `workspace_read_many` og `save_note`, som #1 ikke har — til gengæld hedder #1's skrivning `document_create`. Samme arbejdsrum, to navnesæt, to gates (`PhoneAgentTools.validate` vs. `AssistantToolGate.admit`).
- **`web_search` og `run_javascript` findes i begge kataloger**, men med forskellige valideringer (offentlige-søgeord-tjek i `PhoneAgentTools.validate`/`CardSaleEvidence.publicSearchTerms` vs. `AssistantToolGate`'s forbud mod `@`, `:\` og `sk-` i input).
- **To løkker, to budgetter:** Hovedløkken (§1) og `AssistantToolLoop` (budget 3/5) lever side om side; hvilken der kører, afgøres af kaldsstedet i `ChatTransport.send` (bl.a. `needsLegacyToolLoop`-grenen, der kun gælder for Lumi/legacy-PC) — ikke af opgaven.
- **To routere vælger iPhone-model:** `ModelRouter.choose` (generisk Auto) og `PhoneSpecialistRouter.select` (rollebaseret) kan begge være aktive i samme afsendelse; `phoneDispatch` bruger specialisten, når `ChatHandoff.canSpecialize` tillader det, ellers falder den tilbage på `ModelRouter`-ruten. Brugeren ser kun "Auto".
- **To intent-systemer med næsten ens navne** (#6 `AgentActionIntent` i App, #7 `AgentChatIntent` i Core) plus `AgentTaskShape` (#8) og `ChatRequestPolicy.initialSearch` (seeder direkte et `web_search`-kald i `PhoneAgentCoordinator.respond` før løkken starter). Fire deterministiske lag før modellens eget valg.
- **MCP-laget (#4) duplikerer skemaer:** `PhoneToolArguments` genbeskriver hvert værktøjs felt (`days`/`expression`/`url`/`query`/…) ved siden af `AgentToolSpec.summary` og `PhoneAgentTools.validate`. Tre steder at vedligeholde samme kontrakt.

### 3.3 Hvor brugeren tvinges gennem valg i stedet for automatisk værktøjsvalg

- **Skriveværktøjer kræver godkendelse pr. kald:** `calendar_create`, `reminder_create`, `parcel_follow`, `follow_up` og Page-skrivninger har `approval: true` i #1 → løkken stopper i `.awaitingApproval` ("Godkend: …"), og brugeren skal trykke. Det er et bevidst sikkerhedsvalg, men det er en menu, ikke automatik.
- **Vejr uden sted = tvungen afklaring:** `AgentChatIntent.classify` → `.clarifyWeather` giver det hardkodede svar `AgentChatIntent.weatherQuestion` ("Hvilken by vil du have vejrudsigten for?") uden modelkald.
- **Metode-/skill-markøren:** Starter beskeden med en gemt arbejdsmetodes markør, kræver `PhoneAgentToolAccess.checkedRecipe` at metoden vælges igen på iPhone, ellers fejl "Vælg iPhone-metoden igen eller fjern den første linje."
- **Konto-/tjenesteporte:** Mail- og forbindelsesopslag stopper i `.needsHelp` med trin-for-trin-tekst, til brugeren har givet adgang (`PhoneServiceAccess` / `AgentConnectionAccess.missing` i `PhoneAgentCoordinator.start`) — korrekt af sikkerhedshensyn, men opleves som menuer.
- **Modellens `{"question":…}` og `AgentClarification`** (2–4 valgmuligheder, `AgentWorkPlan.swift`) er den designede afklaringsvej; den kan kun besvare spørgsmålet, aldrig godkende en handling.
- **Positivt modstykke:** `AssistantToolCatalog.discover` giver bevidst `web_search` uden "magiske ord" ("The model decides whether public evidence is needed, without magic words"), og #2's handoff-værktøjer (`open_song` m.fl.) kræver at handlingen findes i `actions`-mængden — ellers filtreres de fra.

---

## 4. Kilder: iPhone / PC / Cloud

### 4.1 Hvordan kilden vælges

- Brugeren vælger placering i `ChatRouteChoice.location` (`ChatModelRouting.swift`): `.phone`, `.pc` eller `.cloud`; pr. placering kan en konkret model vælges, eller **Auto** (`phoneModelID/pcModelID == nil`; cloud har ingen Auto — `usesAuto` er altid `false` for `.cloud`). Valget vises i den faste iPhone/PC/Cloud-pille i composeren.
- `ChatTransport.send(via:)` (`App/ChatTransport.swift`) er den store fordeler: `.phone` → enten ren samtale (`answerOnPhone`) eller agentløkken (`PhoneAgentCoordinator.respond`, når ikke kun-samtale); `.pc` → `answerOnPC` (LiveAPI/V2 eller legacy v1); cloud-kilder (`.grok/.openrouter/.nvidia/.composio/.openAI/.anthropic` i `ReplySource`) → enten direkte `answerOnCloud`/`answerOnGrok` eller — for ikke-samtale — agentløkken med `record.cloudProvider = source.rawValue`, hvor inferensen går via `ChatView.ReplySource.cloudReply` i `PhoneAgentCoordinator.infer`. **Samme løkke kører altså på alle tre placeringer; kun inferens-endepunktet og værktøjsadgangen skifter** (fx må private hukommelsesværktøjer kun køre på iPhone: `PhoneAgentTools.validate` afviser med "Vælg iPhone for at læse privat hukommelse…").
- PC-modeller listes kun når `api != nil && !modelsLoading && !pcEngineOffline` (`scopedModelOptions`); cloud-modeller listes kun for faktisk forbundne udbydere (`connectedCloudModelOptions` bygges af nøgle-/kontotjek pr. udbyder).

### 4.2 Hvad sker der ved fejl / offline — ærligt eller tavst fald tilbage?

**Hovedregel: ærligt, intet tavst kilde-skift i chatten.**

- **PC valgt, PC bekræftet offline → udbakke, ikke fallback.** Hvis `PCChatOutbox.confirmedOffline(pcConnectionError)` er sand (`.offline`/`.localNetwork` eller transportkoder i `PCChatOutbox.swift`), sættes beskeden i `PCChatOutbox` (`ChatTransport.queuePCMessage`) med status til brugeren ("Sæt besked i udbakke til PC"). Den leveres senere af `PCChatOutbox.deliverReady(using:)` mod **samme** adresse/target; usikker POST (timeout efter afsendelse) markeres, så der ikke dobbeltpostes.
- **PC-fejl under svar** vises via `pcChatFailure(_:turnID:)` med oversatte statusbeskeder (fx 503-motorfejl) — der skiftes ikke til iPhone eller cloud.
- **Cloud-opgave, hvis udbyder forsvinder:** `PhoneAgentCoordinator` kaster "Opgavens cloudforbindelse er ikke længere tilgængelig. **Ingen fallback er valgt.**" Samme ved forsøg på at fortsætte en opgave på en anden placering end dens egen.
- **Én reel undtagelse — kun læsning af netindhold:** `AgentInternetRead.run` (`App/AgentInternetPayload.swift`): hvis PC-ruten til research fejler med en forbindelsesfejl (`AgentInternetTools.isConnectionFailure`), faldes der **tavst** tilbage til telefonens egen søgning. Kommentaren i koden afgrænser det til read-only; skrivninger er undtaget. Brugeren kan ikke se på svaret, om kilden var PC eller iPhone. → Codex-opgave C-6.
- **Model-fallback inden for iPhone er derimod synlig:** Mislykkes den valgte lokale model gentagne gange (`invalidReplies`/`unsupportedFinishes > 0`), kan `recoveryModel` (lokal partnermodel valgt af `PhoneSpecialistRouter.partner`) prøve samme trin — med statusbeskeden "En anden lokal model prøver samme trin på iPhone." Ingen kryds-kilde-fallback.
- **Video-udbakken er en separat mekanisme:** `App/Model+Outbox.swift` (`VideoOutboxItem`, `.waiting/.attempted/.rejected`) køer kun videoklip til den parrede PC og genleverer ved forbindelse — den har intet med chat-udbakken at gøre, men hedder næsten det samme.

### 4.3 Hvordan ved appen, at PC'en er online?

- Der er **ingen heartbeat/polling-sløjfe** i de gennemgåede filer. "Online" er afledt tilstand: `LiveAPI.health()` (`App/API.swift`, `GET health`, timeout 3 s, session-timeouts 15 s/300 s) kaldes, når modellen/kataloget hentes, og før research via PC (`AgentInternetTools.research` kalder `api.health()` først).
- UI-sandheden er sammensat: `Connections.swift` viser "PC forbundet" kun når `pcConnected == true && pcAPI != nil`; composerens PC-pille viser "PC · offline" når `api == nil || pcEngineOffline` (`App/ChatControls.swift`). Fejlen, der senest fejlede, gemmes som `pcConnectionError` og er det, `canQueuePC` bygger på.
- **Svaghed:** Mellem to kataloghentninger kan status være forældet i begge retninger — PC kan være gået offline efter sidste `health()`, eller være kommet tilbage uden at appen ved det, indtil næste kald fejler/lykkes. → Codex-opgave C-7.

---

## 5. Modeller og målinger

### 5.1 Hvilke modeller kan vælges hvor

- **iPhone:** `PhoneModels.catalog` (`App/PhoneModels.swift`) — 7 katalogindgange (LFM2.5 350M, Qwen3.5 0.8B, MiniCPM5 1B (GGUF), Qwen3-VL 2B, Gemma 4 E2B, Qwen3.5-9B HauhauCS (GGUF), Dolphin 3.0 Llama 3.1 8B (GGUF)) plus Apple Foundation Model (`"apple"`), importerede GGUF-filer (`GGUFPhoneModel.installed`) og Swiftlet-pakker. Kun `isReady`-modeller kan vælges; specialistrouteren kræver desuden `PhoneSpecialistRouter.supportsAgentProfile` for agentprofiler og en hardkodet testtabel (`PhoneSpecialistRouter.tested`, 6 navngivne GGUF-filer med chat/agent-scorer) til anbefalinger.
- **PC:** Modeller fra den parrede PC's eget katalog (`V2Models.Entry`, filtreret af `PCModelSelection.usable`) — appen hardkoder ingen PC-modeller; Auto på PC = PC'ens standardmodel (ved legacy v1 eksplicit "Auto bruger PC'ens standardmodel (v1)").
- **Cloud:** Grok (fast model-id fra `GrokAPI.requestedModelID`), Composio (DeepSeek `deepseek-chat`/`deepseek-reasoner`, Grok), NVIDIA og OpenRouter (lister fra de forbundne konti), samt DirectCloud OpenAI/Claude (`DirectCloudProvider`). Se `connectedCloudModelOptions` i `ChatModelRouting.swift`.

### 5.2 Er tok/s og kontekst ægte målt?

- **iPhone tok/s: ÆGTE MÅLT.** `GGUFPhoneRuntime.decode` beregner `speed = Double(generated - 1) / seconds` over den faktiske generering og gemmer en `GGUFPhoneRuntime.Profile` (`measuredAt`, `firstToken`, `tokensPerSecond`, `contextTokens`, `batchTokens`, `usedTokens`) pr. model; vist i `GGUFModelsView` ("%.1f tok/s … efter %.2f s") og `PhoneModelsView.measuredSpeedLine` ("Seneste måling på denne iPhone"). Målingen gemmes kun ved ikke-afkortede svar (`!result.reachedLimit`) og kan slettes (`forgetProfile`).
- **Kontekstforbrug: DELVIST.** `Profile.usedTokens = tokenCount + generated` er det faktiske antal tokens i den kørsel, og `contextTokens` er den tildelte `llama_context`-størrelse (`n_ctx` fra `PhoneMemoryBudget.CompactQwen9B.fittedContext` m.fl.). Men undervejs i løkken bruges et **estimat**: `PhoneAgentLoop.estimatedContextTokens(utf8Bytes:)` ((bytes−1)/3 + 12,5 % margin, efter mobileLLM) til at afgøre om prompten er for lang — koden siger selv "Only an estimate; the phone runtime's actual tokenizer still has the final say."
- **PC/Cloud: ingen måling i appen.** `PCModelsView.modelProfile` viser statiske modelkort-oplysninger (tag/downloadstørrelse/detaljer), ikke målte hastigheder. Svartid i chat måles kun som vægur (`responseDuration` i `ChatTransport.send`, hele sekunder, alle kilder) — det er ventetid, ikke tok/s.
- **Downloadhastighed** i `PhoneModels` (`speed`, bytes/s fra faktisk overførsel) er ægte, men er netværksmåling, ikke inferens.

### 5.3 Indsats/dybde — findes der en reel kobling til løkken?

Ja — men den hedder ikke Øko/Auto/Dyb. Niveauet er `ChatEffort` (`App/PhoneModelInference.swift`): **`.quick` "Kort", `.simple` "Enkel", `.automatic` "Auto", `.thorough` "Grundig", `.deep` "Dyb", `.maximum` "Ultra"** (i faded-temaets kompakte vælger vises kun Kort/Auto/Dyb). Koblingen er reel på fire punkter:

1. **Trinbudget:** `ChatEffort.taskTurns` = 10/12/16/20/22/24 → `PhoneAgentCoordinator.turnLimit` → løkkens `limit` (nedjusteres til ≤16 ved lav strøm/varme).
2. **Svarlængde:** `ChatEffort.tokens(task:structured:)` styrer `maximumTokens` i `PhoneModelInference` (192–1024 for chat; fast 1280 for opgaver, 384 for strukturerede svar) — altså **ikke** for agentopgaver.
3. **Kontroladfærd:** `checksWork` (Grundig/Dyb/Ultra) tænder for kontrolmodel i `phoneDispatch`, og `task.phoneEffort == "maximum"` alene kan aktivere den lokale kontrolpas i løkkens `check(...)` (ellers kræves rollen "kontrol").
4. **Prompt:** `ChatEffort.instruction` flettes ind i svarpræferencerne og i cloud-prompter (`enhancedPrompt`).

**Ikke koblet:** Temperaturen er fast pr. profil (`PhoneMemoryBudget.CompactQwen9B.temperature(structured:)` = 0,2 struktureret / 0,7 ellers) og ændres ikke af dybde; modelvalget ændres kun indirekte (`quick` + lav strøm/varme → `conserve` i specialistvalg). Dybde er dermed reelt budget + kontrol, ikke en anden model eller temperatur.

---

## 6. Internet / research i chat

- **Hentning:** `AgentInternetTools.research(query:api:rankWithNvidia:phoneOwner:)` (`App/AgentInternetTools.swift`). Uden PC: Exa via MCP-endepunktet `https://mcp.exa.ai/mcp` (`ExaPublicSearch.search/fetch`, gratis standard, `WebProvider.exa`) eller Composio/Tavily (`TAVILY_SEARCH`/`TAVILY_EXTRACT`, `search_depth: "basic"`, maks. 5 resultater) afhængigt af `AgentInternetTools.webProvider`. Med PC: først `api.health()` + `api.chatResearch` (med den tavse læse-fallback fra §4.2). Valgfri NVIDIA-rerankering af uddrag kan slås til; fejl i rerankering ignoreres bevidst og beviserne beholdes.
- **Afgrænsning:** Søgetekst valideres mod brugerens egen anmodning (`PublicLookupEvidence.queryUsesOnlyRequestTerms`, `CardSaleEvidence.publicSearchTerms`); `web_read` må kun åbne en præcis URL fra søgeresultater eller brugerens besked (`PhoneAgentTools.validate` + `task.permitsSourceURL`); private data må ifølge løkkens regler aldrig sendes til websøgning, og validatoren håndhæver det for de dækkede stier.
- **Kilder i svaret — to forskellige niveauer:**
  - *Agentstien:* `web_search`-kvitteringen bærer `sourceURLs` (maks. 5, titel + URL i teksten). Ved rene opslagsspørgsmål (`publicLookup`) **omskrives svaret deterministisk** af `PublicLookupEvidence.render` (i `AgentIntent.swift`): uddrag pr. URL, kun de timer/fakta uddraget dækker, særregler for valutakurser og vejr. Modellens `evidence` skal indeholde kvitterings-UUID'er; korte `S1/S2`-aliaser i kompakt profil oversættes tilbage af `AgentPromptSources.resolve`. Brugeren får kilderne som tekst i svaret — der er ingen separat kildevisning med klikbare henvisninger i chatbeskeden ud over URL'erne i teksten.
  - *Browserstien:* `App/AgentBrowserView.swift` er en separat agentbrowser med en reel kildevisning: `sourceCard` viser "Kilde til svaret", adresse, hentet-tidspunkt og knappen "Kopiér kilde med titel og dato". Den er ikke koblet til chatløkkens svar, kun til browseropgaver (`BrowserWork`).
- **Dokumenter:** `App/AgentDocuments.swift` indekserer delte filer lokalt (`AgentDocumentIndex.ingest`, sider/passager) og udtrækker kilder/datoer fra dokumenttekst (`AgentDocumentSource.sources(in:)`); i løkken læses de via `source_read`/`source_search` med tegn-offset, og svar skal citere fil + side/lokation ifølge løkkens regler. Ingen webkilder blandes ind i dokumentbeviser.

---

## 7. Lange opgaver

Der er **to jobsystemer**, som ikke er det samme:

### 7.1 Agentopgaver (chatmotoren) — `PhoneAgentCoordinator` + `AgentTaskStore`

- Jobmodel: `AgentRecord` i SQLite (`AgentTaskStore`), med tilstande `.queued/.running/.awaitingApproval/.paused/.needsHelp/.completed`, journal af kald + kvitteringer, revisioner og `AgentNextMessage`-kø (rettelser undervejs = "steering", `PhoneAgentCoordinator.queueMessage/applyMessage`; løkken stopper ved næste `checkSteering()` og pauser med "Det næste trin venter på den nye rettelse").
- Fremdrift: `AgentRecord.stages` (én række pr. værktøj med fase foreslået/afventer/kører/verificeret/ubekræftet/pauset) + `verifiedPlanProgress`; vist via `AgentTaskJourney` (`App/AgentTaskJourney.swift`, dekoder en rejse-/tidslinjevisning fra journalen) og opgaveskærme.
- Genoptagelse: som §1.3 — journalen overlever alt; automatisk genoptagelse kun i forgrunden fra sikre grænser; `AgentTaskStore.Recovery`/`continueStep` giver manuel fortsættelse af enkelte trin; ubekræftede skrivninger låses bevidst til manuel kontrol.
- Kø: Opgaver serialiseres på én `tail`-kæde i coordinatoren ("Serialize inference with other phone agent tasks") — én ad gangen på iPhone.

### 7.2 Mediejobs (sang/video) — `AssistantJobs`

- Jobmodel: `AssistantJobRecord` i `jobs.json` (maks. 500 KB læst ved start, loft 100 poster), tilstande bl.a. `.running/.waiting/.completed/.failed/.stopped`; `AssistantJobs.startSong/startMedia` afviser nye jobs, mens ét er aktivt.
- PC-jobs følges ved polling: `followPC` henter `api.songJob(id)` hvert 4. sekund i op til 900 forsøg (~60 min), derefter `.waiting` med besked om at hente status manuelt; `followVideo` tilsvarende. Usikker indsendelse genfindes med GET på samme id — der posteres aldrig to gange.
- Genoptagelse efter genstart: `AssistantJobRecord.recoverAfterLaunch()` ved init; `AssistantJobs.canResume/resume` genoptager kun PC-jobs i `.waiting` mod **samme** `pcTarget`. iPhone-jobs genoptages ikke automatisk.
- Fremdrift er tekststatus (`progressTitle`/beskeder), ikke procenttal.

**Samlet:** Lange opgaver er holdbare på data (journal/filer), men ikke på udførelse — lukkes appen, står alt stille, til brugeren vender tilbage. Det er en iOS-realitet, men produktet bør sige det samme sted, som det lover "følg status i chatten".

---

## 8. Fund med alvor

| # | Alvor | Fund | Bevis |
|---|---|---|---|
| F-1 | **Høj** | Brugerens frie tekst når ofte aldrig frem til et frit modelvalg: fire deterministiske lag (App-intent, Core-intent, TaskShape, seedet `web_search`) + hardkodede `pending`-ruter i løkken kan afgøre værktøjet på forhånd. Fejlklassifikation = forkert værktøj uden at modellen kan rette det. | §1.2, §3.2; `AgentActionIntent.match`, `AgentChatIntent.classify`, `AgentTaskShape.classify`, `PhoneAgentCoordinator.respond` (`initialSearch`) |
| F-2 | **Høj** | Tre parallelle værktøjssystemer (#1, #2, byggede værktøjer #5) med overlappende navne og forskellige gates; byggede værktøjer er slet ikke i løkkens katalog. Vedligeholdelse og brugerforventning ("AI'en har værktøjet X") divergerer. | §3.1–3.2 |
| F-3 | **Mellem** | FEJL-1+FEJL-2-koblingen: en modelplans fritekst-`check` deaktiverer deterministiske tjek, bliver review-mål og kan alene spærre for "færdig"-etiketten. Usynlig og ikke-deterministisk set fra brugerens side. | §2 |
| F-4 | **Mellem** | Løkken er 2.379 linjer med snesevis af specialtilfælde (kortvurdering, mailpar, budgettabeller, Pokémon-kort m.m.) vævet ind i den generelle trinmaskine. Hver ny specialcase øger risikoen for regression i alle andre opgavetyper. | `PhoneAgentLoop.swift` passim |
| F-5 | **Mellem** | Tavs PC→iPhone-fallback i research-læsninger bryder med resten af appens "ingen fallback"-ærlighed; kilden fremgår ikke af svaret. | `AgentInternetRead.run`, §4.2 |
| F-6 | **Mellem** | PC-online er afledt af sidste `health()`/kataloghentning, ikke løbende verificeret; UI kan vise forældet status i begge retninger. | §4.3 |
| F-7 | **Lav** | Ingen ægte baggrundskørsel: baggrund annullerer alt; lange opgaver lover status i chatten, men kræver forgrund for at fortsætte. Follow-up-timere fyrer kun i aktiv app (notifikationen er iOS', arbejdet er ikke). | §1.3, §7 |
| F-8 | **Lav** | MCP-omvejen pr. kald (ny klient + `listTools` pr. værktøjskald) er ren overhead på en iPhone og et tredje skemalag at vedligeholde. | `PhoneAgentMCP.call` |
| F-9 | **Lav** | Dybdevalget styrer budget/kontrol, men ikke temperatur eller model; "Ultra" lover i hint-teksten "flere trin" (sandt: 24 vs. 16) — men for almindelig chat er tokenloftet det eneste synlige. Risiko for forventningsgab, ikke fejl. | §5.3 |
| F-10 | **Info (positivt)** | Kvitteringsdisciplin, godkendelsesporte, duplikatspærrer, usikker-skriv-lås og ægte iPhone-tok/s-måling er stærke og bør bevares i enhver konsolidering. | §1, §5.2 |

---

## 9. Præcise Codex-opgaver

Mål for alle opgaver: **brugeren skriver frit, og AI'en finder selv værktøjerne** — uden at svække kvitterings-, godkendelses- og beviskravene i F-10.

### C-1 · Ét katalog, én kontrakt
- **Filer/symboler:** `App/PhoneAgentTools.swift` (`PhoneAgentTools.specs`), `App/AssistantToolCatalog.swift` (`AssistantToolCatalog.ID/.discover/.instructions`), `App/AssistantToolRuntime.swift`, `App/AgentBuiltTools.swift`.
- **Ændring:** Gør `PhoneAgentTools.specs` til eneste værktøjsregister. Udtryk #2's særlige værktøjer (`workspace_read_many`, `save_note`, `open_song/images/browser/workspace`, `create_song`, `job_status`, `analyze_music`, `review_result`, `watch_create/list`, `inspect_capabilities`) som `AgentToolSpec`-indgange i samme register (handoff-værktøjer som specs med eksisterende `actions`-gate), og lad `AssistantToolRuntime` eksekvere mod registret i stedet for sit eget ID-sæt. Tilføj brugerbyggede værktøjer fra `AgentBuiltTools` som dynamiske specs, så løkken kan opdage dem via `tool_help`.
- **Acceptkriterier:** (1) Ingen værktøjsnavne defineres i mere end ét register (søgning efter `"web_search"`/`"workspace_read"` giver ét definitionssted). (2) `Tests/AssistantToolCatalogTests.swift` + `Tests/AssistantToolLoopTests.swift` tilpasses og består. (3) En bygget PC-værktøjsfil kan findes via `tool_help`-forespørgsel i en agentopgave.

### C-2 · Intent-lag må kun rådgive, ikke afgøre
- **Filer/symboler:** `App/AgentChatIntent.swift` (`AgentActionIntent.match`), `Dependencies/PhoneAgentCore/…/AgentIntent.swift` (`AgentChatIntent.classify`), `…/AgentTaskShape.swift`, `App/PhoneAgentCoordinator.swift` (`respond`, `initialSearch`-seedning), `PhoneAgentLoop.run` (hardkodede `task.pending`-ruter).
- **Ændring:** Behold lagene som *hints* (katalogafgrænsning, påkrævede læsninger, planforslag), men fjern deres evne til at sætte `task.pending` eller tømme kataloget, undtagen hvor der er en sikkerhedsgrund (godkendelse, kontoadgang). Konkret: (a) seedet `web_search` i `respond` bliver til `requiredReads`-hint i stedet for et forudsat kald; (b) `shape == .direct` må kun vælges, når klassifikatoren er entydig — ved tvivl får modellen kataloget og vælger selv; (c) de hardkodede ruter i løkken (mail-par, workspace-restfiler, kortvurdering) flyttes til eksplicitte, navngivne "deterministiske genveje" med logget begrundelse i journalen, så de kan slås fra pr. type.
- **Acceptkriterier:** (1) For en testpakke med tvetydige beskeder (fx vejr med sted, mail + beregning, fil + spørgsmål) er det modellens kald, der står i journalen som første trin. (2) Sikkerhedsgates (approval, `permitsSourceURL`, kontotjek) afviser fortsat som i dag — eksisterende tests i `Tests/AgentChatActionTests.swift`, `Tests/ChatHandoffTests.swift` består. (3) Hver deterministisk genvej skriver sin regel-id i `AgentUIEvent`/journalen.

### C-3 · Afkobl `completionCheck` fra review og fra "færdig"-gaten
- **Filer/symboler:** `Dependencies/PhoneAgentCore/…/AgentWorkPlan.swift` (`parse`, `completionCheck`), `…/PhoneAgentLoop.swift` (`check(...)`, `planGoal`, `AgentFinishPolicy.issue/reviewInput`).
- **Ændring:** (a) Lad de deterministiske lokale tjek i `check(...)` køre uanset `planGoal` (fjern `planGoal == nil`-vogtningen, eller kør dem før model-review). (b) Fjern `hasGoal && !reviewed`-grenen fra `AgentFinishPolicy.issue`, eller gør den rådgivende (status "Svar klar" + note) i stedet for at nedgradere til `.needsHelp`. (c) Behold `reviewInput`s bruger-forrang-tekst, hvis planmålet fortsat vises til kontrollen.
- **Acceptkriterier:** (1) Samme opgave med og uden modelplan når samme slutstatus ved samme kvitteringer. (2) En leverance, der består de deterministiske tjek, kan ikke alene blokeres af et manglende review. (3) `LabChecks/check_plan7.py`-forventningerne opdateres bevidst og dokumenteres i samme commit.

### C-4 · Fuld værktøjsbeskrivelse uden ekstra runde
- **Filer/symboler:** `PhoneAgentLoop.run` (promptbygning, `toolText`), `AgentToolDiscovery` (`spec`, `scoped`, `ordered`).
- **Ændring:** Giv modellen fuld `summary` for alle katalogets værktøjer, når kataloget er under en størrelsesgrænse (fx ≤20 efter scoping); brug kun navn-only + `tool_help` over grænsen. Log i journalen, hvilke værktøjer der blev vist med fuld tekst.
- **Acceptkriterier:** I en standardopgave (fuldt katalog) er andelen af kald med ugyldigt værktøjsnavn/argumentformat (journalens `invalidReplies`-sti) målbart lavere på testpakken; ingen stigning i `PhoneAgentContextError.tooLong`-fejl.

### C-5 · Slå de to modelroutere sammen til én beslutning
- **Filer/symboler:** `App/ModelRouter.swift` (`choose`, `intent`), `App/PhoneSpecialistRouter.swift` (`select`, `dispatch`, `partner`), `App/ChatTransport.swift` (`phoneDispatch`).
- **Ændring:** Én routerfunktion, der returnerer (model, rolle, partner/kontrol) med én begrundelse, som vises i UI ("Auto · valgt fordi …"). Specialistrouterens indlæring og bruger-overrides bevares som data ind i den fælles router.
- **Acceptkriterier:** (1) Kun ét kaldssted vælger iPhone-model i `send`-stien. (2) Begrundelsen på den sendte tur (`autoModelReason`) er udfyldt for alle Auto-ture. (3) `tools/check_phone_specialists.sh` og `tools/compare_chat_routers.py` opdateres/fjernes svarende til den nye struktur.

### C-6 · Gør research-fallback synlig
- **Filer/symboler:** `App/AgentInternetPayload.swift` (`AgentInternetRead.run`), `App/AgentInternetTools.swift` (`research`).
- **Ændring:** Returnér den faktisk brugte rute (PC/iPhone) i `AgentWebSources`, og lad `web_search`-kvitteringens tekst nævne den ("via iPhone — PC'en svarede ikke"), når fallback er sket.
- **Acceptkriterier:** Ved simuleret PC-forbindelsesfejl indeholder kvitteringen ruteoplysningen; ved direkte iPhone- eller PC-succes er teksten uændret.

### C-7 · PC-status med tidsstempel og udløb
- **Filer/symboler:** `App/API.swift` (`LiveAPI.health`), `App/Connections.swift` (PC-statuslinje), `App/ChatControls.swift` ("PC · offline"-logik), `App/PCChatOutbox.swift` (`confirmedOffline`).
- **Ændring:** Gem tidspunkt for seneste vellykkede `health()`; vis "PC forbundet · tjekket for X min siden" og behandl status ældre end en fast grænse (fx 2 min) som "ikke bekræftet" i stedet for "forbundet". Genvalider ved composer-åbning, når status er udløbet.
- **Acceptkriterier:** UI kan ikke vise "PC forbundet" på grundlag af et `health()`-svar ældre end grænsen; udbakke-beslutningen (`canQueuePC`) bruger samme friskhed.

### C-8 · Fjern MCP-omvejen for lokale værktøjer (eller begrund den)
- **Filer/symboler:** `App/PhoneAgentMCP.swift` (`PhoneAgentMCP.call`, `PhoneToolArguments`), `App/PhoneAgentCoordinator.swift` (execute-closure i `start`).
- **Ændring:** Kald `PhoneAgentTools.execute` direkte for iPhone-lokale værktøjer; behold MCP-transporten kun hvor en reel ekstern MCP-server er involveret. Saml argumentskemaet i `AgentToolSpec`, så der kun findes én kontrakt pr. værktøj.
- **Acceptkriterier:** (1) Ingen `MCP.Client` oprettes pr. værktøjskald på den lokale sti (målt i kode: ét kaldssted). (2) Kvitteringsindhold og -validering er uændrede på testpakken (`Tests/AgentPhoneMailTests.swift`, phone-agent-checks består).

### C-9 · Ærlig baggrundsforventning + fortsæt-knap ét sted
- **Filer/symboler:** `App/PhoneAgentCoordinator.swift` (baggrunds-/forgrundsobservers, `scheduleFollowUps`), `App/AssistantJobs.swift` (`followPC/followVideo`, `canResume`), `App/AgentTaskJourney.swift`.
- **Ændring:** Vis i opgavevisningen, at kørsel kræver åben app ("Fortsætter, når FadedAI er åben"), og saml genoptagelse af både agentopgaver (`.paused` med sikker grænse) og mediejobs (`.waiting`) bag samme "Fortsæt"-handling ved app-åbning.
- **Acceptkriterier:** Efter tvungen app-luk midt i en opgave tilbyder første skærm efter genåbning fortsættelse uden at brugeren skal finde opgaven frem; ingen opgave genoptager en ubekræftet skrivning automatisk (uændret sikkerhedskrav).

---

## 10. Hvad der ikke kunne efterprøves statisk

- Om de hardkodede ruter i praksis rammer rigtigt på rigtige brugerbeskeder (kræver kørsel/testpakke på enhed).
- Om specialistrouterens indlærte scorer forbedrer eller forværrer modelvalget over tid (kræver historik fra enhedens `UserDefaults`).
- PC-backendens egen værktøjs-/modellogik (kun iPhone-siden af `LiveAPI`/V2-protokollen er læst her).
- At de nævnte tests findes og passerer — de er citeret som acceptsteder, ikke kørt.


---

# Plan 11 · Chat-runde 01c — Analyse: Hukommelse, Medier i chat, Stemme, Godkendelser/Privatliv, Status/Dynamic Island

**Fase 1 — KUN analyse. Ingen kode er ændret.** Baseline læst som tekst i `~/workspace/fadedai-plan11/` (commit-stand som leveret 2026-12-26). Hver påstand har fil + symbol som bevis. Kaldere er efterprøvet med grep i `App/`, `Tests/`, `LabChecks/` og `EngineLab/`.

> **Ærlighed:** Kun statisk gennemgang. Intet er bygget, kørt eller enhedstestet i denne runde. Scores er statiske FØR-scores (0–100), ikke enhedsmålinger.

## FØR-scores (statisk)

| Område | Score | Kort begrundelse |
|---|---|---|
| Hukommelse / personlighed | **58** | Hukommelsen bruges beviseligt i prompten og kan ses/rettes/slettes pr. bot — men den er spredt på 3 lagre, kun maks. 2 punkter når prompten, og "Viden til denne agent" bruges slet ikke i den almindelige chat. |
| Medier i chat | **52** | Billeder virker ægte i tråden i `ChatView`; sang/video går via jobkort. Men `AgentPhoneChat` sender brugeren ud i sheets til billede, sang og klip, og video har ingen Ret-handling i tråden. |
| Stemme / filer | **62** | Ægte offline Whisper-diktering, turn-based håndfri samtale og klonede stemmer til oplæsning findes. Ingen realtidssamtale; afbrydelse med stemmen kun via headset + offline. |
| Godkendelser / privatliv | **38** | Delingsreglerne håndhæves af **ingen** afsendelsesvej (0 kaldere). Godkendelses-gateway er fail-closed, men standarden er "ikke tilgængelig". Per-bot-adskillelse er reel for hukommelse/værktøjer, men ikke for fælles ønsker og medielinks. |
| Status / Dynamic Island | **48** | Alle ønskede tilstande findes som typer, og maskotten ER i Dynamic Island. Men maskotfiguren vises også inde i appen (statusboble + svarportræt), og tilstanden *sovende* bruges aldrig af et kaldested. |

---

## 1. Hukommelse / personlighed

### Hvad gemmes, og hvor — tre adskilte lagre

| Lag | Bevis | Indhold | Lagring |
|---|---|---|---|
| Gemte punkter | `App/AgentMemory.swift` · `AgentMemory.Item`, `AgentMemory.Store` | Brugerudsagn/noter, maks. 1.200 tegn, maks. 300 punkter | Én JSON-fil pr. bot: `FadedAI/AgentMemory/<botID>.json`, `.completeFileProtection` |
| Faste ønsker | `App/AgentPersonalPreferences.swift` · `AgentChatPreferences` | "Husk at …"-ønsker fra chatten, maks. 8 pr. ejer, maks. 240 tegn | `UserDefaults`, nøgle pr. bot **plus et fælles (nil-bot) lager** |
| Privat viden | `App/AgentPersonality.swift` · `AgentPrivateKnowledge.Book` | Titel + nøgleord + detalje, maks. 24 noter | Én fil pr. bot: `private-agent-knowledge/<botID>.json` (via `AgentPrivateKnowledgeStore` i `App/AgentPersonalityView.swift`) |

Dertil kommer to personlighedssystemer ved siden af hinanden — se fund H4.

### Fund

**H1 — MELLEM: "Hvad ved min bot om mig?" findes ikke som én flade.**
Der findes ingen samlet visning med det navn eller den funktion. Det nærmeste er `AgentMemoryView` (`App/AgentMemoryView.swift`), titel "\(bot.name)s hukommelse", åbnet via `AgentMemory.command` i `App/AgentChatSending.swift:427` ("vis din hukommelse" m.fl.). Den viser kun lag 1 + en **skrivebeskyttet** liste over lag 2 ("Faste ønsker fra profilen", kun `Text(entry.value)`). Lag 3 ligger et helt andet sted: `AgentPrivateKnowledgeView` under `AgentPersonalityView` → "Viden til denne agent". Brugeren skal lede tre steder for at se alt, botten ved.

**H2 — POSITIVT, beviseligt: hukommelsen bruges i løkkens prompt — den er ikke kun en visning.**
`App/AgentChatSending.swift:656`: `OrdinaryAgentMemory.context(botID:question:threadID:)` hentes ved afsendelse, og `AgentChatSending.swift:665` pakker `memory.instructions` ind i prompten via `AgentModelContract.pack` (id `"memory"`), sammen med `"wishes"` (`AgentChatPreferences.instructions`, linje 548), `"agent-settings"` (linje 663) og `"identity"` (linje 553/669). Svar kan efterprøves bagefter: `AnswerBasisView` (`App/AgentMemoryView.swift`, "Hvad bygger svaret på?") viser kun punkter, der reelt stod i `turn.memorySources`.

**H3 — MELLEM: kun en brøkdel af hukommelsen når nogensinde prompten.**
`AgentMemory.Context.promptItems` = `items.prefix(2)` (`App/AgentMemory.swift`), og hvert punkt afkortes til 250 tegn i `Context.instructions`. Udvælgelsen er ord-overlap (`AgentMemory.candidates`, stopordsliste) + Wax-søgning i `OrdinaryAgentMemory.context` (`App/AgentMemoryView.swift:10`) — ingen semantisk rangering i dette lag. Med 300 tilladte punkter er det reelt kun de 2 bedste ord-træf, der tæller.

**H4 — MELLEM: tre parallelle personligheds-/stil-systemer, alle pakket i samme prompt.**
1. `AgentPersonality.Settings` (stil: varm/direkte/nysgerrig/legende + fri tekst + followUp), `UserDefaults`-nøgle `fadedai.agent.personality.v1.<bot>` — `App/AgentPersonality.swift`.
2. `AgentBehaviorSettings` (tone/længde/initiativ/checkWork + fri tekst), nøgle `agent.behavior.v1.<bot>` — `App/AgentPersonalPreferences.swift`.
3. `AgentChatPreferences`-ønsker (lag 2 ovenfor).

I `AgentChatSending.swift:663-669` pakkes både `AgentBehaviorSettings.load(bot.id).prompt` (som `required: true`) **og** `personalityInstructions` (`AgentPhoneChat.personalityInstructions` i `App/AgentPersonalityView.swift:52`, bygget af system 1) ind i samme prompt. To uafhængige tone-vælgere kan derfor modsige hinanden, og intet sted forklares brugeren, at der findes to. Det strider mod reglen om ingen parallelle implementeringer af det samme.

**H5 — KRITISK (for forventningen): "Viden til denne agent" bruges ikke i den almindelige chat.**
`AgentPrivateKnowledge.Book.context(for:message:localConversation:)` har præcis **én** kalder i hele `App/`: `AgentKnowledgeConversationView.send()` i `App/AgentPersonalityView.swift:301`, med `localConversation: true` hårdkodet — altså kun i den separate, flygtige "Privat samtale på iPhone"-visning, som slettes ved lukning. I hovedløkken (`AgentChatSending`) findes intet kald. En bruger, der skriver en note under "Viden til denne agent", får ingen effekt i sine normale samtaler med botten.

**H6 — LAV: personlighed er ren prompt-tekst; én del har slet ingen prompt-effekt.**
`AgentPersonality.Style.instruction` er en tekststreng, der flettes ind i `AgentPersonality.instructions(...)` — reel, men blød effekt (ingen måling, ingen håndhævelse). `.profile`-stilen er cirkulær: "Lad din gemte personlighed og dine træk styre tonen naturligt." `Settings.followUp` påvirker ikke prompten overhovedet; den styrer kun en genvejsknap (`AgentPersonalityView.personalFollowUp`, `App/AgentPersonalityView.swift:56`).

**H7 — POSITIVT: brugerens kontrol over lag 1 er stærk og ærlig.**
I `AgentMemoryView` kan brugeren: slå brug fra (`Snapshot.enabled`), sætte på pause pr. tråd (`AgentMemory.ThreadPause`, nøgle `"<botID>:<sessionID>"`), rette et punkt på stedet (`Store.update` bevarer id/kilde, bump'er version), glemme enkeltpunkter eller valglister med bekræftelse (`AgentMemoryForgetSheet`), eksportere valgte punkter (`AgentMemoryExportSheet`), se "Hvorfor husker du det?" (`AgentMemory.whySaved`) og se punkter >90 dage til gennemgang uden automatisk sletning. Slettede punkter bevares bevidst ikke i nogen fortrydelses-cache.

**H8 — MELLEM: lag 2 (ønsker) kan ikke rettes/slettes fra hukommelsesvisningen.**
I `AgentMemoryView` er ønsker kun tekst. Ret/slet findes kun som chat-kommandoer (`AgentChatPreferences.command`: "glem mine præferencer" / "glem de fælles ønsker", `App/AgentPersonalPreferences.swift`) eller som stilvalg i `AgentSkillsView` (`StyleChoice`). Funktionerne `replace`/`remove`/`clear` i `AgentChatPreferences` har ingen kalder i hukommelsesvisningen.

**H9 — LAV: `AssistantContextStore` er ikke hukommelse.**
`App/AssistantContextStore.swift` + `App/AssistantContextSources.swift`: en flygtig (kun RAM) "arbejdsvalg"-ledger (`AssistantWorkingContext`: sang/billede/klip/dokument/projekt), der vedhæfter det valgte resultat til næste besked. Eneste kilde i `AssistantContextSources.swift` er `SongStudioSession.assistantContext`. Navnet inviterer til at forveksle den med hukommelse; det er den ikke.

**H10 — LAV: `PersonalHubRecall` er manuel, ikke automatisk.**
`PersonalHubRecall.matches` har én kalder: `PersonalHubSearchView` (`App/PersonalHubSearchView.swift:22`). I chatten fører `PersonalHubRecall.command` ("find i mine ting …") til et separat søgeark (`AgentChatSending.swift:458` → `.personalSearch`). Intet fra hubben injiceres automatisk i prompten.

---

## 2. Medier i chatten

### Sådan genereres og vises de tre typer

| Type | Generering fra chat | Visning i tråden | Handlinger i tråden |
|---|---|---|---|
| Billede (hovedchat) | `ChatView.generateChatImage(onPC:)` i `App/ChatTransport.swift:702` — iPhone-model eller PC via `LiveAPI.v2GenerateImage`; revision via `ChatImageRevision.render` (`App/ChatImageRevision.swift`) | `ChatTurn` med `imageName` i samme tråd | "Ret i chat", Del (`ShareLink`), Slet — `App/ChatMessageRow.swift:339-364` |
| Billede (botchat) | `AgentImageWorkbench.createImage` (`App/AgentImageWorkbench.swift`) | `PrivateChatTurn` med `imageName`; `generatedImage(_:)` i samme fil | "Ret i chat", "Hent" (`ShareLink`), Slet (`AgentResultDeletion`) |
| Sang / video | `ChatMediaKind.detect` (regex på beskedstart: lav/skab/generer + sang/video) → `handleMediaJob` i både `ChatView` (`App/AssistantJobsView.swift`) og `AgentPhoneChat` → `AssistantJobs.startMedia` (`App/AssistantJobs.swift:191`) | Jobkort `ChatMediaResult` indlejret i tråden (`App/ChatMessageRow.swift:141-142`) | Afspil, Del ("Hent en kopi"), Slet fra iPhone / Slet fra PC, Stop, "Hent PC-status" (`ChatMediaResult` i `App/AssistantJobsView.swift`) |
| Sang-revision | `SongRevisionChat.reviseSong` (`App/SongRevisionChat.swift`) — bas-justering lokalt (`SongRevisionAudio.adjust`) eller remix via `PhoneSongStudio.create` / `LiveAPI.createSong` | **Ikke i tråden** — se M2 | I arket: Hør original/ny version, Sammenlign lydmålinger, Hent, "Ret videre i denne version" |
| Gaming-klip | `GamingClipChat` + `GamingClipRevision` (`App/GamingClipChat.swift`) | **Ikke i tråden** — se M2 | I arket: forslag → forhåndsvisning → "Gem som ny version", Del, før/efter, kapitler, højdepunkter |

### Fund

**M1 — MELLEM: to chats, to forskellige billedflow.**
I `ChatView` bliver billedgenerering i tråden. I `AgentPhoneChat` genkendes et billedønske i `send()` og rutes til `interactiveTool = .images(...)` (`App/AgentChatSending.swift:93`), som åbner `AgentImageWorkbench` som ark (`App/AgentPhoneChat.swift:552`). Resultatet *kommer* tilbage i tråden via `created`-callback, men selve arbejdet foregår uden for samtalen. Brugeren oplever to forskellige adfærd for samme handling.

**M2 — KRITISK (for chat-ambitionen): sang-revision og klipredigering forlader altid chatten.**
`SongRevisionChat` — trods navnet "Ret sangen i chat" — præsenteres kun som `.sheet`: `App/SongStudioView.swift:219` og `App/SongActivityLink.swift:210`. `GamingClipChat` åbnes kun via ark/navigation: `App/AssistantArtifactEditor.swift:18`, `App/GamingClipsView.swift:149`, `App/GamingContinuations.swift:47`. Også den "smarte" vej — `AgentPhoneChat.handleWorkingRevision` (`App/AssistantArtifactChat.swift`) for sang/klip/projekt — ender i `artifactRevision`, der åbner `AssistantArtifactEditor`-arket. Der findes ingen vej, hvor en sang- eller klipændring udføres og vises som en almindelig besked i tråden.

**M3 — MELLEM: video i tråden kan ikke rettes.**
`ChatMediaResult` (`App/AssistantJobsView.swift`) tilbyder for video kun Afspil / Del kopi / Slet / Stop. Ingen "Ret i chat", ingen variationer. Billeder har Ret; sang har Ret (men i ark, jf. M2); video har intet.

**M4 — LAV: "Variationer" findes kun ét sted — og ikke i tråden.**
Knappen "4 forslag" findes kun i `AgentImageWorkbench` (`App/AgentImageWorkbench.swift`, `generate(4)`). I tråden er den eneste vej til en variant "Ret i chat" → ny version (`ChatImageRevision.reviseSelectedImage`, originalen bevares, `imageParentName` sættes). Der er ingen variationshandling på et resultat i nogen af de to chats.

**M5 — LAV: medie-genkendelse er skrøbelig regex.**
`ChatMediaKind.detect` (`App/AssistantJobRecord.swift:111`) kræver, at beskeden *begynder* med lav/skab/generer/tegn/komponér + et medieord. "Kan du lave billedet om til en sang?" eller ønsker midt i en sætning opdages ikke og falder igennem til almindeligt tekstsvar.

**M6 — POSITIVT: arbejdsvalg-mekanismen binder resultat og næste besked sammen.**
`AssistantContextStore.publish` kaldes ved valg af billede/sang/klip (`ChatImageRevision.selectImageForRevision`, `GamingClipChat.onAppear`, `SongRevisionChat.onAppear`), vises som `AssistantContextBadge` over composer (`App/AgentChatContent.swift:322`), og `handleWorkingRevision` fortolker næste besked ("ret den", "forrige version", "sammenlign") mod det valgte resultat. Det er den reelle bro mellem studierne og chatten — når den bruges, jf. M2.

---

## 3. Filer / kamera / mikrofon / stemme

### Fund

**S1 — POSITIVT: diktering er ægte og offline.**
`AgentWhisper` (`App/AgentVoiceInput.swift`): Whisper.cpp-modeller (base/small/dansk) med SHA-256-tjek ved hentning (`AgentWhisper.install` + `publishVerifiedDownload`), lokal transskription (`transcribeSegments`, maks. 45 sek., stilhed under −60 dBFS afvises af `hasMicrophoneSignal`). Apple-diktering findes parallelt (`appleDictation` i `App/AgentPhoneChatVoice.swift:dictateWithApple`). Tilstandsmaskinen `ChatWhisperInput` (idle/starting/recording/transcribing) fletter deltekst ind uden at overskrive brugerens egne rettelser, med fortryd (`AgentDictationUndo`).

**S2 — MELLEM: stemmesamtalen er turn-based, ikke realtid.**
`AgentPhoneChat.startHandsFree` / `listenHandsFree` (`App/AgentPhoneChatVoice.swift`): lyt (Apple eller Whisper) → stilhedspause på 1,4/2,5/4 sek. (`voicePauseSeconds`) → `send()` → svar læses op (`readReply`) → lyt igen. Der er ingen streaming-samtale, ingen samtidig tale/lytning på højttaler. Afbrydelse sker med knappen "Min tur" (`interruptHandsFree`, annullerer kørende svar) — eller med stemmen **kun** i headset + offline-tilstand: `AgentHeadsetInterruption.mayListen` (`App/AgentVoiceInput.swift`) kræver `privateOutput` (headphones/Bluetooth) og `whisper.headsetEnabled`.

**S3 — POSITIVT: klonede stemmer bruges reelt til oplæsning.**
Oprettelse: `VoiceCloneCreationView` → `ClonedVoiceManager.create(name:reference:)` (`App/ClonedVoiceManager.swift:63`) gemmer `ClonedVoice`-betingelser (`voice.safetensors`) pr. stemme. Valg: `AgentVoicePackSection` i `App/AgentVoicePicker.swift`. Oplæsning: `ClonedVoiceManager.audio(text:id:language:)` kaldes fra `App/AgentVoiceDownload.swift:523` (downloadede stemmepakker), og `readReply` i `App/AgentPhoneChatVoice.swift` vælger i rækkefølgen: downloadet/klonet stemme (`DownloadedAgentVoice.selected` → `kokoro.playDownloaded`) → PC-stemme (`AgentPCVoice` → `LiveAPI.agentPCVoiceClip`) → Apple-systemstemme (`AgentVoiceSelection.resolve`). Klonede stemmer kan **ikke** synge her — de går kun til tale-oplæsning (sangstemmer er en separat sag fra Sangstudie-runden).

**S4 — MELLEM: kamera i botchatten forlader tråden.**
I `ChatView` er kameraet indbygget: `CameraGuideCapture` som `fullScreenCover` (`App/ChatView.swift:375`) med foto iscenesat i composer (`stagedPhoto` i `App/ChatComposer.swift:216`). I `AgentPhoneChat` fører et kamerakommando til `interactiveTool = .cameraGuide(...)` (`App/AgentChatSending.swift:88`) → separat `CameraGuideView`-ark (`App/AgentPhoneChat.swift:524`).

**S5 — POSITIVT: vedhæftninger findes i begge chats, med forhåndsvisning før afsendelse.**
`ChatView`/`ChatComposer`: foto (`PhotosPicker`, `pickedPhoto`), kamera, dokument (`fileImporter` med `AgentDocumentIndex.localTypes`), note- og citatuddrag (`attachedNote`/`attachedQuote` med `ChatExcerptChip`). `AgentPhoneChat`: "Vedhæft fra Filer" + "AI'ens dokumenter" (`App/AgentChatContent.swift:393-397`), foto via `sendPhoto` (`App/AgentChatSending.swift:82`). Vedhæftet materiale vises som chip over skrivefeltet og sendes først ved Send.

**S6 — LAV: tre stemme-relaterede indstillingsflader overlapper.**
Stemme vælges i `AgentVoicePicker` (pr. bot), i `AgentVoicePackSection` (pakker/kloner, også genbrugt i `SettingsOverview`), og PC-stemmer hentes live fra `LiveAPI.agentPCVoices`. Samme valg kan foretages flere steder; der er én lagringsvej (`AgentVoiceSelection.save` → `VillageBot.voice` + `PhoneModels.agentVoiceKey`), så det er en UX-uklarhed, ikke datakonflikt.

---

## 4. Godkendelser og privatliv

### Fund

**G1 — KRITISK: delingsreglerne håndhæves af ingen. "Del aldrig" stopper intet.**
`ClaudeSharingBook.decision(forContact:)` (`App/ClaudeSharing.swift:58`) har **0 kaldere** i hele repoet — grep over `App/`, `Tests/`, `LabChecks/`, `EngineLab/` finder kun selve definitionen. `ClaudeSharingBook`/`ClaudeSharingStore` refereres uden for `ClaudeSharing.swift` kun ét sted: en "fil kan ikke læses"-tjekliste i `App/ClaudeFunctionsHubView.swift:25`. Koden siger det selv ærligt to steder:
- `ClaudeSharing.swift` (filhoved): "beslutningsfunktionen herunder er færdig, men ingen afsendelsesvej kalder den endnu".
- `ClaudeSharingRulesView`: "Reglerne gemmes kun som ønsker. De kan endnu hverken godkende eller blokere en deling."
- Hub-linket: "Delingsregler · kun noter" / "Reglerne styrer endnu ikke afsendelse" (`ClaudeFunctionsHubView.swift:52`).

Reglerne (`.automatic` / `.askFirst` / `.never`, standard `.needsApproval` ved ingen regel) er altså ren visning + lagring i `sharing-rules.json`.

**G2 — MELLEM: relationsnoterne bruges heller ikke af de systemer, kommentaren lover.**
Filkommentaren i `ClaudeSharing.swift` siger, at `ClaudeRelationsBook` "bruges af mail/kalender/landsby med kildehenvisning". Grep viser: `notes(forContact:)` kaldes kun af `ClaudeRelationsView` selv (samme fil). Ingen mail-, kalender- eller landsbykode læser `contact-notes.json` til beslutninger — kun hubbens læsbarhedstjek (`ClaudeFunctionsHubView.swift:26`) kender filen.

**G3 — MELLEM: godkendelses-gatewayen er fail-closed, men standarden er "utilgængelig".**
Protokol: `ClaudeApprovalGateway` (`App/ClaudeProactive.swift:356`). To implementationer:
- `ClaudeUnavailableApprovalGateway` — svarer altid `.unavailable(...)`. Det er **standarden** i `ClaudePreparedResultsView` (`approvalGateway`-feltet, `ClaudeProactive.swift:473`) og dermed i hub-visningen.
- `ClaudeChatReviewGateway` — sættes kun ét sted: `App/AgentPhoneChat.swift:420`, ved visning af forberedte resultater i den chat. Den accepterer kun handlinger af typen `.openContent`, kræver matchende bot + session + udløb + genberegnet fingeraftryk (`ClaudePreparedResult.computeFingerprint`), og afleverer til chat-gennemgang — den udfører aldrig selv noget.

Selve ja-vejen i `ClaudePreparedBook.acceptanceBlock` er grundig (bot-binding, udløb, data-integritet, idempotent `markHandedOff`). Men uden for den ene chat kan et ja ikke afleveres nogen steder: godkendelse er reelt en indbakke med kvitteringer, ikke en udførelsesvej. Live Activity tæller dog ventende godkendelser (`approvalsPending` i `RenderActivity.swift`, se afsnit 5).

**G4 — POSITIVT: per-bot-adskillelse er reel, hvor det gælder hukommelse og værktøjer.**
- Hukommelse: fil pr. bot (`AgentMemory.Store.botID`); fremhævede kilder fra en anden bot vises som "slettet/utilgængelig", aldrig som indhold (`AgentMemoryView.missingHighlights`).
- Privat viden: fil pr. ejer + `Book.verified(for:)` ejer-tjek.
- Forbindelser: `AgentConnectionAccess.Grant` er nøglet på `owner`; `guidance` siger udtrykkeligt "Andre AI'er får ingen adgang"; `select` afviser Lumi og kræver `PhoneAgentToolAccess.allowed("connected_read", owner:)`.
- Værktøjer: `PhoneAgentToolAccess.policy(owner:)` (`App/PhoneAgentTools.swift:490`) gemmer afviste grupper/værktøjer pr. bot i `UserDefaults`.
- Forberedte resultater: `acceptanceBlock` blokerer ved bot-mismatch (`.botMismatch`).

**G5 — MELLEM: tre steder er adskillelsen bevidst porøs.**
1. **Fælles ønsker:** `AgentChatPreferences.entries(for:)` slår bottens ønsker sammen med det fælles nil-bot-lager. Et ønske gemt "til alle mine agenter" gælder alle — efter design, men det betyder, at per-bot-privatliv ikke er absolut.
2. **Medielinks:** `PersonalMediaLink.Store` er én global fil (`FadedAI/media-links.json`) for alle bots; adskillelsen er kun et `botID`-felt i posten, ikke pr.-bot-lagring.
3. **Hub-søgning:** `PersonalHubRecall.matches(..., botID: nil)` (tilstanden "alle agenter" i `PersonalHubSearchView`) søger på tværs af bots.

**G6 — LAV: `TeamChatPolicy` handler ikke om privatliv mellem bots.**
`App/TeamChatPolicy.swift` er holdchat-logik: `TeamRound.run` (find → udkast → kontrol → ret, med `presentsExecution`-vagt mod påståede handlinger uden kvittering), `contribution`-dedup og `ChatRequestPolicy` (hvad der må slås op offentligt). Den adskiller ikke data mellem bots; den forhindrer holdmedlemmer i at gentage hinanden og i at påstå udførte handlinger. Navnet lover mere privatliv, end filen leverer.

---

## 5. Status og Dynamic Island

### Fund

**T1 — FAKTA: `RenderLiveActivity.swift` indeholder ingen figur.**
Filen (64 linjer) indeholder kun `LiveObservation` (friskhedsvinduer) og `RenderWork` (konvertering af video- og Code Bot-jobs til `RenderActivityAttributes.ContentState`). Maskotten kommer fra en anden fil: `RenderActivity.swift` · `RenderLiveActivity.withPortrait(_:figure:)` / `portrait(for:)` komprimerer et portræt (72/56/40 px, JPEG ≤1.850 bytes) til `ContentState.portraitJPEG`. Figurkilden er `@AppStorage("fadedai.mascot.status.v1")` (standard `"youngYN"`) eller — ved præcis én anden bot som ejer — `VillageCharacterCatalog.indexedFigure(for:)`.

**T2 — POSITIVT: maskotten ER i Dynamic Island, med de rigtige flader.**
`Widgets/FadedAIWidgets.swift` · `RenderingWidget`: portrættet vises i Dynamic Island `compactLeading` (28 px), `minimal` (17–19 px, med fremdriftsring) og udvidet `.leading` (44 px), samt på låseskærms-banneret. Flader (`RenderActivityAttributes.Surface`): cast, assistant, song, image, localVideo, download — med faser som "Skriver svar", "Arbejder på din opgave", "Afventer din godkendelse" (med `approvalsPending`-tal), sang klar/færdig, modelhentning. Ingen opgavetekst/navne/værktøjsinput sendes til aktiviteten (eksplicit kommentar i `RenderActivityMonitor.currentWork`).

**T3 — KRITISK (mod maskot-reglen): figuren vises også inde i appen — to steder.**
Reglen: maskotten må KUN være i Dynamic Island, ingen badge i app-hjørner.
1. **Statusboblen:** `FadedStatusBubble.portrait` (`App/FadedVisualRound.swift:515`) tegner maskotfigur/YoungYN — inkl. animeret klip ved `.working`/`.ready` (`FadedMascotClipView`, "arbejder"/"tommel-op") — i `ChatView`-overskriften (`chatStatusBubble`, `App/ChatView.swift:249`), i `AgentPhoneChat`s værktøjslinje (`.principal`, `App/AgentPhoneChat.swift:369`), på `HomeView` og flere specialskærme.
2. **Svarportrættet:** `ChatReplyPortrait` (`App/ChatMessageRow.swift:196`) tegner `FadedMascotFigureView(figure:size: 36)` ved **hvert** svar fra hovedbotten i tråden. Kommentar i koden: "Static portraits only. The live status pill owns animation, never old replies." — statisk, men stadig en figur i appen uden for Island.
Delvis formildning findes kun i FADED-temaet: i `FadedStatusBubble.body` skjules portrættet, når `inline && ChatIslandStatus.shared.hasPortrait` (dvs. når Live Activity med portræt reelt er aktiv). I andre temaer, og for svarportrættet, gælder skjulningen ikke. Hertil kommer `MuseIllustratedHeader` (`App/Components.swift:369`) med figur-poser på ~20 skærme (musik/film/arkade/pc m.fl.) — illustrationer, ikke statusmaskot, men visuelt samme figur uden for Island.

**T4 — MELLEM: alle tilstande findes som type — men *sovende* bruges aldrig, og chat-boblen bruger kun få.**
`FadedStatusBubble.Tone` (`App/FadedVisualRound.swift:441`) har alle de ønskede: `.working, .ready, .waiting, .music, .film, .arcade, .pc, .offline`, og `Tone.mascotState` mapper dem komplet til `FadedMascotState` (arbejder/faerdig/musik/film/arkade/pc/sovende). Men grep over alle `FadedStatusBubble(...)`-kaldesteder viser:
- Chat (`ChatView.chatStatusBubble`): kun Arbejder… / Dikterer… / Færdig / Klar.
- Musik/film: kun `HomeView.status` (`App/HomeView.swift:814`) — ikke i chatten.
- Arkade: kun `ArcadeHighlights.swift:80`. PC: kun `BotComputerView` + `HomeView`.
- **`.offline` (→ sovende) kaldes af ingen visning** — den optræder kun i indstillingernes forhåndsvisning, hvor `Tone.allCases` gennemløbes (`App/SettingsOverview.swift:618`). Sovende-tilstanden er dermed død i praksis, både i app og i Live Activity (ingen Surface/fase for hvile).

**T5 — MELLEM: `AssistantJobsView` er to forskellige ting afhængigt af bot.**
`App/AssistantJobsView.swift`: for alle bots undtagen Lumi er `body` kun `PhoneAgentTaskButton` (delegerer videre); den rige visning (`legacyBody` med arbejdsrumsjob) vises kun for Lumi. Den reelle samlede oversigt er `UnifiedTasksView` (samme fil): chat-job (sang/video), arbejdsrumsjob og sangkatalog flettet, med tilstandene working/queued/waiting/failed/completed/stopped, afspil/stop/genoptag og opdatering hvert 5. sek. Navnet `AssistantJobsView` lover den samlede visning, men leverer den kun til én bot.

**T6 — LAV: `AgentTaskJourneyView` er ikke en generel opgave-rejse.**
Trods navnet er `App/AgentTaskJourneyView.swift` udelukkende retur-flowet ("Tag dig af returen": find ordre i Gmail → læs returvejledning → gør svar klar → følg op), åbnet som `.taskJourney` fra chatten (`App/AgentPhoneChat.swift:532`). Der findes ingen tilsvarende trin-visning for almindelige opgaver; deres rejse ses kun som status i `UnifiedTasksView`/`ChatMediaResult`.

**T7 — POSITIVT: statusærlighed er tænkt ind.**
`ChatView.chatStatusBubble` viser "Arbejder…" kun mens `task != nil` reelt kører; diktering får sin egen tekst; "Færdig" kræver et bekræftet svar i samme samtale og forsvinder efter 6 sek. `RenderActivityMonitor` fornyer aldrig en Live Activity på gamle data (`LiveObservation.fresh`, 45–50 sek. vinduer; forældede aktiviteter markeres stale i widgetten).

---

## Død-kode-liste (efterprøvet med grep)

| Symbol | Fil | Bevis for "død" |
|---|---|---|
| `ClaudeSharingBook.decision(forContact:)` + `ClaudeSharingDecision` | `App/ClaudeSharing.swift:58` | 0 kaldere i `App/`, `Tests/`, `LabChecks/`, `EngineLab/` — kun definitionen findes. Hele håndhævelsen er ubrugt (se G1). |
| `ClaudeRelationsBook.notes(forContact:)` / `.contacts` som beslutningsdata | `App/ClaudeSharing.swift:173` | Eneste kalder er `ClaudeRelationsView` i samme fil; de lovede forbrugere (mail/kalender/landsby) findes ikke som kaldere (se G2). |
| `FadedStatusBubble.Tone.offline` → `FadedMascotState.sovende` | `App/FadedVisualRound.swift:442,476` | Intet `FadedStatusBubble(...)`-kaldested i `App/` sender `.offline`; kun `SettingsOverview`s allCases-forhåndsvisning viser den (se T4). |
| `AssistantContextStore.append(to:)` | `App/AssistantContextStore.swift:23` | 0 kaldere; kaldsteder bruger `AssistantWorkingContext.append(to:)` direkte på det hentede kontekstobjekt (`AgentChatSending.swift:612`, `ChatTransport.swift:505`). |
| `AgentPrivateKnowledge.Book.context(...)` i hovedchatten | `App/AgentPersonality.swift:102` | Ikke død som funktion (1 kalder), men død i den sammenhæng, brugeren forventer: eneste kalder er den flygtige private samtale (se H5). |

Ikke død, mod forventning — efterprøvet levende: `AgentMemory.Context.instructions` (kaldes via `AgentChatSending:665`), `AgentPersonality.instructions` (via `personalityInstructions` + `CreativeProjectView`), `PersonalHubRecall.matches` (via `PersonalHubSearchView`), `RenderWork` (via `RenderActivity.Snapshot.jobs`, `RenderWork.init(video:)`/`init(code:)`), `ClaudeChatReviewGateway` (via `AgentPhoneChat:420`), `SongRevisionChat` (via 2 ark-kaldesteder), `GamingClipChat` (via 3 kaldesteder).

---

## Samlet billede

Fundamentet er stærkere end sit rygte på hukommelse (H2, H7) og stemme (S1, S3), og svagest præcis dér, hvor tidligere runder fandt hullerne: delingsregler uden håndhævelse (G1) står uændret, og maskot-reglen er kun overholdt i Dynamic Island, ikke i selve appen (T3). De tre gennemgående mønstre til Fase 2:

1. **Parallelle systemer:** 3 hukommelseslagre (H1), 3 personlighedssystemer (H4), 2 chatflader med forskellig medieadfærd (M1, S4).
2. **Færdig kode uden kobling:** delingsbeslutning (G1), relationsnoter (G2), privat viden i hovedchat (H5), sovende-tilstand (T4).
3. **Chatten forlades ved de tunge medier:** sang-revision og klip (M2) og botchattens billedarbejde (M1) sker i ark, ikke i tråden.


---

# Plan 11 · Chat — Fase 1B: Dybdeanalyse af værktøjsopkald og værktøjsbrug

**Status: KUN analyse, målarkitektur og revideret plan. Ingen kode er ændret, ingen gren er oprettet, intet er pushet.**
**Metode:** Statisk kodegennemgang af baseline 07fbee5 i `~/workspace/fadedai-plan11/` + Fase 1-materialet (01a/01b/01c/02) + verificerede offentlige kilder til sammenligningen. Intet er bygget, kompileret eller testet på enhed.

---

## 0. Kort dom — hvad vi mener om værktøjsopkald og brug i dag

**Bevisførelsen er bedre end værktøjsvalget.**

FadedAI har en usædvanlig stærk journal-, kvitterings- og godkendelsesdisciplin: Kun verificerede kvitteringer tæller som bevis, skrivninger har checkpoints, dubletter blokeres, og et svar må ikke kaldes kontrolleret færdigt uden dækning. Det er reelt foran den almindelige agentpraksis.

Men selve værktøjsvalget er **overstyret, fragmenteret og kontraktløst**:

1. Modellen er det sidste og svageste beslutningsled. Før den spørges, har deterministiske klassifikationer, regex-/formregler, seedede kald og hardkodede `pending`-ruter ofte indsnævret eller afgjort udfaldet.
2. Der er ikke ét værktøjskatalog, men **50 statiske værktøjsnavne** fordelt på hovedkataloget, legacy-kataloget og et tredje navnesæt i legacy-stien — plus dynamiske brugerbyggede værktøjer, som ingen model-løkke kan nå.
3. Der findes **intet typet parameterskema i den centrale `AgentToolSpec`**. Kontrakten er spredt over summary-fritekst, `PhoneAgentTools.validate` og MCP-lagets `PhoneToolArguments`. Modellen får derfor oftest navne og korte beskrivelser, ikke en fuld kontrakt.
4. Hovedløkken kan kun kalde **ét værktøj pr. modeltur**. Uafhængige opslag koster hver sin fulde inferens.
5. Fejl gives kun i begrænset omfang tilbage til modellen som et struktureret, rettbart resultat. De fleste reparationsfejl bliver til interne tilstande eller modelrettede `exchanges`; brugeren ser typisk først noget, når opgaven stopper.
6. MCP bruges som en **in-process omvej pr. kald** med ny klient og `listTools()` hver gang. Det giver et tredje skemalag og overhead, men ingen ekstern interoperabilitet på den lokale sti.

Den ambitiøse konklusion er derfor ikke “giv modellen alle 33 værktøjer med fulde skemaer og håb”. Det er:

> **Ét kanonisk katalog, ét fuldt skema pr. værktøj, modellen vælger — men lokalt gennem et kort domæneindeks og små fuldskema-sæt; deterministiske regler må kun være sikkerhedsfiltre eller navngivne bevis-fuldførelser; fejl, rute og værktøjsaktivitet skal være strukturerede data, som både modellen og chat-UI’et kan bruge.**

---

## 1. De vigtigste tal

| Mål | Tal | Forklaring |
|---|---:|---|
| Hovedkatalog `PhoneAgentTools.specs` | **33** | 28 egne + 5 Page-værktøjer fra `AssistantPageTools.specs` |
| Legacy-katalog `AssistantToolCatalog.ID` | **20** | Eksekveres af `AssistantToolRuntime`; budget i `AssistantToolLoop` er 3, eller 5 ved lokalt arbejdsrum |
| Ekstra navne i legacy-stien | **3** | `AgentLocalTool`: `calculator`, `date`, `calendar` |
| Unikke statiske navne i alt | **50** | 33 A + 16 B-kun + 1 C-kun (`calendar`) |
| Navne i både A- og B-katalog | **4** | `workspace_list`, `workspace_read`, `web_search`, `run_javascript` |
| Navne der kan kaldes i begge løkker | **6** | De 4 ovenfor + `calculator`/`date` via `AgentLocalTool` |
| Kun hovedløkken kan kalde | **27 navne** | Af de 50 statiske navne |
| Kun legacy-stien kan kalde | **17 navne** | 16 B-kun + `calendar` |
| Reelt distinkte handlingsklasser | **46–47** | Efter sammenlægning af `save_note`/`document_create`-klassen, `workspace_read_many`/`workspace_read` og `calendar`/`calendar_list`; de to metaværktøjer bør sikkerhedsmæssigt ikke slås sammen uden videre, fordi `find_tools` udvider adgang, mens `tool_help` kun beskriver allerede tilladte værktøjer |
| Brugerbyggede værktøjer | **Ukendt antal; 0 model-nåbare** | `AgentBuiltTools` er PC-runtime-data og kun en UI-model/view i appen |
| Approval i hovedkataloget | **7 af 33** fast + `web_search` betinget i research-tilstand | Skriveværktøjer med approval: kalender, påmindelse, pakkeopfølgning, opfølgning og 3 Page-skrivninger |
| Skriveværktøjer i hovedkataloget | **10 af 33** | Ikke alle har approval; fx `document_create`, `memory_remember` og `run_javascript` har ikke `approval: true` i spec’en |
| Typisk katalog efter `taskCatalog` | **27** under rapportens standardantagelser | 33 − 5 Page-værktøjer − `connected_read`, når ingen Page-opgave eller bevilget forbindelsestjeneste er aktiv |
| Typisk katalog efter løkkens `scoped()` | **19–23** | Scenarieafhængigt; se §4 |
| Værktøjer modellen kan vælge i sang-scenariet | **0** | Beskeden forbruges af `handleMediaJob`, før agentløkken nås |
| Værktøjer der kan åbne et spil | **0** | Hverken hoved- eller legacy-katalog har et `open_game`/Arkade-handoff |

### Standardantagelser for katalogtal

iPhone-rute, almindelig ikke-Lumi-bot, ingen delt fil/foto, ingen recipe/metode, ingen Page-anmodning, ingen grupper slået fra i `AgentToolPolicy`, og både web og mail tilgængelige på telefonen. Ændres en antagelse, ændres tallet efter reglerne i §4.

---

## 2. Komplet værktøjsinventar

### 2.1 Kontraktens grundproblem

`AgentToolSpec` i `Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentRecord.swift` har kun bl.a. `name`, `summary`, `changesData`, `approval`, `replaySafe`, `inputSources`, `textFields` og `allowsEmptyQuery`. Den har **ikke** et feltvis parameterskema.

Parametrene nedenfor er derfor rekonstrueret fra tre kilder:

- summary-fritekst i spec’en,
- `PhoneAgentTools.validate` og de konkrete dekodere i `execute`,
- `PhoneToolArguments` i MCP-laget.

Det er i sig selv et hovedfund: “Skemaet” er ikke ét sted og er ikke det, modellen får vist som fuld kontrakt.

### 2.2 System A — `PhoneAgentTools.specs` (33)

Kilde: `App/PhoneAgentTools.swift` (`specs`, `validate`, `execute`) + `App/AssistantPageTools.swift` for de fem Page-værktøjer. **A** = approval. **R/W** følger `changesData`.

| # | Værktøj | Formål og parameterskema (rekonstrueret) | A | R/W | Nåbarhed |
|---:|---|---|:---:|:---:|---|
| 1 | `tool_help` | Læs fuld beskrivelse af op til 6 værktøjer. Input: kommaseparerede navne eller JSON `{query}` / `{queries:[…]}` / JSON-liste. Kun allerede scoped katalog; giver ingen ny adgang. | Nej | R | Kun hovedløkke |
| 2 | `connected_read` | Læs oversigt fra en tilsluttet tjeneste. Input skal være præcis ét service-id fra den scoped summary. Forsvinder helt uden nævnt + bevilget tjeneste. | Nej | R | Kun hovedløkke, betinget |
| 3 | `date` | Dato/klokkeslæt forskudt i dage. Rent heltal −3650…3650. | Nej | R | Kun hovedløkke |
| 4 | `calculator` | Beregn udtryk. `{expression}` eller `{query}` som streng. | Nej | R | Begge løkker via forskellige indgange |
| 5 | `workspace_list` | Find filer i botens arbejdsrum. Søgeord eller tom streng; maks. 15 resultater i A. | Nej | R | Begge kataloger, forskellig semantik |
| 6 | `workspace_read` | Åbn én arbejdsrumsfil via præcist fil-UUID; A returnerer op til 10.000 tegn. Kræver normalt `workspace_list` som kilde. | Nej | R | Begge kataloger, forskellig semantik |
| 7 | `source_read` | Læs materiale delt direkte med opgaven via tegnindeks, fx `"0"`. Ikke arbejdsrumsfiler. | Nej | R | Kun hovedløkke, kun ved delt materiale |
| 8 | `source_search` | Søg i opgavens delte dokumenter. JSON `{query: påkrævet ≤400 tegn, limit?: 1–8}`. | Nej | R | Kun hovedløkke, betinget |
| 9 | `receipt_read` | Genlæs en verificeret kvittering fra samme opgave. JSON `{id: UUID, offset: streng-heltal ≥0}`. | Nej | R | Kun hovedløkke |
| 10 | `document_create` | Gem nyt dokument i arbejdsrummet. Efter kanonisering reelt `{title: 1–160 tegn, text: 1–20.000 tegn}`. | Nej | W | Kun hovedløkke |
| 11 | `memory_search` | Find gemte oplysninger med søgeord. Kun iPhone-rute til privat hukommelse. | Nej | R | Kun hovedløkke |
| 12 | `task_recall` | Find tidligere opgaver/resultater med søgeord. | Nej | R | Kun hovedløkke |
| 13 | `memory_remember` | Husk et udsagn, brugeren udtrykkeligt beder om. Ren tekst, ikke-tom, ≤1.200 tegn; direkte skrivning kræver brugerens eget ønske. | Nej | W | Kun hovedløkke |
| 14 | `calendar_list` | Læs kalenderen én dag. Heltal −365…365; returnerer snapshot inkl. destinationer. | Nej | R | Kun hovedløkke |
| 15 | `reminder_list` | Læs uafsluttede påmindelser; søgeord eller tom tekst. | Nej | R | Kun hovedløkke |
| 16 | `contacts_find` | Find kontakt på iPhone. Navn som ikke-tom tekst ≤80 tegn. | Nej | R | Kun hovedløkke |
| 17 | `mail_find` | Find mails i tilsluttet Gmail. Fritekst, afkortes til 500 tegn og omskrives af inbox-regler. | Nej | R | Kun hovedløkke, adgangsbetinget |
| 18 | `mail_read` | Læs én mail eller tråd. Mail-id eller `thread:<id>`; valget skal kunne føres tilbage til `mail_find`-bevis. | Nej | R | Kun hovedløkke, adgangsbetinget |
| 19 | `calendar_create` | Opret kalenderaftale. JSON med påkrævet `title`, ISO8601 `start`/`end`, `end > start`, fremtid + destinationsfelter valideret mod `calendar_list`-kvittering. | **Ja** | W | Kun hovedløkke |
| 20 | `reminder_create` | Opret påmindelse. JSON med påkrævet `title`, ISO8601 `due` i fremtiden + destinationsfelter fra `reminder_list`. Der er en inkonsistens: validate tillader titel ≤500, execute kræver ≤160. | **Ja** | W | Kun hovedløkke |
| 21 | `web_search` | Find offentlige kilder via telefonens internet. Kun offentlige termer fra brugerens opgave. | Betinget | R | Begge kataloger, forskellig rute/semantik |
| 22 | `web_read` | Læs offentlig side via præcis HTTPS-URL; URL skal bestå `task.permitsSourceURL`. | Nej | R | Kun hovedløkke |
| 23 | `card_identity` | Registrér aflæst Pokémon-kortvariant før prissøgning. JSON med 6 påkrævede strenge: `name`, `language`, `set`, `number`, `variant`, `grade`. | Nej | R* | Kun hovedløkke; registrerer kun i kvittering |
| 24 | `card_sales` | Tjek læste salg og maksbud. Enten `{}` efter `web_read` eller fuld JSON med `identity`, `sales[]`, evt. `budgetDKK` og `rates[]`. | Nej | R | Kun hovedløkke |
| 25 | `parcel_status` | Find Proshop-ordre/PostNord-status i godkendt mail. JSON med præcis én af `{order}` eller `{tracking}`; værdien skal forekomme i opgavekonteksten og bestå formatvalidering. | Nej | R | Kun hovedløkke, betinget |
| 26 | `parcel_follow` | Følg kontrolleret forsendelse. JSON `{receiptID, trackingID, accountID}` skal matche en verificeret `parcel_status`-kvittering præcist. | **Ja** | W | Kun hovedløkke |
| 27 | `run_javascript` | Bearbejd data lokalt og gem som ny fil. JSON `{name ≤100, code ≤8.000 bytes, fileID?: UUID, input?: ≤2.000}`; `fileID` og `input` udelukker hinanden. | Nej | W | Begge løkker, samme motor men forskellige kald-id/gates |
| 28 | `follow_up` | Gem opfølgning + lokal notifikation. JSON `{date: ISO8601 i fremtiden, text ≤500}`. | **Ja** | W | Kun hovedløkke |
| 29 | `list_pages` | Find eksisterende Pages for denne AI. Tom tekst. | Nej | R | Kun hovedløkke, kun Page-opgaver og ikke-cloud |
| 30 | `get_page` | Læs Page med indhold + version. Side-id/slug som tekst. | Nej | R | Kun hovedløkke, betinget |
| 31 | `create_page` | Opret Page. JSON `Update{id, title, content{summary,kpis,charts,tables}, refresh_prompt?}`. | **Ja** | W | Kun hovedløkke, betinget |
| 32 | `update_page` | Opdatér Page og bevar historik. JSON med `id`, i praksis påkrævet `expected_version`, `content`, evt. `title`; aktuel version skal være læst først. | **Ja** | W | Kun hovedløkke, betinget |
| 33 | `set_page_schedule` | Skift Pages opdateringsplan. JSON `{id, expected_version, enabled, interval_minutes?, update_prompt?}` med betingede krav ved aktivering. | **Ja** | W | Kun hovedløkke, betinget |


### 2.3 System B — `AssistantToolCatalog` + `AssistantToolRuntime` (20)

Kilder: `App/AssistantToolCatalog.swift` (`ID`, `discover`, `instructions`, `AssistantToolGate.admit`), `App/AssistantToolRuntime.swift` (`execute`), `App/AssistantToolLoop.swift`.

System B har **intet approval-begreb og intet typet skema**. Input er én streng. Flere værktøjer ignorerer modellens input helt og bruger i stedet den oprindelige brugerbesked eller det aktuelle arbejdsvalg — markeret **input ignoreres**. `changesFiles` er kun sat på `save_note` og `run_javascript`; `create_song` og `watch_create` har reelle sideeffekter uden W-flag.

| # | Værktøj | Formål og input | W/sideeffekt | Nåbarhed |
|---:|---|---|:---:|---|
| 1 | `find_tools` | Find relevante værktøjer ud fra emne. Kører `discover` og **udvider `offered`-mængden i samme tur**. | Nej | Kun legacy; altid i basis |
| 2 | `working_context` | Læs aktuelt arbejdsvalg. **Input ignoreres.** | Nej | Kun legacy; altid i basis |
| 3 | `workspace_list` | Find filer; søgeord/tom. Maks. 6, sorteret efter opdatering. | Nej | Legacy kun ved arbejdsrumsbetingelser |
| 4 | `workspace_read` | Læs én fil via UUID; rangeret uddrag ≤650 tegn. | Nej | Legacy kun ved arbejdsrumsbetingelser |
| 5 | `workspace_read_many` | Læs 1–3 filer i ét kald. JSON-liste af distinkte UUID’er; input ≤150 bytes; ≤520 tegn pr. fil. | Nej | Kun legacy; kun ved automatisk arbejdsrumslæsning |
| 6 | `save_note` | Gem kort note i fast fil `Agentnote.md`. Ren tekst ≤2.400 UTF-8 bytes. | **W** | Kun legacy; kræver gemme-/artefaktord uden negation |
| 7 | `shortcut_list` | Vis registrerede genveje, maks. 8. **Input ignoreres.** | Nej | Kun legacy ved arbejdsrumsnøgleord |
| 8 | `open_song` | Klargør Sangstudiet med musikbeskrivelse. Handoff til UI; producerer intet resultat. | UI | Kun hvis kaldsstedets `actions` indeholder `.song` |
| 9 | `open_images` | Klargør Billedstudiet med beskrivelse. Handoff til UI. | UI | Kun hvis `.images` er i `actions` |
| 10 | `open_browser` | Åbn agentbrowser med opgavetekst. Handoff. | UI | Kun `AgentChatSending`; **altid filtreret fra i `ChatView.sharedToolbox`** |
| 11 | `open_workspace` | Åbn arbejdsrum med opgavetekst. Handoff. | UI | Kun `AgentChatSending`; filtreret fra i `sharedToolbox` |
| 12 | `web_search` | Søg offentligt på nettet; execute kræver 1–180 tegn og afviser private/mistænkelige mønstre. Kan gå via PC-API i legacy, mens A altid bruger telefonen. | Nej | Legacy ved `web == true` |
| 13 | `inspect_capabilities` | Mål modeller, PC, tjenester og iPhone-RAM. **Input ignoreres.** | Nej | Kun legacy; altid i basis |
| 14 | `create_song` | Start sang/remix. **Input ignoreres**; bruger oprindelig anmodning + valgt placering fra kontekst. | **Sideeffekt, ikke W-flagget** | Kun legacy ved sangbetingelser |
| 15 | `job_status` | Læs faktiske sangjobs/resultater, maks. 3 poster. **Input ignoreres.** | Nej | Kun legacy ved sangbetingelser |
| 16 | `run_javascript` | Beregn/sortér lokalt med samme `AssistantScriptRequest` som A. Legacy kræver desuden, at scriptet er listet i turen, og bruger fast script-id pr. runtime. | **W** | Legacy ved scriptnøgleord + note-skrivetilladelse |
| 17 | `analyze_music` | Mål valgt sangs tempo, niveau og puls. **Input ignoreres.** | Nej | Kun legacy ved sangbetingelser |
| 18 | `review_result` | Se valgt resultatbillede eller 3 videoframes mod krav. **Input ignoreres.** | Nej | Kun legacy ved billede/klip-kontekst |
| 19 | `watch_create` | Opret overvågning af HTTPS-link eller besked ved færdigt sangjob. Målet parses fra brugerens oprindelige besked, ikke model-input. | **Persistent sideeffekt, ikke W-flagget** | Kun legacy ved watch-/sangjobbetingelser |
| 20 | `watch_list` | Læs overvågninger + seneste hændelser, maks. 6 + 3. **Input ignoreres.** | Nej | Kun legacy ved watch-betingelser |

**Kaldsstedsforskel:** `ChatView.sharedToolbox` i `App/AssistantChatTools.swift` sætter kun `actions = [.song]` og evt. `.images`. Derfor kan hovedchattens legacy-sti aldrig tilbyde `open_browser` eller `open_workspace`, mens `AgentChatSending.swift` tilbyder alle fire handoffs.

### 2.4 System C — `AgentLocalTool` (3 navne uden for katalog B)

Kilde: `App/AgentConversationTools.swift` (`AgentLocalTool`) + `App/AgentReplyDriver.swift`.

| Navn | Forhold til System A | Nåbarhed |
|---|---|---|
| `calculator` | Samme hjælper og semantik som A | Tilbydes via legacy-instruktioner; udføres af `AgentLocalTool.answer`, ikke `AssistantToolRuntime` |
| `date` | Samme hjælper og semantik som A | Som ovenfor |
| `calendar` | Læser én dags kalender, men returnerer kun en tekstoversigt og kan ikke levere de destinationsdata, `calendar_create` kræver | **Fantomnavn:** Findes i intet katalog og ingen spec. Udføres kun, hvis `readCalendar`-closure er leveret under snævre betingelser i `AgentChatSending`; ellers bliver kaldet “unavailable” og udløser repair |

### 2.5 System D — `PhoneAgentMCP` / `PhoneToolArguments` (0 nye værktøjer)

Kilde: `App/PhoneAgentMCP.swift`; kaldested `App/PhoneAgentCoordinator.swift`.

MCP-laget transporterer de 33 A-værktøjer, men opretter en **ny in-process `MCP.Client` pr. kald**, kalder `listTools()` og derefter `CallTool`. `PhoneToolArguments` er et tredje skemalag, hvor hvert værktøj får præcis ét felt:

- Særlige felter: `days`, `expression`, `url`, `name`, `messageOrThreadID`, `statement`, `query`, `eventJSON`, `reminderJSON`, `document`, `fileID` — i alt 12 distinkte feltnavne.
- 16 værktøjer har et særskilt felt; **17 får kun generisk `input`**.
- `calendar_create`, `reminder_create` og `document_create` bærer deres indre JSON som en streng i `eventJSON`/`reminderJSON`/`document` — MCP-skemaet beskriver altså ikke de indre felter.
- `idempotentHint` sættes fra `replaySafe`; ingen produktions-spec sætter `replaySafe: false`, så selv skrivninger fremstår idempotente i MCP-metadata, selv om løkken heldigvis har sine egne checkpoints.

### 2.6 System E — `AgentBuiltTools` (dynamiske værktøjer)

Kilde: `App/AgentBuiltTools.swift`.

`AgentBuiltTool` er kun en `Decodable`-model med `id`, `title`, `description`, `checks` + SwiftUI-view. Værktøjerne bygges og køres på PC’en via `LiveAPI.moduleJSON("agent-tools")` og relaterede endpoints. De registreres **ikke** i `PhoneAgentTools.specs`, `AssistantToolCatalog`, `AgentToolPolicy` eller MCP-laget. Hverken hovedløkken eller legacy-løkkens `tool_help`/`find_tools` kan opdage eller kalde dem.

**Konsekvens:** Brugerbyggede værktøjer er i dag en UI-/PC-funktion, ikke en agentfunktion. Antallet kan ikke tælles fra repoet.

### 2.7 De vigtigste overlap og dubletter

1. **Samme navn, forskellig semantik:** `workspace_list` (A maks. 15 / B maks. 6 sorteret efter opdatering), `workspace_read` (A første 10.000 tegn / B rangeret uddrag ≤650 tegn), `web_search` (A telefon / B evt. PC), `run_javascript` (samme motor, men forskelligt kald-id og gates).
2. **Forskellige navne, samme handling:** `save_note` er en fattigere `document_create`; det bevises af, at `AssistantToolRuntime.isAllowed` tjekker `save_note` mod hovedløkkens tilladelse `"document_create"`.
3. **Tre “læs mere”-adresser:** `workspace_read` bruger fil-UUID, `source_read` bruger tegn-offset i delt materiale, og `receipt_read` bruger kvitterings-UUID + offset. Summary-teksterne bruger plads på at skelne dem, fordi navnene ikke gør det.
4. **`calendar` vs. `calendar_list`:** Samme læsehandling, men legacy-varianten kan ikke føde en oprettelse, fordi den ikke returnerer destinationer.
5. **To metaværktøjer med forskellig magt:** `tool_help` beskriver kun allerede tilladte værktøjer; `find_tools` udvider den tilbudte mængde midt i turen.
6. **Tre “senere”-værktøjer:** `follow_up`, `watch_create` og `parcel_follow` overlapper i tid/overvågning, men har forskellige kataloger, gates og backends.
7. **Farlig navnenærhed:** `open_song` klargør kun UI; `create_song` starter reelt et job. Begge findes kun i legacy-kataloget.
8. **`connected_read` overlapper direkte værktøjer:** Samme underliggende kalender/mail/kontakter/opgaver kan læses både via forbindelsestjenesten og via de dedikerede værktøjer, med forskellige konti og gates.
9. **Manglende app-handoffs i hovedkataloget:** Der findes intet hovedløkke-værktøj til at åbne Arkade/spil, og legacy-handoffs dækker kun sang/billeder/browser/arbejdsrum — ikke spil og ikke alle appfunktioner, brugeren forventer, at Young YN selv kan finde.

---

## 3. Sådan vælges et værktøj i dag — trin for trin

### Hovedløkken (`PhoneAgentLoop`)

1. **Deterministiske forgreninger i `ChatView.send(via:)`** (`App/ChatTransport.swift:370`) kan forbruge beskeden før agentløkken: Gmail-/webadgangsstatus, Instagram-handoff, metode-tjek, `DayPlan.request`, billedarbejdsbord, `handleMediaJob`, præferencer, arbejdsrevision og filmønske. Præcisering til Fase 1: `AgentActionIntent.match` kaldes ikke i selve `ChatView.send`; den virker i `AgentPhoneChat`/`TeamToolCard`. Hovedchatten har sine egne regex-/tjekforgreninger.
2. **Klassifikation:** `AgentChatIntent.classify` (Core) giver `.conversation`, `.clarifyWeather`, `.publicLookup` eller `.automatic`. Vejr uden sted svares direkte med “Hvilken by vil du have vejrudsigten for?” — uden model og uden værktøjsvalg. Ren samtale går til `answerOnPhone`, medmindre den særlige `optionalRead`-variant sender den til løkken med højst 4 værktøjer.
3. **Opgaveoprettelse i `PhoneAgentCoordinator.respond`:** Historik til løkken er kun `history.suffix(2)`. `requiresEvidence` og `requiresArtifact` udledes deterministisk. Fortsættelser klassificeres først af `AgentContinuation` — deterministiske genveje først, ellers ét modelkald, som afgør, hvilken eksisterende opgave der revideres.
4. **Seedet første kald:** Ved visse offentlige spørgsmål/research-former sætter `ChatRequestPolicy.initialSearch` + `respond` direkte `record.pending = web_search(query)` før løkken starter. Modellen har intet valgt; første tur udfører det seedede kald.
5. **Katalog før løkken:** `PhoneAgentCoordinator.start` vælger `PhoneAgentToolAccess.taskCatalog` og evt. research-/optionalRead-varianter. `connected_read` kræver nævnt + bevilget tjeneste. Page-værktøjer kræver Page-opgave og ikke-cloud. `requiredReads` samles også her: recipe + research-`web_search` + evt. `connected_read` + evt. `mail_find`.
6. **Form og anden indsnævring i løkken:** `AgentTaskShape.classify` + `AgentChatIntent.transformsPassage` kan give `allowedTools = []` ved `.direct`/`.clarification` eller passage-transformation. `directPage` giver kun `web_read`; `literalLookup` kun `source_read`; `optionalRead` kun `date`, `calculator`, `web_search`, `web_read`. Ellers anvendes `AgentToolDiscovery.scoped()`.
7. **Valgfrit planlægningspas:** Kun ved lokal kørsel, `shape == .multi`, mindst 2 tilladte værktøjer og ingen direkte/fixed-read-rute. Modellen foreslår kun værktøjsnavne, maks. 6 trin. Planen udfører intet; den styrer fokus og rækkefølge. Ét ekstra modelkald kan revidere planen ved manglende forudsætninger.
8. **Hardkodede `pending`-ruter hver tur:** Før et modelkald kan løkken selv sætte næste kald: `fixedReads`, delt link → `web_read`, inbox-overblik → `mail_find`, resterende arbejdsrumsfiler/par → `workspace_read` én ad gangen, mail-par → `mail_read`, udskudt kortrapport → `card_sales`, rettelse → `document_create`. Inbox-overblik kan endda afsluttes direkte fra `mail_find`-kvitteringen uden model-`finish`.
9. **Promptbygning:** `PhoneAgentLoop.prompt` + `toolText` ordner værktøjerne efter plan/required/unattempted + leksikalske træf + forudsætninger + semantisk vinder + TF-IDF (maks. 6) + resten. **Ordning fjerner ikke flere værktøjer.** I kompakt profil får kun fokuserede værktøjer fuld `summary` (≤350 tegn) — typisk fokusmængden på ca. 3–6 + `tool_help`; resten vises kun med navn. Uden for kompakt profil gives fuld summary kun, hvis den er ≤200 tegn (105 ved Page-anmodning), ellers kun `title.prefix(64)`. `tool_help` kan hente fuld summary for op til 6 navne, men kun inden for det allerede scoped katalog.
10. **Modellens svar:** Præcis ét JSON-objekt: `{"tool":…,"input":…}`, `{"finish":…,"evidence":[UUID]}`, `{"question":…}` eller plan på et værktøjskald. Feltsæt er lukkede; blandede envelopes og ekstra felter afvises. Der findes ingen parallelle kald.
11. **Gates før udførelse:** Forudsætningsgab kan sende modellen tilbage én gang pr. gab. Ukendt navn/input >24.000 tegn giver en exchange-note og ny tur. Input normaliseres (dokument-kanonisering, offentlige søgetermer, foretrukken mail-søgning, gruppe → `workspace_read`). Derefter `PhoneAgentTools.validate`: tjenesteadgang, destinationsbevis, URL-port, mailbox-port m.m. Approval-værktøjer stopper i `.awaitingApproval`, indtil `approve` kaldes med samme kald-id.
12. **Udførelse via MCP-omvej:** Før kaldet persisteres `executing = true` + `TOOL_CALL_START`/`ARGS`. Coordinatoren kalder `PhoneAgentMCP.call`, som pr. kald opretter ny klient, kalder `listTools()`, validerer mod `PhoneToolArguments`, kalder `CallTool`, og transporten tjekker, at navn/argumenter matcher det journaliserede kald. Først inde i executor-closuren kører `PhoneAgentTools.execute`.
13. **Kvittering og næste kontekst:** `AgentReceipt.output` afkortes til 12.000 tegn ved oprettelse. I næste prompt får kvitteringer et samlet budget på 3.000 (tight), 6.400 (kompakt) eller 9.500 tegn; den enkelte kvittering får typisk `min(900, allowance)`, med gulve for nyeste/verificerede og op til 4.200 ekstra til seneste side-læsning. Passer en verificeret kvittering ikke ind i kompakt profil, degraderes den til en ren reference, som modellen kan genlæse med `receipt_read` (4.000 tegn pr. side). `task.exchanges` beholder kun seneste 4 à 500 tegn.
14. **Afslutning:** Kun verificerede, ikke-slettede kvitteringer tæller i `finish.evidence`. `AgentFinishPolicy.issue` kan nedgradere et foreløbigt `.completed` til `.needsHelp`, bl.a. ved ufuldstændig plan, manglende resultattjek eller planmål uden review (FEJL-1/FEJL-2-koblingen fra Fase 1).

### Legacy-løkken

`AssistantToolLoop` har budget 3 (5 ved lokalt arbejdsrum) og én repair-retry. `AssistantToolCatalog.discover` udbyder værktøjer efter nøgleord/kontekst; `find_tools` kan udvide mængden undervejs. `AssistantToolRuntime.isAllowed` genbruger flere af hovedløkkens tilladelser (`save_note` → `document_create` osv.), så legacy-gaten ikke er selvstændig. Tre navne (`calculator`, `date`, `calendar`) fanges af `AgentReplyDriver` før runtime’en.


---

## 4. Kvantificeret indsnævring

### 4.1 Hvad `scoped()` konkret fjerner

`AgentToolDiscovery.scoped()` returnerer tomt katalog for manuelle opgaver og `contextOnlyTurn`. Ellers fjerner den:

- `source_read`/`source_search`, medmindre delt fil/foto/noter/passager findes;
- `document_create`/`run_javascript`, medmindre `AgentIntent.permitsDocument(task)`;
- `calculator` i en snæver filberegningsregel;
- `workspace_list`/`workspace_read`, medmindre arbejdsrumsopslag er tilladt;
- `mail_find`/`mail_read`, medmindre brugeren udtrykkeligt har et mail-opslagsønske;
- alle `changesData`-værktøjer ved `readOnlyTurn`;
- `document_create`/`run_javascript` igen ved udtrykkeligt “gem ikke”-ønske.

`ordered()`, `localReadOrder()` og semantisk rangering fjerner intet; de omordner kun. Semantisk vinder kræver score ≥0,80 og margin ≥0,04.

### 4.2 Scenarier

| Scenarie | Vej | Hvad modellen reelt ser | Hvad er afgjort på forhånd? |
|---|---|---:|---|
| **“Find min seneste mail fra banken”** | `send` → `respond` → `start` → løkke; form afledt som `.single` | **21 af 33** efter `scoped`: `tool_help`, `date`, `calculator`, `receipt_read`, `memory_search`, `task_recall`, `memory_remember`, `calendar_list`, `reminder_list`, `contacts_find`, `mail_find`, `mail_read`, `calendar_create`, `reminder_create`, `web_search`, `web_read`, `card_identity`, `card_sales`, `parcel_status`, `parcel_follow`, `follow_up` | `requiredReads = {mail_find}`; promptinstruktion tvinger mail-ruten; `mail_read` kræver `mail_find` som inputkilde. Ved inbox-overblikkets faste grammatik sætter løkken selv `mail_find("in:inbox")` og kan afslutte direkte fra kvitteringen. |
| **“Lav en sang om sommer”** | `handleMediaJob` → `AssistantJobs.startMedia/startSong` | **0 af 33** | Alt er afgjort af regex-detektoren. Løkken nås ikke. Falder formuleringen uden for grammatikken, går den til løkken — men hovedkataloget har intet sangværktøj. |
| **“Åbn mit spil”** | `classify = .automatic`; løkke | **19 af 33** efter `scoped` | Intet er afgjort på forhånd — men **intet af de 19 kan åbne et spil**. Modellen kan kun svare, spørge eller misbruge et irrelevant værktøj. Legacy-handoffs har heller ikke spil. |
| **“Hvordan er vejret i København i dag?”** | `publicLookup` + `initialSearch` matcher → seedet `web_search` | **Første kald: 0 valgfrihed.** Derefter **19 af 33** | `record.pending = web_search(beskeden)` sættes før løkken; `requiresEvidence = true`; research-grenen kan omskrive `web_search` til approval. “Hvad er vejret …” matcher ikke samme `publicQuestion`-form og får derfor ikke seedning — samme ord, anden vej. Uden sted: direkte afklaring og 0 værktøjer. |
| **Flertrins arbejdsrum:** “Læs tilbuddene, sammenlign priserne, regn besparelsen ud og gem en sammenligning” | `.automatic` → `.multi` → planlægningspas → løkke | **23 af 33**: scenariet med 19 + `workspace_list`, `workspace_read`, `document_create`, `run_javascript` | Planen foreslås af modellen, men efter `workspace_list` sætter løkken selv resterende `workspace_read`-kald; `document_create` blokeres, til en verificeret `calculator`-kvittering findes; skrivning blokeres af `missingReads()`. Modellens frie valg er reelt søgeord, regneudtryk og dokumentindhold. |

**Ærlighed om tallene:** 33 og 27 er direkte optalt i koden. 21/19/23 er afledt ved at anvende kodens navngivne regler på konkrete beskeder under standardantagelserne — ikke observeret ved en kørsel. 0-tallene ved sang og vejr-varianten er kodebevist, fordi forgreningen forbruger beskeden, før løkken instansieres.

---

## 5. Fejlmodi — hvad der sker, og hvad brugeren ser

Fælles mønster: Alt persisteres løbende i `AgentTaskStore` + `AgentUIEvent`. Men brugerens chat viser `AgentRecord.chatResult`: ved `.completed` svaret; ved `.needsHelp`/`.paused` statusbeskeden. Reparationsfejl undervejs er derfor ofte tavse for brugeren, selv om de findes som modelrettede exchanges og journal-events.

| Fejlmodus | Kodens reaktion | Retry/repair | Hvad brugeren ser |
|---|---|---|---|
| **Ugyldigt JSON / prosa / blandet envelope / ekstra felter** | `AgentActionValidation.decision`/`PhoneAgentLoop.parse` afviser; `invalidReplies += 1`; exchange: “Svar i det beskrevne JSON-format. Intet værktøj blev kørt.” | Én repair-note; ved `invalidReplies >= 2` kastes der, bortset fra ét snævert short-retry og evt. partner-model-recovery én gang pr. revision | Tavs undervejs. Ved kast: `.paused` + “Modellen gav ikke et gyldigt opgavesvar. Vælg en anden lokal model og fortsæt.” |
| **Ukendt værktøj** | `catalog[name]` fejler; exchange med evt. navneforslag fra `AgentToolDiscovery.suggestion`; ny tur | **Ingen dedikeret tæller.** Kun turbudget (10–24, loft 32; 5 ved optionalRead) og stall-regler standser | Tavs, til budgettet er brugt; derefter generisk pausebesked uden værktøjsnavnet |
| **Forkerte parametre før udførelse** | `PhoneAgentTools.validate` eller normalisering kaster `PhoneAgentError.invalid` med specifik dansk tekst; `pending`/`approved` nulstilles; exchange til modellen | Modellen kan rette inden for turbudgettet; samme fejlede læse-input blokeres senere af `failedReads` | Tavs. Den konkrete validate-tekst vises kun, hvis modellen selv omsætter den til et spørgsmål/svar |
| **Manglende påkrævede felter** | `object()`/`required()`/`date()` kaster præcise feltfejl i validate; destinationsfelter kræver forudgående læsekvittering | Som ovenfor | Tavs, medmindre modellen bruger `{question}`; så vises spørgsmålet som `.needsHelp` med evt. 2–4 valg |
| **Parametrefejl opdaget i MCP-laget** | `PhoneToolArguments.encode` kaster inde i execute (fx dage uden for interval, ikke-HTTPS URL, tomt påkrævet felt) og bliver klassificeret som værktøjsfejl | Ingen validate-repair; input kan blive spærret som fejlet læsning | Der oprettes en ubekræftet kvittering i stedet for kun en exchange-note. Fejlklassen flyttes af arkitekturen, ikke af fejlens art |
| **Værktøjsfejl (throw)** | Ved læsning dannes ubekræftet kvittering: “Værktøjet fejlede. ” + `localizedDescription`; klassifikation via `AgentDelivery.Failure` (`denied`/`offline`/`timeout`/`invalidInput`/`cancelled`/`unknown`). Kvitterings-mismatch er hård fejl. Ved skrivning genkastes til ydre håndtering, så checkpointet kan låse trinnet | **Ét automatisk genforsøg** kun for replay-sikre `web_read`/`web_search`/`mail_find` ved `URLError.networkConnectionLost`/`.timedOut`, én gang efter 350 ms | `.offline` og `.denied` er straks synlige som pause/needsHelp. `timeout`- og `invalidInput`-råd går kun til modellen; `unknown` er helt tavs. Evt. verificeret delresultat kan vedhæftes |
| **Timeout / stall** | Ingen timeout pr. modelkald i løkken. `AgentDecisionWindow.beforeDecision`: 900 s fra første beslutning → `.elapsed`; 3 beslutninger uden nyt verificeret kvitterings-ID → `.stalled`; turbudget slut → pause | Ingen automatisk retry; manuel `resume`/`continueStep` | Ordret stopbesked: tidsgrænse, tre forsøg uden nye bekræftede resultater eller “Arbejdet er gemt …” |
| **Gentagelsesløkker** | Fire spærrer: samme forslag 3× eller A-B-A-B; identisk verificeret læsning; samme fejlede læse-input; identisk verificeret skrivning | Tærskler: mønster stopper; gentagen læsning ≥3 stopper; fejlet læsning ≥2 stopper; gentagen skrivning ≥3 stopper | Tavs under tærsklerne; derefter specifik pause/needsHelp-besked. Ved fejlet læsning kan kvitteringens egen fejltekst blive beskeden |
| **Kontekst for lang** | Kontekst >60.000 tegn afvises før lagring. Runtime-kontekstfejl → `PhoneAgentContextError.tooLong` → én retry med kortere prompt. Kvitteringsloft 100 → `tooLarge` | Præcis én inferens-retry; aldrig et værktøj | Ved for stor opgave: “Opgaven er for stor. Del den i mindre opgaver.” Ved mislykket recovery: generisk model-fejlbesked, ikke nødvendigvis `tooLong`-teksten |
| **Afbrudt/trunkeret svar** | `PhoneAgentGenerationError.truncated`: betinget kort retry med krav om ét kort, komplet JSON-objekt. Trunkeret plan kasseres tavst; trunkeret kontrolsvar får ét strengere genforsøg | Maks. én kort-retry pr. mekanisme | Tavs ved retry. Ellers `.paused`: “Modelsvar afbrudt ved længdegrænsen. Afsluttede trin er bevaret.” |
| **Godkendelse afvist** | `reject` rydder `pending`/`approved` og persisterer kaldet i `rejectedCalls`; løkken spærrer genforslag af samme kald | Afvisning kan ikke fortrydes i samme opgave; modellen må finde en anden vej eller spørge | `.needsHelp`: “Handlingen blev afvist. Intet blev udført.” |
| **Godkendelse “udløbet”** | **Der findes ingen udløbstid/deadline i koden.** Tilstanden står, til brugeren handler eller opgaven ændres/stoppes. `approve` kræver matchende state + kald-id (+ evt. expected), ellers “Godkendelsen er ikke længere aktuel.” | Godkendt-men-afbrudt skrivning bevarer `approved`, så den kan reconciles i stedet for at gentages blindt | Afventende: “Godkend: ” + værktøjets titel. Forældet forsøg: kun UI-notice; opgaven ændres ikke |
| **Duplikatkald** | Læse-/skrive-dedup + executor-idempotens nøglet på `call.id` for dokument/script/kalender/påmindelse/opfølgning; MCP-transport afviser afvigende navn/argumenter | 0 genudførelser ved ægte dublet; eksisterende kvittering genbruges | Tavs. Brugeren ser hverken dubletforslaget eller afvisningen, medmindre en gentagelsestærskel stopper opgaven |

### Tværgående fejlkonklusion

- **Synligheden er skæv:** Brugeren ser næsten kun stop-beskeder. Han kan ikke skelne “modellen kæmper med JSON”, “validatoren afviser parametre”, “værktøjet er nede” og “et rigtigt opslag tager tid”.
- **Tællerne er asymmetriske:** Ugyldigt JSON har en hård 2-fejlsgrænse; ukendt værktøj og validate-fejl har ingen dedikeret tæller og kan æde hele turbudgettet.
- **Fejl er ikke et ensartet model-input:** Nogle fejl bliver exchanges, nogle ubekræftede kvitteringer, nogle løkketilstande og nogle kun journal-events. Modellen får derfor ikke en stabil `is_error`-kontrakt at lære af.

---

## 6. Sammenligning med modne agentløkker

Den modne kontrakt hos Anthropic og OpenAI er strukturelt ens: Appen sender værktøjsdefinitioner, modellen returnerer et struktureret kald, appen udfører, appen sender resultatet tilbage, og løkken fortsætter. MCP beskriver desuden værktøjer som model-controlled, men med et menneske, der kan afvise kald, og klare indikatorer/bekræftelser.

| Dimension | Moden praksis | FadedAI i dag | Dom |
|---|---|---|---|
| Katalog og skemaer | Alle relevante værktøjer sendes med navn, beskrivelse og fuldt JSON Schema. Anthropic kalder beskrivelsen den vigtigste faktor for korrekt valg og tilbyder `strict: true`. | Ingen typede feltskemaer i `AgentToolSpec`; modellen ser typisk navne + korte summaries, fuld summary kun for fokus eller via `tool_help`. | **Bagud på kontrakt** |
| Frit valg | `tool_choice: auto`: modellen afgør pr. tur, om et værktøj er relevant. Eksplicit `allowed_tools` kan indsnævre pr. request. | Fire deterministiske lag + hardkodede ruter kan indsnævre eller afgøre før modellen. Indsnævringen er ikke ét synligt request-valg. | **Klart bagud** |
| Parallelle kald | Flere uafhængige `tool_use`/function calls i samme tur; alle resultater returneres med hver sit call-id. | Reply-protokollen tillader præcis ét kald pr. tur. | **Bagud; lokalt også dyrt** |
| Streaming af aktivitet | Værktøjskald og argumenter kan streames, så UI kan vise aktiviteten, mens den dannes. | Inferens-closuren returnerer færdig rå tekst; ingen live værktøjsstream ind i løkken. Til gengæld er journalen holdbar efterfølgende. | **Bagud live, foran på sporbarhed** |
| Strukturerede fejl | Hvert kald får et matchende resultat — også fejl med `is_error: true` og en forklaring, modellen kan reagere på. MCP skelner protokolfejl fra tool execution errors og siger, at udførelsesfejl SHOULD gives til modellen. | Fejl bliver ofte tilstande (`needsHelp`, `paused`, `stalled`) eller interne exchanges; kun nogle bliver ubekræftede kvitteringer med fritekst. | **Bagud på selvkorrektion** |
| Schema-garanti | Strict/constrained decoding kan garantere argumentformat hos cloud-udbydere. | Lokal GGUF skriver fri JSON; validering er post-hoc og spredt på 3 steder. | **Bagud strukturelt** |
| Deferred loading / tool search | Modellen kan søge og få 3–5 relevante definitioner ekspanderet efter behov; OpenAI anbefaler at starte med få funktioner og bruge namespaces/tool search ved store flader. | `tool_help` og semantisk rangering findes, men appen har på forhånd scoped kataloget; modellen kan ikke udvide ud over det efterladte sæt. | **Byggesten findes, ejerskabet er omvendt** |
| Kvitteringer/bevis | Et `tool_result` stoles normalt på; hverken Anthropic/OpenAI/MCP kræver uafhængigt bevis for, at handlingen faktisk skete. | Kun `verified == true` tæller; `finish` kræver kvitterings-UUID’er; dubletter og usikre skrivninger låses. | **Klart foran** |
| Godkendelse | Human-in-the-loop er en anbefaling i MCP. | Approval håndhæves pr. kald i kode før udvalgte skrivninger; afklaring kan aldrig godkende. | **Foran på håndhævelse, bagud på scope/friktion** |
| Offline-/fallback-ærlighed | Varierer pr. produkt. | Ingen tavs kilde-fallback som hovedregel og ægte målt iPhone-tok/s. Undtagelsen er den tavse PC→iPhone research-læse-fallback. | **Foran, med én kendt undtagelse** |

### Kilder til sammenligningen

- Anthropic — Tool use with Claude (officiel): https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview
- OpenAI — Function calling (officiel): https://developers.openai.com/api/docs/guides/function-calling?api-mode=chat&site_locale=en
- Apple — TN3193, Managing the on-device foundation model's context window (officiel): https://developer.apple.com/documentation/technotes/tn3193-managing-the-on-device-foundation-model-s-context-window
- MCP — Tools specification (officiel): https://modelcontextprotocol.io/specification/draft/server/tools
- Sekundært on-device-studie genbrugt fra Fase 1/02: https://jameskanyiri.com/articles/harness-engineering-for-on-device-agents
- Sekundær router-/små-model-vejledning genbrugt fra Fase 1/02: https://dev.to/tej_pandya_a973bc2256ba93/route-between-the-phones-model-and-the-cloud-in-about-40-lines-4hi

---

## 7. Lokale modellers virkelighed — den ambitiøse, ærlige løsning

### 7.1 Hårde rammer

- Apple anbefaler til sin on-device model korte beskrivelser og **maks. 3–5 værktøjer at vælge imellem** i en session med 4.096 tokens alt inklusive. Det er ikke FadedAIs GGUF-grænse, men det er den bedste officielle rettesnor for små on-device kataloger.
- Fase 1’s sekundære on-device-studie fandt, at syv værktøjsdefinitioner alene gav ca. 6 sekunders ekstra opstart på en lille model, at tid-til-første-token voksede lineært med promptstørrelsen, og at ét generisk værktøj i stedet for syv skar startkonteksten med 78 % uden at ændre, hvilke opgaver der lykkedes i det studie.
- Sekundær router-vejledning anbefaler en hård lokal grænse omkring 3 værktøjer og validering med cloud-fallback. Nyere katalogstudier på større modeller viser samme retning: Flere kandidater giver lavere selektionsnøjagtighed; retrieval-shortlists hjælper markant.
- FadedAIs egne summaries er korte, men 33 fulde specs med parametre vil stadig fylde tusindvis af tokens og æde historik/svarplads på små lokale modeller. Det præcise tokenforbrug i FadedAI er **ikke målt**.

### 7.2 Kandidater vurderet

#### A) To-trins modelvalgt domæne → værktøj — **hovedmekanismen lokalt**

Trin 1: Modellen ser kun 6–8 domæner med én linje hver, fx Kommunikation, Tid & plan, Filer & dokumenter, Hukommelse & historik, Web & viden, Praktisk opslag, App-handlinger/Pages og Hjælp/meta. Trin 2: Kun det valgte domænes værktøjer vises med fulde skemaer.

**For:** Klassifikation blandt få domæner er lettere end valg blandt 33; fulde skemaer bliver mulige i trin 2; valget forbliver modellens; domænevalget kan logges og måles.
**Imod:** Ekstra modeltur og kaskadefejl ved forkert domæne. Tværgående beskeder kan kræve to domæner.
**Krav:** Eksplicit escape (`domain: none`/andet domæne), maks. 2 domæneture, top-2-union ved tværgående besked, og logning af domæne + om modellen fulgte et hint.

**Dom:** Stærkeste generelle lokale mekanisme — men kun med escape. Uden escape er den værre end i dag.

#### B) Lagdelte beskrivelser — **obligatorisk gulv**

- L0: navn + diskriminerende én-linje for hele det adgangsfiltrerede katalog.
- L1: fuld summary for semantisk top-K.
- L2: fuldt feltskema for det lille sæt, modellen reelt skal vælge imellem, eller via `tool_help`.

**For:** Mindste ændring; retter dagens blinde navn-kun for ikke-fokuserede værktøjer; `workspace_read`/`source_read`/`receipt_read` kan ikke skelnes på navn alene.
**Imod:** Fokus vælges i dag af appen; modellen ved ikke altid, at den mangler en beskrivelse; `tool_help` koster en ekstra tur.
**Dom:** Byg den uanset hvad, men kald den ikke frit valg. Den er et gulv, ikke løsningen.

#### C) Deterministisk app-ejet udførelse — **kun som navngivne undtagelser**

De nuværende genveje deles i tre slags:

1. **Sikkerhedsfiltre** — konto, privat hukommelse, URL-port, approval, `readOnlyTurn`. De forbliver hårde og er ikke routing.
2. **Bevis-fuldførelser** — mail-par, kortvurderingens andet led, resterende arbejdsrumsfiler. De sikrer fuldstændighed og bør flyttes fra skjulte før-ruter til navngivne efter-betingelser med regel-ID i journalen.
3. **Routing-hints** — intent, form, semantisk rangering, seedet research. De må rangere og foreslå, men ikke sætte `pending` eller tømme kataloget.

**Dom:** Rigtig som eksplicit, målbar undtagelse for hyppige og evidensbærende flows. Forkert som strategi: Den fryser agenten til de beskedtyper, nogen har kodet.

#### D) Eskalering til PC/Cloud — **nødvendigt sikkerhedsnet**

Triggere skal være navngivne og loggede: `catalogTooLarge`, `multiStepDependent`, `repeatedToolError`, `invalidReplyTwice`. Hver eskalering får én app-genereret linje til brugeren (“Skiftede til PC — opgaven kræver flere trin”), pillen skifter synligt, og brugeren får “Prøv alligevel på iPhone” som override.

**Forudsætninger:** PC-status skal først have tidsstempel/udløb (Fase 1 C-7); private iPhone-bundne værktøjer kan ikke bare flyttes; cloud kræver en på forhånd valgt/forbundet udbyder. Eskalering flytter inferensen — appen udsteder fortsat kvitteringerne.

**Dom:** Nødvendig for store kataloger, afhængige flertrin og gentagne fejl. Den må ikke sælges som virkende, før den er målt mod samme testpakke.

### 7.3 Katalogstørrelser, der bør testes — og beslutningsreglen på forhånd

| Niveau | Brug |
|---|---|
| **3 fulde skemaer** | Nedre testpunkt og forventet sikkert niveau for de mindste modeller |
| **5 fulde skemaer** | Produktionshypotese lokalt; Apples 3–5-anbefaling |
| **8 fulde skemaer** | Absolut lokal testgrænse, ikke et løfte |
| **15 fulde skemaer** | Negativ kontrol / eskaleringskandidat |
| **33 fulde skemaer** | Negativ kontrol; forventes at være PC/Cloud eller domæne-shortlist, ikke lokal standard |

Beslutningsregel vedtages før måling: Hvis korrekt værktøj ved 8 falder mere end 10 procentpoint under niveauet ved 3 på samme model, er 8 ikke en lokal produktionsstørrelse — uanset gennemsnittet.

### 7.4 Måleprogram til Codex

**Testpakke:** 60 faste, versionerede danske beskeder:

- 36 enkelt-værktøjsbeskeder — mindst én pr. værktøj + ekstra til forvekslingsparrene `workspace_read`/`source_read`/`receipt_read`, `mail_find`/`mail_read`, `web_search`/`web_read`, `calendar_create`/`reminder_create`, `memory_search`/`task_recall`;
- 8 “intet værktøj”-beskeder til falske positiver;
- 8 flertrinsbeskeder med 2–3 afhængige kald;
- 5 tvetydige/tværgående beskeder;
- 3 fejl-indsprøjtningsbeskeder, hvor et værktøj fejler første gang;
- mindst 10 af de 60 i garblet dikteringsform med egen rapportering.

**Faktorer:** Katalog 3/8/15/33 × beskrivelse (fuld summary / navn-kun / navn + én linje) × mekanisme (baseline / domæne-to-trins / lagdelt / eksplicit genvej / eskalering) × mindst tre lokale modelstørrelser + Apple Foundation Model, hvor tilgængelig. Distraktorer rapporteres både som “nærmeste naboer først” og “tilfældige”. Tre gentagelser pr. celle; kold og varm kørsel rapporteres hver for sig.

**Målinger:** Korrekt værktøj top-1 + forvekslingsmatrix; gyldigt JSON ved første forsøg adskilt fra efter repair; parameternøjagtighed pr. felt efter normalisering; modelture/værktøjskald/`tool_help`/domæneture hver for sig; ægte tok/s og first-token fra `GGUFPhoneRuntime.Profile`; faktisk `usedTokens` mod løkkens estimat; fejlgenopretning (rettet / eskaleret / givet op / tavst forkert); eskalerings-træfsikkerhed.

**Foreslåede porte — vedtages før kørsel og ændres ikke bagefter uden note:**

1. Lokal enkelttrin ved 3–5 fulde skemaer på mellem-model: korrekt værktøj ≥90 %, gyldigt JSON første forsøg ≥95 %, parametre ≥85 % på feltniveau, falske positiver på “intet værktøj” ≤1 af 8.
2. Navn-kun ved katalog 15 skal være inden for 5 procentpoint af fuld summary på korrekt værktøj og højst +1 median-tur — ellers forkastes navn-kun som hovedmekanisme.
3. Domænevalg: ≥95 % på enkelt-domæne-beskeder; escape/top-2 skal fange ≥80 % af tværgående beskeder.
4. Eskalering skal hæve “fuldført og bevist” med ≥20 procentpoint på flertrins- + fejlgrupperne over ren lokal kørsel.
5. I alle arme skal andelen af “færdig” uden verificeret kvittering være **0**.

**Kan ikke loves før målingerne findes:** At frit valg virker lokalt ved 33; at navn-kun svarer til fulde beskrivelser; at en bestemt lokal model er bedst; at flertrin fuldføres med en kendt rate; at eskalering hjælper; at tok/s holder under termisk belastning; eller en samlet 95/100-score for værktøjsbrug.


---

## 8. Ambitiøs målarkitektur

### 8.1 Ét kanonisk katalog

Udvid `AgentToolSpec` bagudkompatibelt, så én spec er den eneste kontrakt:

- `name`
- `purposeDA` — kort dansk formål til UI og L0-indeks
- `summary` — modelrettet beskrivelse
- `fields: [Field]` — navn, type, påkrævet, dansk beskrivelse, maks./enum; **det fulde skema, eneste sted**
- `kind: read | write`
- `approval: never | always | scoped` (`scoped` kræver særskilt brugerbeslutning og persisteret scope; indtil da bruges pr.-kald)
- `receiptEvidenceEligible: Bool`
- `replaySafe`, `inputSources` — beholdes; de er afhængighedsgrafen
- `domain`
- `availableOn: phone | pc | cloud`

`AssistantToolCatalog.ID` ophører som selvstændigt katalog. Dets reelle handlinger bliver specs i samme register — inkl. handoff-specs til sang/billeder/browser/arbejdsrum med den eksisterende `actions`-gate. Der skal træffes en eksplicit beslutning om app-handoffs, som i dag mangler eller kun findes i legacy: Arkade/spil og andre centrale appfunktioner skal enten være kanoniske handoff-specs eller ærligt uden for agentens rækkevidde.

`AgentBuiltTools` registreres som dynamiske specs fra PC’en, så løkken kan opdage dem gennem katalogopslag. Deres PC-side udførelse kan forblive ekstern, men de må ikke længere være usynlige for modellen.

`PhoneToolArguments.schema` slettes som selvstændig kontrakt; MCP-adapteren genererer sit skema fra `fields`, når en reel ekstern MCP-server er involveret.

### 8.2 Én eksekveringsvej og én router

**Én vej:**

`Loop → validate(spec.fields) → adgangsfilter → approval-gate → executing-checkpoint → direkte execute → AgentReceipt → commit`

- Lokale værktøjer kaldes direkte. MCP bruges kun som transport mod reelle eksterne servere, aldrig som in-process lag.
- Én router returnerer pr. tur `{location, modelID, role, partner/reviewer, reasonDA, hintSources}` og persisterer beslutningen som journal-event. `ModelRouter` og `PhoneSpecialistRouter` slås sammen; specialist-overrides og indlæring bevares som data ind i routeren.
- Intent/form/semantik er **hints**: De må rangere domæner/katalog, foreslå `requiredReads` og foreslå plan. De må ikke sætte `task.pending`, tømme kataloget eller vælge værktøj. Hvert hint logges som `HINT_APPLIED {kilde, slags, værdi, modellenFulgt}`.
- Sikkerhedsfiltre er ikke hints og omdøbes til adgangsfilter: konto/privat hukommelse, URL-port, delingsregler, `readOnlyTurn`, approval.

### 8.3 Værktøjsaktivitet i chatten

**Muse kan bygge i app-laget på eksisterende data efter godkendelse:**

| UI-element | Eksisterende datakilde |
|---|---|
| Plan-kort med trin og x/y bekræftet | `AgentWorkPlan` + `verifiedPlanProgress` |
| Værktøjslinje pr. kald: dansk titel, status, verificeret/ubekræftet, udfold med outputuddrag + kilder | `AgentRecord.workTimeline` (pr. kvitterings-ID) + `AgentReceipt` |
| Godkendelseskort med få nøglefelter i stedet for rå JSON | `.awaitingApproval` + `pending` + spec |
| Fejlkort med **Prøv igen** kun for replay-sikre læsninger | Uverificeret kvittering + eksisterende `retryableRead` |
| Aktivitetslog efter færdig, foldet under svaret | `deliverySteps` + `store.events(id)` |
| Domæne-/rutelinje (“Kiggede i Kalender”, “Skiftede til PC — …”) | Kræver de nye logfelter nedenfor for at være ægte |

Vigtig rettelse: `AgentRecord.stages` er én række pr. værktøjs**navn**, ikke pr. kald, og har ingen tidsstempler. UI skal bygges på `workTimeline`, ikke `stages`. `AgentTaskJourney` er kun retur-flowet, ikke en generel rejsevisning.

**Manglende datafelter til Codex:**

1. `AgentCall.createdAt` — ellers kan kø/ventetid ikke vises.
2. `AgentReceipt.startedAtMilliseconds`, `durationMs`, `route` og `fallbackUsed`. I dag findes kun `receivedAtMilliseconds` som sluttid.
3. Struktureret `ToolError` (§8.5).
4. `batchID` til parallelle kald.
5. Router- og hint-events med begrundelse.
6. Approval `decidedAt` og evt. scope, hvis scope senere godkendes.
7. `TOOL_CALL_END` committes i dag før `execute()` kaldes; enten flyttes END efter udførelse, eller UI/varighed udledes dokumenteret som `RESULT − START`.

### 8.4 Parallelle kald — kun hvor de er sikre

Mål: Ny valgfri envelope `{"calls":[{tool,input}, …]}` ved siden af den gamle enkelt-kalds form.

Parallel udførelse kun når **alle** gælder:

- `kind == read`, ingen approval, `replaySafe == true`;
- ingen afhængighedskant via `inputSources`/`sourceLinks` mellem kald i batchen;
- ikke samme værktøj + input;
- maks. 3 pr. batch lokalt.

Alle skrivninger, approval-kald, afhængige læsninger og paging i samme dokument forbliver serielle. Indeholder en batch en skrivning eller et approval-kald, nedgraderer appen ærligt til første kald serielt og logger `BATCH_DOWNGRADED` — den udfører aldrig tavst parallel skrivning.

Journal: Hele batchen committes atomisk før nogen udførelse; kvitteringer committes, efterhånden som de lander; finish-gaten venter på hele batchen; stall-/gentagelsestællere tæller pr. kald.

**Prioritet:** Parallelle kald kommer efter katalog, skemaer, fejl og måling. De sparer ture, men retter ikke et forkert værktøjsvalg.

### 8.5 Strukturerede fejl

Nyt bagudkompatibelt felt på `AgentReceipt`:

```text
ToolError {
  code: invalidInput | missingAccess | offline | denied | notFound |
        conflict | tooLarge | cancelled | unknownOutcome | internal
  messageDA
  modelHint
  retryable
  retryScope: sameCall | reformulate | userAction | none
  tool
  callID
}
```

- Modellen får kun `{code, modelHint}` i næste prompt — kort, fast tekst pr. kode, ikke rå `localizedDescription`.
- UI viser kun `messageDA` fra en fast tabel + Prøv igen, hvis fejlen er retrybar og `retryableRead` består.
- `unknownOutcome` ved en skrivning får **aldrig** Prøv igen — kun “Kontrollér”, som i dag.
- Validate-fejl og MCP-/transportfejl skal mappes til samme `ToolError`-kontrakt, så fejlklassen ikke afhænger af, hvilket lag der opdagede den.

### 8.6 To-trins katalogindlæsning i arkitekturen

- Kun kompakt/lokal profil bruger to trin som standard.
- Domæneindekset genbruger en udvidet rolle-/domænetaksonomi; modellen vælger domænet.
- Semantisk rangering må forudrangere domæner som logget hint.
- App-regler må kun anvende adgangsfilteret, aldrig vælge domæne via regex.
- PC/Cloud får fuldt katalog med fulde skemaer i ét trin, når kataloget efter adgangsfilter er under den aftalte grænse (forslag ≤20); over grænsen bruges samme domæneindeks.
- Brugeren ser kun en rolig aktivitetslinje, aldrig en domænemenu. Steering med almindelig besked skal kunne rette et forkert domæne.

---

## 9. Trinvis migration

Bagudkompat-regel for alle faser: Nye felter er optionale med defaults; `Reply.parse` accepterer altid den gamle enkelt-kalds form; gamle journaler/events læses uændret; ingen fase kræver, at eksisterende samtaler konverteres.

| Fase | Muse bygger (app-lag) | Codex bygger (motor) | Mål/port før næste fase |
|---|---|---|---|
| **M0 — Måling** | Testpakke-ark og resultatvisning uden produkt-UI | Journal-udtræk: `invalidReplies`, `tool_help`-runder, hardkodet-rute-andel, finish-gate-blokeringer, estimerede vs. faktiske tokens. Accept: baseline-tal for 07fbee5 kan produceres uden løkkeændring | Baseline for alle nøgletal. Ingen M1 uden dem |
| **M1 — Ét katalog** | Værktøjslinje i tråden på `workTimeline` | Ét register; legacy-handlinger og byggede værktøjer som specs; direkte lokal execute; `fields` på de 10 mest brugte først. Accept: ét definitionssted pr. navn; kvitteringsindhold uændret på M0-pakken; eksisterende tests består | Ugyldige navne/argumenter ikke værre end M0; `tool_help`-runder pr. opgave falder |
| **M2 — Hints i stedet for ruter** | Aktivitetslinje viser logget hint og modellens eget valg | Routing-ruter → hints; seedet `web_search` → `requiredReads`-hint; bevis-fuldførelser som navngivne efter-betingelser med regel-ID; research-rute på kvitteringen; FEJL-1/FEJL-2 afkobles fra deterministiske tjek/finish-gate. Accept: på flertydige testbeskeder er første trin modellens kald i journalen; sikkerhedsgates afviser som før | Hardkodet-rute-andel består kun af navngivne evidens-fuldførelser; samme slutstatus med/uden plan-`check` |
| **M3 — Fulde skemaer + to-trins + strukturerede fejl** | Domænelinje, fejlkort og godkendelseskort på strukturerede data | `fields` på alle specs; domæneindeks til lokal profil; fulde skemaer ≤20 på PC/Cloud; `startedAt`/`durationMs`/`route`/`ToolError` persisteres. Accept: ingen stigning i `tooLong`; varighed + rute kan vises for 100 % af nye kald | Måleprogrammets porte for lokal katalogstørrelse og parameternøjagtighed |
| **M4 — Parallelle læsninger** | Batch-visning: én planlinje, 2–3 værktøjslinjer udfyldes uafhængigt | `{"calls":[…]}`-envelope, batch-commit før udførelse, uafhængighedstjek, nedgradering + log ved skrivning. Accept: ingen afhængig eller skrivende batch udføres parallelt på testpakken | Målbar tidsbesparelse på uafhængige fler-læse-opgaver; nul nye stall-/gentagelsesfejl |
| **M5 — Fuld aktivitets-UX** | Plan-kort, godkendelseskort med felter, fejlkort med Prøv igen, aktivitetslog efter færdig, samlet Fortsæt ved genåbning | Kun resterende datahuller, fx approval `decidedAt`/scope hvis særskilt godkendt. Accept: alle UI-tal kommer fra persisterede/målte data | Brugeren kan besvare “hvad lavede den, hvor længe, med hvilket værktøj og hvilken rute?” ud fra loggen alene |

---

## 10. Reviderede Codex-opgaver

Fase 1’s C-1…C-9 bevares i retning, men præciseres og udvides:

- **C-1 Ét katalog, én kontrakt:** Udvidet fra “tre systemer” til 50 statiske navne + `AgentLocalTool.calendar` + dynamiske byggede værktøjer. `fields`-skema er en del af opgaven, ikke en senere detalje.
- **C-2 Intent kun som hint:** Opdeles i sikkerhedsfiltre (forbliver hårde), bevis-fuldførelser (navngivne efter-betingelser med regel-ID) og routing-hints (må ikke sætte `pending`). Seedet `web_search` bliver et `requiredReads`-hint.
- **C-3 Afkobl `completionCheck`:** Uændret og fortsat nødvendig. Deterministiske tjek skal køre uanset planmål; `hasGoal && !reviewed` må ikke alene nedgradere til `.needsHelp`.
- **C-4 Fuld beskrivelse — REVIDERET:** Ikke “fuld summary til alle 33”. Ny kontrakt er L0 én-linje til alle adgangstilladte + domæne-shortlist + fulde `fields`-skemaer til det lille valgsæt. Fuld summary i ét trin kun på PC/Cloud ved katalog ≤20 og kun, hvis M0/M3-målinger bærer det.
- **C-5 Én router:** Uændret, men routerbeslutning + hintkilder skal persisteres som events, så UI og måling kan se begrundelsen.
- **C-6 Synlig research-fallback:** Uændret; ruten skal ende som struktureret felt på kvitteringen (`route`, `fallbackUsed`), ikke kun som tekst.
- **C-7 PC-status med udløb:** Uændret og nu udtrykkelig forudsætning for eskaleringsarkitekturen.
- **C-8 Fjern lokal MCP-omvej:** Uændret; `PhoneToolArguments` må ikke overleve som anden kontrakt. MCP-skema genereres fra kanoniske `fields` ved reelle eksterne servere.
- **C-9 Ærlig baggrundsforventning + samlet Fortsæt:** Uændret.
- **C-10 NY — Måleprogram og testpakke:** 60 danske beskeder, faktorer og porte i §7.4. Ingen påstand om lokal katalogstørrelse eller “bedste model” må bruges i produktbeslutninger før denne pakke er kørt.
- **C-11 NY — Strukturerede fejl + tids-/rutedata:** `ToolError`, `createdAt`, `startedAt`, `durationMs`, `route`, `fallbackUsed`, hint-/router-events. Accept: validate-, execute- og transportfejl for samme fejl har samme `code`; UI kan udlede varighed for alle nye kald.
- **C-12 NY — Domæneindeks og eskaleringspolitik:** Domæne på hver spec, to-trins promptvej til lokal profil, escape/top-2, navngivne eskaleringstriggere og bruger-override. Accept: forkert domæne kan rettes uden ny samtale; hver eskalering har årsagskode + én-linjes forklaring i journal og UI.
- **C-13 NY — Parallelle uafhængige læsninger:** Først efter M3-portene. `{"calls":[…]}`-envelope, uafhængighedstjek mod `inputSources`, batch-commit og nedgraderingslog. Accept: ingen skrivning/approval/afhængig læsning udføres parallelt på testpakken.

---

## 11. Hvad der ændrer sig i forhold til Fase 1-planen

1. **Værktøjsvalg kan ikke længere behandles som ét punkt blandt ti.** Det er rundens arkitekturproblem og skal have sin egen M0–M4-sekvens.
2. **Statuskort-punktet udvides til reel værktøjsaktivitet:** plan-kort, værktøjslinjer pr. kald, godkendelseskort, fejlkort og efterfølgende aktivitetslog — bygget på `workTimeline`, ikke på en ny parallel jobmodel.
3. **“Fuld beskrivelse til modellen” trækkes tilbage som ubetinget mål.** Den erstattes af lagdelt beskrivelse + domæne-shortlist + fulde skemaer til små sæt.
4. **Hardkodede ruter deles i tre juridiske kategorier:** sikkerhedsfiltre bliver, bevis-fuldførelser navngives og logges, routing-ruter afskaffes som afgørelser.
5. **Katalogopgaven vokser:** Fase 1 talte tre systemer; Fase 1B finder 50 statiske navne, et fantomnavn (`calendar`), et tredje skemalag i MCP og dynamiske værktøjer med 0 modeladgang.
6. **Manglende app-dækning bliver et selvstændigt fund:** “Åbn mit spil” kan ikke løses af bedre valg, fordi værktøjet ikke findes i nogen model-løkke. Kanoniske handoff-specs skal dække de appfunktioner, produktet lover, at agenten selv kan finde.
7. **Måling kommer før løfter:** Fase 1’s realistiske efter-mål på 75–85 for UI-flader kan stå, men der kan ikke sættes et ærligt efter-tal på “automatisk værktøjsvalg”, før M0-testpakken er kørt. 95/100 for værktøjsbrug er ikke et designløfte; det er et måleresultat, der endnu ikke findes.
8. **Eskalering bliver en del af arkitekturen, ikke en fejlvej:** med årsagskode, synlig pilleskift og bruger-override — men først når PC-friskhed og cloud-forudsætninger er opfyldt.
9. **Approval-scope tilføjes ikke tavst:** Færre godkendelsesstop kræver persisteret scope og en særskilt brugerbeslutning. Indtil da er ét kald = ét ja fortsat den ærlige model.

---

## 12. Ærlig vurdering pr. placering

### iPhone-lokal

**I dag:** God til samtale og til enkelttrin, hvor kataloget tilfældigvis er indsnævret rigtigt, og bevisdisciplinen er stærk. Svag til frit valg, tværgående beskeder og flertrin: Modellen ser ofte kun navne, kataloget er afgjort på forhånd, fejl giver begrænset selvkorrektion, og hvert ekstra opslag koster en fuld lokal inferens.

**Kan blive:** En pålidelig lokal agent til enkelttrin og korte kæder, hvis domæne-to-trins + fulde skemaer til 3–5 værktøjer + strukturerede fejl består måleportene. Den kan ikke ærligt love frit valg blandt 33 fulde skemaer eller ChatGPT-lignende flertrinsadfærd. Den lokale gevinst er privatliv, offline og ægte målt hastighed — ikke maksimal agentintelligens.

### PC

**I dag:** Samme løkke og samme værktøjsprotokol; kun inferens-endepunktet skifter. PC’en giver potentielt større modeller/kontekst, men appen udnytter ikke en anden værktøjskontrakt, og PC-status kan være forældet.

**Kan blive:** Den bedste balance for brugeren: større lokal model, fulde skemaer til op til ca. 20 værktøjer, domæne-shortlist derover, parallelle læsninger og synlig eskalering — uden at data forlader hjemmet. Det kræver C-7-friskhed og at PC-backendens faktiske model-/kontekstvinduer måles; de er ikke efterprøvet i denne analyse.

### Cloud

**I dag:** Cloud bruges gennem samme rå-tekst-`Reply`-protokol som lokalt. Dermed udnyttes udbydernes native function calling, strict schema, parallelle kald og streaming ikke strukturelt, selv om modellen bagved kan være stærk.

**Kan blive:** Tættest på ChatGPT/Claude-niveau for værktøjsvalg og flertrin — hvis Codex bygger en cloud-adapter, der bruger udbyderens native værktøjskontrakt og oversætter resultater/fejl til FadedAIs kvitteringsmodel. Uden den adapter er cloud kun en stærkere tekstmodel bag samme smalle protokol. Privatliv og udbyderafhængighed er den bevidste pris.

---

## 13. Risici og det, der bevidst ikke ændres

### Risici

- **R1 Specialflows er evidensgarantier (høj):** Mail-par, kortvurdering og inbox-overblik sikrer fuldstændighed. Fjernes de som ruter uden at blive til efter-betingelser, vil modellen springe andet led over.
- **R2 Tokenomkostning (høj, lokal):** Fulde skemaer til 33 værktøjer kan æde hele det realistiske kontekstbudget. M3-porten “ingen stigning i `tooLong`” er en stopklods.
- **R3 Domæne- og batchfejl (mellem):** Forkert domæne og ny batch-envelope kan øge formatfejl. Modtræk: escape, maks. 2 domæneture, maks. 3 parallelle læsninger og seriel nedgradering.
- **R4 Godkendelsesfriktion (mellem):** Frier valg kan give flere approval-stop. Bundling af flere kald i ét ja afvises; scope kræver særskilt beslutning.
- **R5 Parallelle læsninger (mellem):** Net/batteri, kvitteringsrækkefølge i prompten og gentagelsestællere kan fejltolke batches. Derfor først efter M0/M3.
- **R6 Finish-ærlighed (mellem):** C-3 må kun afkoble planmålet — ikke udvande kravet om verificerede kvitteringer.

### Bevidst ikke ændret

- Kun `verified == true` tæller som bevis.
- Approval før skrivninger med `approval: true`; et `{question}` kan aldrig godkende.
- Ingen blind genudførelse af en usikker skrivning.
- Ingen tavs kilde-/model-fallback.
- Adgangsfiltre for konto, privat hukommelse, URL’er og delingsregler.
- `AssistantJobs` som separat mediejob-system og `AgentTaskJourney` som retur-specialflow tvinges ikke ind i værktøjsaktiviteten.

### Ikke efterprøvet statisk

- Om hardkodede ruter rammer rigtigt på brugerens virkelige beskeder.
- Om UI i dag abonnerer live på alle relevante `store.events()`.
- PC-backendens egen model-, kontekst- og værktøjslogik.
- Om de citerede tests findes, består eller dækker de foreslåede acceptkriterier.
- Reelle succesrater for nogen lokal model på danske, dikterede beskeder.
