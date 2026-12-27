# SELVKRITIK — Plan 11 Chat-runden, Fase 2

**Hold:** Uafhængigt kritikerhold (ingen filer ændret, intet push).
**Materiale efterprøvet:** De 18 samlede filer i `samlet/App/` mod baseline
`~/workspace/fadedai-plan11/` ved 07fbee5, holdenes rapporter A–F, patch-filerne
fra E og F, samt grep i hele baseline-træet (`App/`, `EngineLab/`,
`Dependencies/`, `Tests/`, `tools/`, `Widgets/`, `Shared/`).
**Metode:** Hvert fund nedenfor har kodebevis (fil + symbol + linje i den
SAMLEDE fil, medmindre andet er angivet). Linjenumre er fra de samlede filer.
Intet er kompileret eller kørt — som for holdene er kontrollen statisk.

---

## KRITISK

### SK-1 · Sletning af en samtale virker ikke for sessioner, der kun lever i et gemt slot — men brugeren får at vide, at den er slettet for altid
- **Fil/symbol:** `ChatSidebarView.swift:460` `ChatView.deleteConversation(_:)` +
  `ChatComponents.swift:343` `ChatArchive.sessions()`, `:364` `ChatArchive.remove(_:)`,
  `:398` `storedSlots()`.
- **Bevis:** `ChatArchive.remove` fjerner kun sessionen fra arkivlisten
  (`MigratedAppData.chatArchive()`); den rører ikke UserDefaults-slots.
  `ChatArchive.sessions()` — den liste, sidebaren viser — fletter arkivet med
  `storedSlots()` (alle UserDefaults-nøgler med præfikset `spaces.chat.`,
  filtreret til ikke-tomme sessioner, deduplikeret på id med arkivet først).
  Hovedchattens slot skrives af `persistCurrentSlot` under en adressebaseret
  `storageKey` (`App/HomePresentation.swift:403`: `chatSession(session)` med
  adresse/demo/offline). Skifter brugeren PC-adresse, bliver den gamle nøgle
  liggende med sin session — den session findes da KUN i slottet. For en sådan
  session er `remove` en no-op (dens `guard archive.contains … else { return }`
  returnerer uden fejl), `refreshHistorySessions()` genindlæser den fra slottet,
  og `deleteConversation` slutter alligevel med `chatNotice = "Samtalen er slettet."`
  (linje 505). Findes sessionen både i arkiv og i et gammelt slot, genopstår den
  efter sletning med slottets (ældre) snapshot. Samme fletning gælder
  `ChatArchive.turns()` (`ChatComponents.swift:389`), så de "slettede" beskeder
  også bliver i det afledte tur-indeks. Hold A's rapport nævner slot-resten for
  *fremmede* instanser, men koden melder succes ubetinget også i det tilfælde —
  og dialogteksten i `ChatSidebarView.deletionMessage` lover "slettes for altid".
  Det strider mod repoets slette-regel (ærligt omfang) i `AGENTS.md`.
- **Konsekvens:** En samtale, brugeren udtrykkeligt har slettet med
  for-altid-bekræftelse, kan stå i historikken igen ved næste genindlæsning.
- **Præcis rettelse:** Lad `deleteConversation` verificere resultatet, før der
  meldes succes: efter `ChatArchive.remove` + slot-oprydning kaldes
  `ChatArchive.sessions()` igen; står `targetID` stadig i listen, så meld
  ærligt "Samtalen kunne ikke slettes helt — den ligger i en gemt kopi på
  denne iPhone" i stedet for "Samtalen er slettet." Den fulde rettelse er, at
  sletningen også fjerner/overskriver enhver `spaces.chat.*`-slot, hvis
  afkodede session har `id == targetID` (samme scanning som `storedSlots()`),
  før succes meldes.

### SK-2 · `deleteConversation` ignorerer et mislykket samtaleskift ved den åbne samtale og melder alligevel succes
- **Fil/symbol:** `ChatSidebarView.swift:491-505` `ChatView.deleteConversation(_:)`.
- **Bevis:** Er målet den åbne samtale, er arkivet og kladden allerede slettet,
  når `switchConversation(to: empty, checkpoint: false)` kaldes. Resultatet
  bruges kun til at nulstille tre flag i `if`-grenen; i `else`-tilfældet (fx
  `persistCurrentSlot` fejler og skriver ikke den tomme session i slottet)
  gøres intet — og linje 505 sætter alligevel `chatNotice = "Samtalen er slettet."`.
  Slottet rummer da fortsat den gamle session, og `loadHistory()` ved næste
  appstart genindlæser den derfra: samtalen genopstår, selvom den blev meldt
  slettet. Til sammenligning stopper baseline `clearCurrentChat`
  (`ChatSidebarView.swift` baseline) ikke med en succesmelding, når skiftet
  ikke lykkes — den sætter kun shelf-oprydningen inden for samme `if`.
- **Konsekvens:** Samme falske slettebekræftelse som SK-1, ad en anden vej.
- **Præcis rettelse:** Fang resultatet: `let switched = targetID != sessionID || switchConversation(...)`.
  Kun ved `switched == true` (eller verificeret fravær i `ChatArchive.sessions()`)
  må succes meldes; ellers `chatNotice = "Samtalen kunne ikke lukkes og slettes. Prøv igen."`
  og ingen shelf-fjernelse.

---

## MELLEM

