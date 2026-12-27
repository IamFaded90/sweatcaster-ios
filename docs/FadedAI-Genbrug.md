# Genbrug i FadedAI · beslutningsark

Grundlag er den lokale app med iOS 18 som minimum og de referencer, der står nederst. Kun baggrunden, indstillingen og den lille Film-ændring ligger i patches. De øvrige punkter er forslag.

## Chat og Arbejde

| Område og eksisterende kode | Bedste kandidat og konkret gevinst | Valg og risiko |
|---|---|---|
| ChatHubPresentation.swift / ChatAttachmentTile og ChatComposer.swift / ChatPhoneContextButton | B / ContextCards.swift viser titel, kilde, størrelse og uddrag sammen | Tilpas senere. Map kun allerede valgte kilder til ContextChunk. Send onOpenSource til appens kildevisning. Standardåbning af en URL kan ellers føre ud af appen. |
| AssistantJobsView.swift og AgentTaskJourneyView.swift | B / TaskRows.swift har fire statustyper og detaljer i liste eller kapsler. C / WorkTaskView.swift samler spørgsmål og filvisning. | Tilpas B som kompakt læsevisning pr. eksisterende opgave-id. Behold appens historik. C trækker eget præsentationslag med ind og kan skjule særskilte pause- og godkendelsestilstande. |
| PhoneAgentTasksView.swift / retryProblem og AssistantJobsView.swift / resume | C / WorkTaskPresentationState.swift kan holde styr på et afklaringsspørgsmål. B / TaskRows.swift kan vise fejlet deltrin. | Tilpas visningen. Vis sidste bekræftede trin og kun de handlinger motoren tilbyder. En ny afsendelse kan ellers gentage et eksternt resultat. Ingen ny retry-motor. |
| ChatComponents.swift / ChatAgentApprovalCard og TeamViews.swift / TeamApprovalCard | B / ApprovalCard.swift kan bevare delvise svar. Webeksemplet Expired Approval viser en tydelig udløbet tilstand. | Tilpas kun udløbsvisning efter aftale med hovedchatten. Deaktivér handlinger ved udløb, vis mål og omfang. Lokal submitted er ikke bevis for godkendelse. |
| Components.swift / FadedDiff og CodeBatchViews.swift / FadedDiffLine | B / DiffTable.swift opsummerer inkluderede tilføjelser og fjernelser | Behold linjevisning og kopiering. Tilpas et skrivebeskyttet resumé over diffen. Fravælg rækkevalg uden understøttelse af delvis anvendelse. |

## Film og Video

| Nuværende løsning | Kandidat | Valg og risiko |
|---|---|---|
| CastBrowserScreen.swift, PhoneFilmHistory.swift og VideoReviewViews.swift | S / SWComponent/Display/SWVideoPlayer+iOS.swift har AVKit, miniature og callbacks ved fuldskærm | Fravælg som erstatning. Ny afspiller kan miste session, cast og genoptagelse. Genbrug kun idéen om tydelige start- og slutpunkter for pause af baggrund. |
| LibraryProfile.swift / LibraryPosterCard åbner LibraryDetailView som sheet | M / video/netflix/DESIGN-swiftui.md har PosterTile. S / SWAnimation/SWTransition.swift tilbyder generiske effekter. | Tilpas senere med iOS 18 matchedTransitionSource og navigationTransition(.zoom) med id for både række og titel. Bevar standardovergang ved Reducer bevægelse, hero eller manglende kilde. Undgå dobbelt id når en film vises to steder. |
| LibraryProfileContent har loading, failed og loaded. VideoEditorView.swift har ContentUnavailableView. | S / SWComponent/Feedback/SWLoading.swift lægger en fuldskærmsflade over siden. B / LoadingState.swift har animeret pladsholder. | Implementeret lokalt med indbygget ProgressView med etiket og lodrette fejlhandlinger ved stor tekst. Ingen ekstra animationsur. Bevar prøv igen og åbn i browser. Vis kun tom tilstand ved bekræftet tomt svar. Manglende indhold kan være indlæsningsfejl. |
| VideoEditorPlayerStageView.swift og VideoExportSheet.swift har fremdrift | S / SWAnimation/SWBeforeAfterSlider.swift gør to billeder sammenlignelige | Tilpas senere til to allerede genererede stillbilleder. Fravælg i afspilning, hvor to tidslinjer eller nye dekodere kan komme ud af takt. |

## Musik og indstillinger