### SK-3 · `performTurnEdit`s oprydning i `removedTurns` er virkningsløs — en tidligere enkeltsletning kan fortrydes IND i den afkortede samtale
- **Fil/symbol:** `ChatMessageRow.swift:922` i `ChatView.performTurnEdit(_:newPrompt:)`;
  modbevis i samme fil `:987` `deleteTurn(_:)` og `ChatComponents.swift:660` `undoDelete()`.
- **Bevis:** Kommentaren ved linje 920-922 påstår, at forældede
  `removedTurns`-poster for de fjernede ture ryddes. Men `removedIDs` bygges af
  `turns[index...]` — ture, der stadig ER i `turns`. En tur i `removedTurns`
  er per definition fjernet fra `turns` af `deleteTurn` (den flytter turen fra
  `turns` til `removedTurns` med 5 sekunders fortrydsfrist). De to mængder er
  disjunkte, så `removedTurns.removeAll { removedIDs.contains($0.turn.id) }`
  kan aldrig matche noget. Scenarie: brugeren sletter en senere tur (fortryd
  vises), redigerer derefter en tidligere tur ægte (dialogen lover, at alt
  efter den fjernes "for altid"), og trykker Fortryd — `undoDelete()` indsætter
  den slettede tur igen på `min(deletion.index, turns.count)`, altså ind i den
  afkortede samtale, og `save()` persisterer den.
- **Konsekvens:** Indhold, redigeringsdialogen lovede var fjernet for altid,
  kan dukke op igen i samtalen inden for fortrydsfristen.
- **Præcis rettelse:** Ryd hele fortrydsstakken ved ægte redigering:
  erstat linje 922 med `removedTurns.removeAll()` (afkortningen ændrer alle
  indekser, så ingen gammel fortrydspost er gyldig bagefter), og ret
  kommentaren tilsvarende.

### SK-4 · Den rettede tekst går tabt, hvis `performTurnEdit` afviser efter editor-arket er lukket
- **Fil/symbol:** `ChatMessageRow.swift:487-493` `ChatTurnEditPresenter`
  ("Send rettet besked"-knappen) + `:889` `performTurnEdit(_:newPrompt:)`.
- **Bevis:** Knappen gør `let edited = text; center.clear(turn.id); perform(edited)`
  — arket lukkes og `@State text` kasseres, FØR `performTurnEdit` validerer.
  `performTurnEdit` kan derefter afvise med kun en `chatNotice` ved bl.a.:
  rettet tekst > 2.000 tegn (editoren har ingen længdegrænse eller tæller),
  en live telefonopgave på turen, eller kladde/materiale i composeren, der er
  kommet til, mens arket var åbent. I alle tilfælde er brugerens rettede tekst
  væk; kun den oprindelige besked står tilbage. Det er datatab i et flow, der
  handler om at rette tekst.
- **Konsekvens:** Lange eller uheldigt timede rettelser forsvinder ubemærket;
  brugeren opdager det først, når arket er væk.
- **Præcis rettelse:** Validér i presenteren, før der lukkes: deaktiver
  "Send rettet besked" ved tom tekst eller `text.unicodeScalars.count > 2_000`
  og vis en tegn-tæller/advarsel i arket; lad desuden `perform` returnere
  `Bool`, og kald kun `center.clear(turn.id)`, når den returnerer `true`
  (ved `false` sættes `draft = edited` som nødudvej, så teksten aldrig tabes).

### SK-5 · Private noter registreres som "brugt" på vejr-vejen, hvor `packed` aldrig bruges
- **Fil/symbol:** `AgentChatSending.swift:679` (`privateKnowledge`-porten),
  `:721-722` (`intent == .clarifyWeather`), `:776-778` (registreringen).
- **Bevis:** Porten ved linje 679 udelukker mailopslag, forbindelsesopslag og
  indledende netsøgning — men ikke `.clarifyWeather`. På den vej er svaret den
  statiske `AgentChatIntent.weatherQuestion`; der bygges slet ingen
  værktøjskørsel (`toolbox` er nil ved `.clarifyWeather`, linje 562), og
  `driver.respond(instructions: packed.text)` kaldes aldrig. Alligevel kører
  den fælles fuldførelsesblok ved linje 776-778 for alle svarveje og sætter
  `turns[index].memorySources` ud fra `packed.included` — så en note, hvis
  nøgleord matcher en vejrafklarings-besked, registreres som brugt, og
  `AnswerBasisView` (i `AgentMemoryView.swift`) viser den i sektionen
  "Private noter til agenten", som om den var sendt med i prompten. Det er
  præcis den falske registrering, Hold D's rapport påstår at have lukket
  ("de kendte omveje [er] lukket med porte") — én omvej manglede.
  (Samme mønster findes i baseline for hukommelsespunkter; for noterne er
  registreringen ny i denne runde og blev lovet korrekt.)
- **Konsekvens:** Grundlagsvisningen lyver om, hvilke private noter der var
  med i et svar — i den visning, hvis hele formål er ærlighed om kilder.
- **Præcis rettelse:** Tilføj `intent != .clarifyWeather` til porten ved
  linje 679 (samme sted som de øvrige udelukkelser), så både tekst og
  registrering er tomme på den vej.

### SK-6 · "Redigér besked" betyder nu to modsatte ting på de to chatflader
- **Fil/symbol:** `AgentChatContent.swift:174` (samlet, ændret af Hold F's
  Patch 3) mod `ChatMessageRow.swift` `quickTurnActions` (samlet).