| Nuværende løsning | Kandidat | Valg og risiko |
|---|---|---|
| MusicPlayingView.swift har tom kø og prøv sangen igen. MusicPlayer.swift gendanner kø og position. | S / SWComponent/Display/SWStatusBadge.swift har fem semantiske roller. M / music/apple-music/DESIGN-swiftui.md prioriterer systemtekst. | Tilpas én status ved afspilningskontrollen fra eksisterende tilstand. Brug tekst plus symbol og palettens kontrast. Undgå en ny statusmodel eller ekstra polling. |
| SettingsOverview.swift og SettingsViews.swift bruger søgning, eksempel og AppStorage | S / SWModule/SWSetting/SWSettingView+iOS.swift har generiske sprog- og delingsfunktioner | Fravælg skabelonen, som ville indføre parallelle præferencer. Implementeret søgeord, korrekt pausestatus og skjult farveskyder når den ikke virker. |
| App/DesignSystem.swift og FilmDesign.swift havde forskellige lag og lokal omfarvning | S / SWAnimation/SWMetal/SWInkSmoke.swift og SWInkSmoke.metal | Tilpasset. Genbruger lokal shader og MIT-tekst. Genskaber originalens parametre. Kontroller GPU, læsbarhed, pauser og SwiftPM-resourcer på enhed. |

## Separat arkitekturvurdering

- App/ModelRouter.swift vælger mellem telefon og PC. [OmniRoute / src/domain/fallbackPolicy.ts](https://github.com/cheaper-inference/OmniRoute/blob/9420e2cf162d4c2b2e5bb791608a651380154a20/src/domain/fallbackPolicy.ts) kan sammensætte og filtrere alternative ruter. MIT, Node >=22.22.2 og <23 eller >=24 og <27. Fravælg installation og automatisk omdirigering. Et leverandørskift kan ændre datadeling og pris. Overvej separat test af lokal rutepolitik uden netværk.
- FadedAI har AssistantToolLoop.swift og egne godkendelser. [AI agents](https://github.com/topics/ai-agents) er en oversigt uden fælles licens. [Hermes / approval/boundary.py](https://github.com/NousResearch/hermes-agent/blob/ce81858f7e2c1369f0cfb25f2c14ac68ed76ddbe/approval/boundary.py) er en kandidat til separat gennemgang. Python >=3.11 og <3.15. LICENSE begynder med MIT, GitHub angiver NOASSERTION. Filsti verificeret, kodehentning blev begrænset med HTTP 429. Ingen konklusion om sikkerheden. Fravælg ny runtime. Risiko for konkurrerende rettigheder og dobbelt opgavehistorik.

## Kilder og krav for rækkerne

- S · [ShipSwift](https://github.com/signerlabs/ShipSwift/tree/4f58239ad03123c91e5ec7abd7790f38fd57a704/ShipSwift/SWPackage) projektmål iOS 18, MIT SignerLabs. [Ink Smoke](https://shipswift.app/skills/animation-ink-smoke) og [Status Badge](https://shipswift.app/skills/component-status-badge) er beskrevet offentligt. [Gratisfilteret](https://shipswift.app/skills?access=free) gav HTTP 403. De konkrete kodevalg er kontrolleret i det offentlige repository. Ingen antagelse om adgang til andre pakker.
- B · [BeautifulUI](https://www.beautifului.dev/) er webreference. [Swift-portens komponenter](https://github.com/szupzj18/BeautifulUI/tree/a809a134b8e28fb4b12232452c5dbae591b18f05/BeautifulUI/Sources/BeautifulUI/Components) kræver som pakke Swift 6.2 og iOS 26. MIT ChrisPan og Shane Levine. Bevar begge notices ved genbrug. Ingen direkte pakke i iOS 18-grenen.
- C · [chatgpt-ios-ui](https://github.com/bryanrg22/chatgpt-ios-ui/tree/dc6e6a52b14a67051f6534cc674cc32ddd9cb9d1/Sources/ChatGPTUI) kræver Swift 6.2 og iOS 26 som pakke. MIT. Brug ikke tredjepartslogoer eller kopierede produktidentiteter.
- M · [awesome-ios-design-md](https://github.com/Meliwat/awesome-ios-design-md/tree/5d3aeca239caef3ea4080034eb22ab87cc77fa24/design-md) er MIT-designnoter uden fælles deployment target. Brug som inspiration. Kontrollér hvert valgt API på iOS 18.

## Bevar Muse først

Bevar også lokale ændringer. Genbrug en eksisterende komponent før nytegning. Ved overlap skal begge varianter bevares og forskellen vises før ændring.

[ApprovalCard.swift](https://github.com/szupzj18/BeautifulUI/blob/a809a134b8e28fb4b12232452c5dbae591b18f05/BeautifulUI/Sources/BeautifulUI/Components/ApprovalCard.swift) · MIT, ChrisPan og Shane Levine (2026). [Agent Ask](https://www.beautifului.dev/) og [kortets layout](https://github.com/szupzj18/BeautifulUI/blob/a809a134b8e28fb4b12232452c5dbae591b18f05/compare/04-approval-card.jpg) er referencer for valg og eget svar. Ingen direkte komponentkode importeret i appen. Enkeltvalg i kilden går automatisk videre. FadedAI kræver særskilt bekræftelse. Et svar må aldrig give tilladelse til en handling. Behold handling, mål og konsekvens synlige uden for arbejdslinjen.