- **Bevis:** Hold A omdøbte med rette den ikke-destruktive vej i hovedchatten
  til "Brug som kladde" og lod "Redigér besked" være den ægte, destruktive
  redigering (afkort + send igen). Men i den samlede `AgentChatContent.swift`
  står der stadig `Button("Redigér besked", systemImage: "pencil") { edit(turn) }`,
  og `AgentPhoneChat.edit(_:)` (`App/AgentPhoneChat.swift:798` baseline) gør
  det modsatte: den lægger kun prompten som kladde (`draft = turn.prompt`,
  `composerFocused = true`) og sletter intet. Hold A's rapport flagede
  eksplicit dette sted til koordinatoren; den samlede fil blev alligevel
  ændret (af F's Patch 3) uden navnerettelsen.
- **Konsekvens:** Samme knapnavn, samme ikon-familie, to forskellige
  konsekvenser — på den ene flade forsvinder historik, på den anden sker der
  ingenting destruktivt. Brugeren kan ikke forudsige knappen.
- **Præcis rettelse:** Omdøb knappen i `AgentChatContent.swift:174` til
  "Brug som kladde" (systemImage `square.and.pencil`, som hovedchattens
  kladde-knap), eller giv AgentPhoneChat en ægte redigering svarende til
  hovedchattens. Navnene skal betyde det samme på begge flader.

### SK-7 · Tone-gennemskrivningen er ikke atomisk, og dens fejltekster påstår det modsatte af, hvad der skete
- **Fil/symbol:** `AgentPersonality.swift:64` `saveStyle(_:bot:defaults:)`,
  `:74` `saveBehaviorTone(_:bot:defaults:)`; `AgentMemoryView.swift:514`
  (toneBinding-fejltekst); `AgentCustomizationView.swift:182-194` `save()`;
  `AgentPersonalityView.swift:47` `onChange(of: settings)`.
- **Bevis:** Begge hjælpefunktioner skriver de to lagre sekventielt uden
  transaktion: `saveStyle` gemmer personligheden FØRST og adfærdslaget
  bagefter; fejler andet skriv, er første lagret ændret — alligevel siger
  `AgentMemoryView`s fejltekst "Tonevalget kunne ikke gemmes begge steder.
  Intet er ændret i listen her". `saveBehaviorTone` har spejlvendt samme
  problem. I `AgentCustomizationView.save()` er bots og `behavior` allerede
  gemt (linje 187-188), når `saveBehaviorTone` kaldes (linje 194); fejler
  den, springes source/model-UserDefaults og `dismiss()` over, og beskeden
  siger "Ændringerne kunne ikke gemmes" — selvom det meste ER gemt, og
  personlighedsstilen nu kan afvige fra adfærdstonen, indtil næste valg.
  Samme delvise mønster i `AgentPersonalityView`s `onChange` (personlighed
  gemmes, derefter adfærd i samme do/catch med teksten "Dine ønsker kunne
  ikke gemmes.").
- **Konsekvens:** Ved en (sjælden, men mulig) lagringsfejl ender de to
  systemer netop i den modstrid, runden skulle fjerne — og brugerbeskeden
  benægter det.
- **Præcis rettelse:** Enten (a) skriv begge lagre i én samlet handling, hvor
  begge `Data`-kodninger laves FØR nogen af dem sættes i UserDefaults
  (kodning er det eneste realistiske fejlpunkt her), eller (b) ret
  fejlteksterne til det ærlige: "Tonen blev gemt det ene sted, men ikke det
  andet. Vælg den igen her, så de kommer til at stemme." — og lad
  `AgentCustomizationView.save()` fortsætte med defaults + dismiss og vise
  uoverensstemmelsen som advarsel i stedet for totalfejl.

### SK-8 · De nye opgavekort ignorerer indstillingen "Vis værktøjsaktivitet" — plankortet kan ikke slås fra
- **Fil/symbol:** `ChatComponents.swift:709` `ChatAgentTaskCards` /
  `:726` `ChatAgentPlanCard`; kaldesteder `ChatMessageRow.swift:154` og
  `AgentChatContent.swift:198`; indstillingen `ChatView.swift:222`
  `@AppStorage(AppStorageKeys.aiShowTools) var aiShowTools` med kontakt i
  `App/ChatControls.swift:739` (baseline).
- **Bevis:** Ingen af de to kaldesteder sender `showsToolActivity` videre til
  kortene, og ingen af kortene læser `aiShowTools`. Baseline-porten for
  planvisningen i tråden (`PhoneAgentTurnStatus`) inddrog indstillingen, og
  kvitteringsopsummeringen i samme visning gør det stadig. En bruger, der
  har slået "Vis værktøjsaktivitet" FRA, får nu alligevel den fulde
  arbejdsplan med værktøjsspecifikationer, kvitteringsuddrag (400 tegn) og
  kildelinks ved hver levende phoneTask-tur — på begge flader. Hold F's
  rapport nævner selv resten, men leveringen ændrer ikke på den, og
  koordinatorens fletning heller ikke.
- **Konsekvens:** En eksisterende brugerindstilling mister sin virkning på
  præcis den flade, den handler om.
- **Præcis rettelse:** Giv `ChatAgentTaskCards` en parameter
  `showsToolActivity: Bool` (læs `aiShowTools` på kaldestederne — de har den
  allerede i scope) og vis kun `ChatAgentPlanCard`, når den er sand.
  Godkendelses- og fejlkortet skal fortsat altid vises (de kræver handling).

### SK-9 · Hold F's kort er parallelle kopier af detaljens visninger i stedet for genbrug — og de er allerede drevet fra originalerne
- **Fil/symbol:** `ChatComponents.swift:688-1044` (hele Hold F-blokken) mod
  `PhoneAgentTasksView.swift:2120` `PhoneRouteProgress`, `:2260`
  `PhoneStepActions`, `:606` `approvalDetails` (samlet fil, uændrede
  originaler i detaljen).
- **Bevis:** `ChatAgentPlanCard.phaseText/stateText` kopierer
  `PhoneRouteProgress.describe/stateText` ordret; `stepDetails` kopierer
  detaljens med to ændringer (overskriften "Kilde ·" er blevet til
  "Om værktøjet ·", og der er tilføjet kvitteringsuddrag + kildelinks, som
  detaljen ikke viser); `ChatAgentApprovalCard.fieldNames` + ISO-formatering
  kopierer `approvalDetails`; `ChatAgentErrorCard`s `Pick`/valg-dialog er
  næsten ordret `PhoneStepActions`. Hold F's begrundelse var, at originalerne
  er `private` i en anden fil — men Patch 2 ændrede alligevel
  `PhoneAgentTasksView.swift` i samme runde, så en udtrækning til interne
  typer var mulig uden ekstra filer. Drift er allerede synlig:
  plankortet mangler detaljens dokumentlinje ("Dokumentet er gemt og læst
  tilbage" ved `deliveredDocumentID`) og bundforklaringen ("Rollerne er trin
  i samme opgave …"), mens det til gengæld viser rå kvitteringsuddrag, som
  detaljen bevidst ikke viser pr. trin.
- **Konsekvens:** To vedligeholdelsesflader for samme sandhed; næste rettelse
  i detaljen (fx en ny fase-tekst eller en skærpet kvitteringsregel) når ikke
  chatten, og omvendt. Det er det "nye parallelle system", rundens regler
  forbyder.
- **Præcis rettelse:** Udtræk `PhoneRouteProgress` og `PhoneStepActions` til
  interne (ikke-`private`) typer i `PhoneAgentTasksView.swift` eller en
  eksisterende delt fil, og lad både detaljen og `ChatAgentTaskCards` kalde
  dem; behold kun godkendelseskortets chat-specifikke "Se handling"-gren som
  ny kode. Indtil da: tilføj i det mindste dokumentlinjen i plankortet og
  afgør bevidst, om kvitteringsuddrag skal vises begge steder eller ingen.

### SK-10 · Sovende-kommentarerne lover en Dynamic Island-tilstand, der ikke findes — `.offline` når kun tekst + "zzz"-ikon i appen
- **Fil/symbol:** `BotComputerView.swift:334-341` (kommentar: "tonen .offline
  (→ FadedMascotState.sovende)"); `ChatView.swift:258-266`;
  `FadedVisualRound.swift` `Tone.mascotState` (samlet).
- **Bevis:** Efter Hold E's egen ændring tegner `FadedStatusBubble` ingen
  figur overhovedet — `.offline` viser udelukkende teksten "PC offline" og
  tone-ikonet "zzz". Grep i hele træet viser, at `Tone.mascotState` har
  præcis ÉN tilbageværende forbruger: `App/SettingsOverview.swift:599`
  (`StatusBubblePreview.note`, en forklarende tekst i indstillinger).
  Hverken `Shared/RenderActivityAttributes.swift` (ContentState har intet
  maskotfelt), `App/RenderActivity.swift` eller `Widgets/FadedAIWidgets.swift`
  læser `mascotState`/`.sovende` — der findes ingen kanal, ad hvilken
  "sovende" kan nå Dynamic Island. Hold E's rapport siger dette ærligt i
  §3c, men kodekommentarerne i de samlede filer (og koblingens navn,
  "Sovende-kobling") siger det modsatte og vil blive læst som sandhed af
  næste runde.
- **Konsekvens:** Dokumentationen i koden overlover: ingen maskot sover
  nogen steder; kun en tekstboble i appen har ændret sig.
- **Præcis rettelse:** Ret kommentarerne i `BotComputerView.swift:334-341`
  og `ChatView.swift:258-265` til fx: "Viser tonen .offline som tekst i
  appen. Maskottens sovende-tilstand på Dynamic Island kræver et
  tilstandsfelt i ContentState og er IKKE koblet (Codex-opgave)." Samme
  rettelse i leveringsopsummeringen til brugeren.

---

## LAV

### SK-11 · Plankortet står altid åbent og vises for alle færdige opgaver — i modsætning til detaljens og den gamle trådvisnings adfærd
- **Fil/symbol:** `ChatComponents.swift:731` `@State private var expanded = true`
  i `ChatAgentPlanCard`; gating i samme fils `body` (kun `!timeline.isEmpty`).
- **Bevis:** `PhoneRouteProgress` initialiserer `expanded = task.state != .completed`
  (dens `init(task:)` i baseline `PhoneAgentTasksView.swift`), og den gamle trådport
  viste kun planen for færdige opgaver ved `stages.count > 1 || showsToolActivity`.
  Nu får hver levende færdig opgave i transskriptionen en åben plan med alle
  trin udfoldet som udgangspunkt, på begge flader.
- **Konsekvens:** Lange, støjende historikker; strider mod brugerens ønske
  om rolige flader.
- **Præcis rettelse:** Initialisér `expanded` fra opgavens tilstand ved
  første visning (`task.state != .completed`), som `PhoneRouteProgress`
  gør, og overvej samme completed-port som før (kun ved flere trin eller
  slået-til værktøjsaktivitet — jf. SK-8).

### SK-12 · `swipeActions` på historikrækkerne er død kode
- **Fil/symbol:** `ChatSidebarView.swift:329` `row(_:)` `.swipeActions(...)`;
  containeren er `ScrollView` + `LazyVStack` samme fil `:68-69`.
- **Bevis:** SwiftUI hædrer kun `swipeActions` i en `List`. Koden indeholder
  selv kommentaren om det (linje 324-328), og Hold A's rapport indrømmer
  resten — men markeringen står tilbage i den samlede levering og ligner en
  virkende funktion for enhver senere læser (og for brugeren, hvis den
  beskrives som leveret).
- **Præcis rettelse:** Fjern `.swipeActions`-blokken fra `row(_:)`, indtil
  listen evt. flyttes til en `List` i en særskilt runde; slet/omskriv
  kommentaren, så den ikke beskriver en ikke-eksisterende handling.
  Menuvejen ("Slet samtale"/"Omdøb samtale") er den eneste reelle og er i orden.

### SK-13 · Sletning rydder kun den scoped kladde under DENNE ChatView-instans' `storageKey`
- **Fil/symbol:** `ChatSidebarView.swift:487-490` i `deleteConversation(_:)`;
  nøgledefinition `App/ChatView.swift:801-803` (baseline) `draftKey(storageKey:owner:session:)`.
- **Bevis:** Den scoped kladdenøgle indeholder `storageKey`. Hovedchattens
  `storageKey` er adressebaseret; en samtale, der tidligere var åben under en
  anden PC-adresse (anden `storageKey`), har sin scoped kladde under en nøgle,
  `deleteConversation` ikke fjerner. Dialogen lover, at "dens kladde slettes".
  (Den filbaserede kladde via `MigratedAppData.saveChatDraft("", sessionKey: chatSession(targetID))`
  ryddes korrekt.)
- **Konsekvens:** En kladderest kan overleve sletningen under en gammel
  forbindelsesnøgle. Lille, men omfangsteksten er ikke helt sand.
- **Præcis rettelse:** Scan UserDefaults for nøgler, der slutter med
  `".\(targetID.uuidString.lowercased())"`-suffikset fra `draftKey`-mønstret
  (begge ejere), og fjern dem — eller indsnævr dialogteksten til "dens kladde
  her slettes".

### SK-14 · "Regenerér svar" mangler `ownerNeedsSelection`-deaktiveringen, som dens naboknapper har
- **Fil/symbol:** `ChatMessageRow.swift` `quickTurnActions` (samlet, knappen
  "Regenerér svar") mod "Ny gren herfra" i samme funktion.
- **Bevis:** "Ny gren herfra" er deaktiveret ved `ownerNeedsSelection`;
  "Regenerér svar" er det ikke. Tryk uden valgt ejer lægger prompten som
  kladde via `restoreDraft`, hvorefter `send(via:)` afviser med "Vælg en AI
  til samtalen først." — ingen skade, men adfærden er inkonsistent, og
  `regenerateReply` selv (linje 860) har heller ingen ejer-guard, hvor
  `performTurnEdit` i det mindste er utilgængelig, fordi dens knap ER
  deaktiveret ved `ownerNeedsSelection`.
- **Præcis rettelse:** Tilføj `|| ownerNeedsSelection` til
  `.disabled(...)` på "Regenerér svar", og tilføj samme guard øverst i
  `regenerateReply(_:)` for symmetri med de øvrige veje.

### SK-15 · Døde parametre og ubrugte miljøværdier efterlader falske spor
- **Fil/symbol:** `FadedVisualRound.swift` `FadedStatusBubble` (parametrene
  `bot` og `usingHeadsetClip`); `ChatComponents.swift:726/895/973`
  (`@Environment(\.fadedPalette) private var palette` i de tre F-kort).
- **Bevis:** Efter portrætfjernelsen læses `bot` og `usingHeadsetClip` ingen
  steder i `FadedStatusBubble.body` (kun `previewFigure` styrer stadig
  `inline`); 12 kaldesteder i træet sender fortsat argumenter, der ingen
  virkning har (fx `ChatView.swift:252` `usingHeadsetClip: voiceMode`).
  Tilsvarende erklærer alle tre nye kort i `ChatComponents.swift` en
  `palette`-miljøværdi, som ingen af dem bruger (kun advarsler, ingen fejl).
  Hold E dokumenterer parameter-resten ærligt; den er harmløs, men bør ikke
  blive stående som tavs gæld.
- **Præcis rettelse:** Fjern `palette`-deklarationerne fra de tre kort nu
  (nul risiko), og planlæg parametrene `bot`/`usingHeadsetClip` til én
  samlet oprydning med alle kaldesteder — eller markér dem udtrykkeligt
  `@available(*, deprecated)`-agtigt i en kommentar ved structen, så ingen
  tror, de styrer noget.

---

## Efterprøvet og fundet I ORDEN

- **Signaturbrud på tværs af repoet — ingen fundet.** Grep i hele træet
  (`App/`, `EngineLab/`, `Dependencies/`, `Tests/`, `tools/`, `Widgets/`,
  `Shared/`): `compactChoice` findes kun i baseline-`ChatComposer.swift`
  (definition + det ene kald, begge opdateret i den samlede fil).
  `ChatResponseDepthButton`s øvrige kaldere — composer-panelet
  (`ChatComposer.swift:298` baseline) og `App/OfflineStudioChat.swift:290` —
  brugte allerede formen uden `compactChoice` og kalder fortsat gyldigt.
  `Tone.youngYNImage`, `YoungYNStatusPortrait` og `YoungYNSheets` havde kun
  interne forbrugere i `FadedVisualRound.swift` (alle fjernet samme sted).
  `effortPicker` fandtes kun i baseline-`PCModelsView.swift`; den samlede
  `PCModelsView.swift` har 0 hits på `effortPicker`, `typeSize` og
  `dynamicTypeSize`. `ChatShelfAction` har kun én switch-kæde
  (`changeShelfMark` + `ChatShelfMark.change`-lukningen), og begge er
  opdateret til de nye cases i den samlede `ChatSidebarView.swift`.
  `FadedStatusBubble`s signatur er uændret, så alle 12 kald (9 flader) kalder
  fortsat gyldigt. Ingen exhaustive switches uden for de 18 filer brydes.
- **Hold D's synlighedsændring — ingen navnekollision.** Grep i hele træet:
  `AgentPrivateKnowledgeStore`/`AgentPrivateKnowledgeView` er defineret
  præcis ét sted (den samlede `AgentPersonalityView.swift`); ingen
  enslydende symboler i andre filer/moduler. `tools/AgentPrivateKnowledgeChecks.swift`
  bruger kun `AgentPrivateKnowledge` fra `AgentPersonality.swift` og er
  upåvirket. De nye symboler (`ChatAgentTaskCards`, `ChatTurnEditCenter`,
  `matchedEntries`, `saveStyle`, `saveBehaviorTone`, `choiceTitle`,
  `deleteConversation` m.fl.) fandtes ikke i baseline — ingen kollisioner.
- **`ChatShelfMark.customTitle` er bagudkompatibel.** Feltet er
  `String? = nil` i en syntetiseret `Codable`-struct; gamle
  `faded.chat.shelf.v1`-data uden nøglen afkodes som `nil` (valgfri
  egenskaber afkodes med `decodeIfPresent`), og `ChatShelfMark.change`
  fjerner fortsat poster, der er lig standarden — en ryddet titel efterlader
  ingen tom post. `setCustomTitle` trimmer, afkorter til 120 tegn og
  normaliserer tom → `nil` som beskrevet.
- **Slettekæden er korrekt koblet i hovedsporet.** Menu-knap
  (`ChatSidebarView.sessionMenu`) → `deletionTarget` → bekræftelsesdialog
  bundet med `presenting:` → `changeMark(id, .delete)` → den eksisterende
  `changeMark`-kanal fra `ChatView` (uændret kaldested) →
  `changeShelfMark` → `deleteConversation` → `ChatArchive.remove` (samme
  ejer/vej som baseline `clearCurrentChat`). Live-opgave-spærren findes både
  i dialogen (`hasLiveTask`) og autoritativt i sletningen
  (`conversationHasLiveTask`), med samme tilstandsmængde som
  `ChatShelfTaskStatus`; PC-udbakke-spærren er korrekt spejlet fra
  `clearCurrentChat`. Omfangsteksten er sand for arkivsporet: noter er
  globale, mediefiler ejes af bibliotekerne, opgaver af
  `PhoneAgentCoordinator` — ingen af delene røres af `ChatArchive.remove`
  (jf. dog SK-1/SK-2/SK-13 om slot- og kladderester).
- **`performTurnEdit`/`regenerateReply` bruger den eksisterende sendevej.**
  Begge går via `restoreDraft` + `send(via: resolvedRoute)` som
  `retryWithModel`; `resolvedRoute` beregnes efter kladden er sat, så
  Auto-valget rammer den rettede prompt. Afkortningen
  (`turns.removeSubrange(index...)` + bogmærkeoprydning som i `deleteTurn` +
  `sentPhotos`-oprydning + `save()` før `send`) er korrekt, og editor-arket
  præsenteres af `ChatTurnEditPresenter` ved rækken via
  `ChatTurnEditCenter` — der er reelt ingen ny `@State` i `ChatView`.
  2.000-tegnsgrænsen i `performTurnEdit` svarer til sendevejens egen grænse
  (`ChatTransport.swift:507` baseline). Regenerérs semantik (nyt svar som ny
  tur, gammelt svar bliver stående) er den samme som `retryWithModel`s og
  er ærligt beskrevet i koden. (Forbehold: SK-3 og SK-4.)
- **Hold B's inset og målerport er korrekte.** Der er præcis ét
  `sourcePicker`-visningssted tilbage i den samlede `ChatView.swift`
  (insettet, linje 589); den faste ikke-faded række er væk.
  `defaultScrollAnchor`-linjerne (547-548) og `compactEditing`-porten (559)
  er uændrede i forhold til baseline — ingen kode antager den gamle faste
  række. Målerporten er uændret ordret: kun `.phone`-kilde, kun en reel
  `GGUFPhoneRuntime.lastProfile`-prøve med endelig hastighed > 0 eller reel
  kontekstbrug; ingen prøve → ingen måler → ingen opfundne tal.
  `ChatSampleMeter`s paletskift (`palette.cyan`/`palette.text`) er reelle
  tema-tokens (`DesignSystem.swift:164/160` baseline). Dybdeknappens
  `levels`-filter bevarer enum-rækkefølgen og viser en gemt
  simple/thorough/maximum-værdi ærligt med eget navn uden at omskrive den.
- **Hold C's `spacesBar`-ændring er virkningsfuld og sikker.**
  `HomeView.homeContent` (baseline `App/HomeView.swift:300-330`) placerer
  `spacesBar` som VStack-led UNDER TabView'en med reserveret layouthøjde —
  ikke som overlay — og `FadedDockKeyboardVisibility` skjuler den ved åbent
  tastatur. `FadedWorkDockEntry` er fortsat skjult i chat via sin egen
  betingelse (`space != .notes`, samlet `HomeNavigation.swift:47`), og
  `MuseActivityStrip` har sin egen, urørte `.notes`-udelukkelse.
  `MusicMiniPlayer` og `SongActivityLink` er begge selvskjulende uden
  aktivitet, så ændringen koster 0 højde i tomgang.
- **Hold C's mediekort er korrekt gated.** `StudioClipTransferButton` står
  kun i `job.isVideo`-grenen af `ChatMediaResult.result(_:)` (samlet
  `AssistantJobsView.swift:466-474`), med signaturen
  `(url:title:onPause:)` identisk med de tre eksisterende kaldesteder, og
  knappen selvskjuler via `GamingClipStorage.studioFolder(for:) != nil` —
  den kan ikke optræde på sangjobs eller uegnede filer. Sang-knappen står
  kun i `!job.isVideo`-grenen og kun, når `songJob(for:)` finder en reel
  sang (telefon → katalog → `SongLibrary().storedJob(trackID(_:))`).
  `chooseRevision(_:prefersPhone:opensSheet:)` kaldes med `opensSheet: false`,
  og det eneste ark er kortets eget `.sheet(isPresented: $showSongRevision)`
  (linje 447) — intet dobbelt-ark fra `SongStudioView`s `showRevision`, og
  `chooseRevision` afviser selv ufærdige sange/travle motorer.
- **Hold D's sending-wiring er korrekt i hovedsporet.** Porten ved
  `AgentChatSending.swift:679-686` kræver samtidig: `source == .phone`
  (PC/cloud kalder slet ikke — notetekst forlader ikke iPhone),
  `allowMemory` (som på telefonnetop er `memory_search`-adgangen),
  `!isMethod`, `keepHistory`, intet dokument, hverken mail- eller
  forbindelsesopslag, ingen indledende netsøgning, tråden ikke på pause
  (samme `transcriptSessionID` som hukommelseskaldet) og hukommelsen slået
  til for botten. `Book.context`/`matchedEntries` bruger samme verificerede
  matchning (ejer-tjek i `verified(for:)`, kun `enabled`-noter, samme
  scoring/sortering/`prefix(3)` som baseline — refaktoreringen er
  adfærdsidentisk, og `tools/AgentPrivateKnowledgeChecks.swift`s
  forudsætninger holder fortsat). Registreringen sker kun, når
  `packed.included` reelt indeholder `"private-knowledge"` (tomme blokke
  springes over af `AgentModelContract.pack`, og overfyldte udelades) —
  med SK-5 som eneste fundne undtagelse. `AnswerBasisView` slår id'erne op
  i bottens EGEN notebog (nøglet på `bot.id`, verificeret ved `read()`) og
  viser dem som egen gruppe med 240-tegns-afkortningen fra prompten;
  `deletedUsedCount` tæller kun id'er, der hverken er punkt eller note.
- **Hold E's portrætfjernelse er komplet og layout-sikker.** Grep i den
  samlede `ChatMessageRow.swift`: 0 hits på `FadedMascotFigureView`,
  `FadedYNStill` og `mascot.status` — E's patch er anvendt ordret
  (`FadedArtwork(.mark)` 22×24 i den bevarede 36×36-cirkel; `VillageBotAvatar`
  for andre bots bevaret). I `FadedVisualRound.swift` er portræt, klip,
  `YoungYNStatusPortrait`, `YoungYNSheets` og `Tone.youngYNImage` fjernet
  uden tilbageværende referencer; `Tone.mascotState` er bevaret, fordi
  `SettingsOverview.swift:599` bruger den. Ingen af de 9 boble-flader
  reserverede selvstændig plads til portrættet (det var første led i boblens
  egen række; i mørkt tema bevares pillens `minWidth: 146`). De to nye
  offline-signaler er ægte: `BotComputerView` `client == nil` ⇔ `api == nil`
  er samme signal som vælgerens "PC · offline" (baseline linje 427), og
  `ChatView`s gren bruger stedvælgerens egen betingelse
  `api == nil || pcEngineOffline` — ikke `!pcReadyForText`. (Dokumentations-
  forbeholdet er SK-10.)
- **Hold F's Patch 2 og 3 er anvendt korrekt og komplet.**
  `PhoneAgentTurnStatus` (samlet `PhoneAgentTasksView.swift:2841`) har fået
  fjernet både `PhoneRouteProgress`-blokken og `PhoneStepActions`-kaldet;
  begge strukturer lever videre og bruges fortsat i detaljen (samlet linje
  318 og 333 i `PhoneAgentTaskDetail`, linje 1160 i opgavekortet) — de er
  IKKE blevet døde kode. `showsToolActivity` er stadig meningsfuld
  (kvitteringsopsummeringen i samme body). Patch 3 i
  `AgentChatContent.swift:193-200` og Patch 1 i `ChatMessageRow.swift:150-156`
  er anvendt med `liveAnswer`/`liveTaskAnswer`-porten, så kortene kun vises
  ved den levende tur. Der findes kun de to `PhoneAgentTurnStatus`-kaldere i
  træet, og begge har fået kortene — ingen flade har mistet plan/genoptagelse.
- **Hold F's kort holder deres egne sikkerhedsregler.** Plankortet bruger
  `task.workTimeline` (pr. kald), ikke `task.stages`; ingen tider ud over
  kvitteringens `receivedAtMilliseconds` og `task.updated` vises, og der er
  ingen rute/varighed/batch. "Prøv igen" tilbydes kun i grenen, hvor
  `task.retryableRead(using:)` returnerer et kald (dens egne krav:
  paused/needsHelp, ingen `hasUncertainChange`, intet pending/approved,
  sidste kvittering ubekræftet læsning, `replaySafe`, ikke tidligere afvist),
  og `hasUncertainChange` vises altid uden knap. Godkendelseskortet viser
  aldrig rå JSON: ved `create_page`/`update_page` og ved uparselig/flad-tom
  input vises kun "Se handling" til detaljen — ingen blind Godkend-knap —
  og ved parsede felter er Godkend/Afvis de samme
  `coordinator.approve(_:call:)`/`reject(_:owner:)`-kald som i detaljen.
  De to typeinferens-punkter, F selv nævner, er efterprøvet mod baseline:
  `if let receipt {`-forkortelsen bruges allerede i baseline
  (`App/AgentAppointmentChange.swift:258` m.fl.), og det ternære
  `[:]`-dictionary i godkendelseskortet får sin type fra
  `PhoneAgentTools.object`s `[String: String]`-returtype — begge mønstre er
  uproblematiske for compileren, så vidt statisk kontrol kan afgøre.
  `import PhoneAgentCore` i `ChatComponents.swift` er nødvendig og korrekt
  (modulet er linket i app-targetet, jf. pbxproj).
- **Fletningerne fra koordinatoren er korrekte.** Diff af hver holds egne
  filer mod de samlede viser kun de forventede fletninger:
  `ChatMessageRow.swift` = A's fil + F's Patch 1 + E's portræt-patch, intet
  andet; `ChatView.swift` = B's fil + E's offline-gren (og omvendt), intet
  andet; alle øvrige holds filer er identiske med deres leveringer. Alle 18
  samlede filer er i parentes-/tuborgbalance (rå tælling: differencer 0).
- **Danske tekster og ærlighed i de nye flader (ud over fundene).** Ingen
  opfundne tal, tider eller ruter i de nye kort/bobler/dialoger; alle viste
  værdier kommer fra de citerede datakilder. Slette- og redigeringsdialogerne
  står ved emnet med omfangstekst før handlingen, som repoets `AGENTS.md`
  kræver (med de præcise huller i SK-1/SK-2/SK-13). Ingen nye parallelle
  datamodeller eller lagre er indført — alle ændringer genbruger eksisterende
  ejere (`ChatArchive`, `AgentPrivateKnowledgeStore`,
  `PhoneAgentCoordinator`, `SongStudioSession`, shelf-metadata).

---

# Tillæg: Rettelser anvendt før push (koordinator)

Alle 15 fund er håndteret før push. Status pr. fund:

| Fund | Alvor | Rettelse |
|---|---|---|
| SK-1 | Kritisk | Sletning omskrevet: ny `ChatArchive.removeFromSlots(_:)` fjerner samtalen fra alle gemte pladser; succes meldes kun, når samtalen beviseligt er væk. |
| SK-2 | Mellem | Kladder ryddes nu under ALLE storageKey-/ejer-varianter (slut-match på `"."+uuid`), ikke kun den aktive. |
| SK-3 | Mellem | Virkningsløs `removedTurns.removeAll { … }` erstattet af `removeAll()` + forklarende kommentar. |
| SK-4 | Mellem | `performTurnEdit` returnerer Bool; arket lukkes kun ved succes; tegntæller "N / 2.000 tegn", send deaktiveret over 2.000. |
| SK-5 | Mellem | Private noter pakkes ikke længere ind ved `clarifyWeather` — samme fradrag som de øvrige porte. |
| SK-6 | Mellem | AgentPhoneChat-menuens kladde-handling omdøbt "Redigér besked" → "Brug som kladde". |
| SK-7 | Mellem | Kod-først-atomaritet: begge lagre JSON-kodes, før noget skrives (`saveStyle`/`saveBehaviorTone` + `AgentPersonalityView.onChange`); delvis fejl i `AgentCustomizationView` meldes nu ærligt som advarsel uden at benægte det gemte. |
| SK-8 | Mellem | `ChatAgentTaskCards` gates plankortet på `aiShowTools` ("Vis værktøjsaktivitet"); godkendelses-/fejlkort vises altid. |
| SK-9 | Mellem | Minimal rettelse anvendt: dokumentlinje tilføjet plankortet + overskrift rettet til detaljens "Kilde ·". Den parallelle kopi af trinvisningen er en bevidst, navngiven rest → Codex-opgave C-18 (udtrækning kræver compiler). |
| SK-10 | Mellem | Kommentarer i BotComputerView/ChatView rettet: `.offline` vises kun som tekst + zzz-ikon i appen; sovende på Island er IKKE koblet (C-15). |
| SK-11 | Lav | Plankortets `expanded` initialiseres fra `task.state != .completed` som i `PhoneRouteProgress`. |
| SK-12 | Lav | Død `.swipeActions`-blok fjernet fra historikrækkerne (de bor ikke i en List); kommentar rettet. |
| SK-13 | Lav | Løst med SK-1/SK-2-omskrivningen (samme rodårsag: ufuldstændig slettevej). |
| SK-14 | Lav | "Regenerér svar" deaktiveres nu også ved `ownerNeedsSelection`, med guard i `regenerateReply`. |
| SK-15 | Lav | Ubrugte `@Environment(\.fadedPalette)` fjernet fra de tre nye kort; note ved `FadedStatusBubble` om at `bot`/`usingHeadsetClip` bevares for kaldested-kompatibilitet uden visuel effekt. |

Efter rettelserne er parentes-/tuborgbalancen på alle 18 filer genverificeret identisk med baseline. Intet er kompileret eller funktionstestet.
