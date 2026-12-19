# FadedAI Test · acceptprøver

Hvert af de tre numre i en række er en selvstændig prøve i den native app.
Sidste kolonne angiver et startsted til kontrol eller et kendt hul. Ingen række er markeret bestået på baggrund af filnavne, browserprototypen eller en syntakskontrol.

| Reference | Prøve 1 | Prøve 2 | Prøve 3 | Startsted eller åbent arbejde |
|---|---|---|---|---|
| Grok Bot | 1 Demonstrér skabelon | 2 Gennemse rutiner før import | 3 Se tjenester før import | Skabelonkatalog og samlet import mangler verifikation |
| OpenBot | 4 Skift bot | 5 Skift mellem bottens tråde | 6 Åbn dens computer | LabNavigation, LabComputerView |
| Hermes | 7 Redigér gemt viden | 8 Lær af udførte trin | 9 Planlæg metoden med kørested | LabMemoryPanel, LabBotWork, LabReminders |
| MausBot | 10 Vælg udbyder pr. bot | 11 Se kørested | 12 Send en mobilkladde efter eget valg | LabCloudView, LabView; levering skal prøves |
| OpenClaw | 13 Administrér beskedkanaler | 14 Se enheden | 15 Skift skills pr. bot | LabProfileEditors; beskedkanaler kræver særskilt kontrol |
| LobeHub | 16 Identificér bot ved portræt og rolle | 17 Saml bots i rum | 18 Tilknyt en videnssamling | LabNavigation; rum og samlinger åbne |
| ChatGPT / Dots | 19 Saml tråde og bilag i projekt | 20 Forgren med kontekst | 21 Vis arbejde til godkendelse | LabView, LabProfile; nuværende gren overfører et svar |
| Claude / Duet | 22 Åbn arbejdsdokument | 23 Ret valgt afsnit | 24 Sammenlign versioner | AgentRevisionEdit; versioner nu tilgængelige i LabView |
| Gemini / Spark | 25 Fortsæt med foto eller tale | 26 Åbn kilde | 27 Fortsæt i redigerbar flade | LabImageInput, LabSpeech, LabReceiptTable |
| Apple | 28 Start fra Genveje | 29 Send fra delingsark | 30 Vis lokalt kørested | Genveje og delingsark skal verificeres specifikt i Test-target |
| Muse | 31 Reager på tale | 32 Åbn personlighed og hukommelse | 33 Godkend i tråden | LabHumanPose, LabProfile, LabView |
| QwenPaw | 34 Se samtalekontekst | 35 Søg i historik | 36 Redigér varig viden | LabNavigation, LabMemoryPanel |
| Paperclip | 37 Tildel ejer | 38 Håndhæv forbrugsloft | 39 Forklar ventende opgave | LabBotWork, LabProfile; loft skal håndhæves ved kørsel |
| Kortix | 40 Genåbn arbejdsrum | 41 Vis filer og konti | 42 Gem resultat som værktøj | LabComputerView, LabConnections; resultat til værktøj åbent |
| Agent Zero | 43 Vis plan | 44 Fold delegering ud | 45 Åbn resultat | AgentWorkPlan, LabBotPanels |
| goose | 46 Tilslut udvidelse | 47 Gem opskrift med felter | 48 Godkend handling | LabCatalog, LabSkills i LabProfileEditors; inputfelter åbne |
| Open Interpreter | 49 Forklar computerhandling | 50 Godkend den | 51 Stop og vis output | LabComputerView, LabComputerScreen |
| Eigent | 52 Se deltagere | 53 Følg parallelle opgaver | 54 Samlet aflevering med bidrag | Overdragelse findes; parallel kørsel skal bevises |
| Copilot / Autopilot | 55 Gentag opgave | 56 Vis næste kørsel og enhed | 57 Opsummér beslutninger | LabReminders, LabProfile |
| Manus | 58 Vis plan før start | 59 Åbn arbejdsvisning | 60 Aflevér filer og kilder samlet | AgentWorkPlan, LabComputerScreen, LabReceiptTable |
| AutoGPT | 61 Se trin | 62 Genbrug med nye input | 63 Genoptag ved fejl uden gentagelse | AgentWorkflow, LabBotWork, LabSession |
| CrewAI | 64 Vælg roller | 65 Gennemse overdragelse | 66 Kontrollér acceptkriterium | LabBotPanels, AgentWorkPlan |
| Devin | 67 Følg lang session | 68 Ret undervejs | 69 Aflevér ændringer og testresultater | LabSession, LabProfileEditors; kø og aktiv rettelse skal skelnes |
| Perplexity | 70 Åbn kilde fra påstand | 71 Se besøgte sider | 72 Overtag ved login | LabWeb, LabReceiptTable, LabComputerScreen |
| Genspark | 73 Vælg leverance | 74 Redigér i opgaven | 75 Eksportér version | LabDownloadsView, LabPrivateImages, LabVoiceStudio |
| Poke | 76 Opret påmindelse i chat | 77 Modtag aktiv henvendelse | 78 Svar i samme tråd | LabReminders; kræver fysisk notifikationstest |
| Carly | 79 Start fra ny mail | 80 Start fra kalenderhændelse | 81 Indsæt API-nøgle pr. tjeneste | LabConnections; tidsplan er ikke bevis for mail-/kalendertrigger |
| Vellum | 82 Gem workflowversioner | 83 Sammenlign samme input | 84 Find første afvigende trin | LabTestCenter; svarversioner alene dækker ikke workflowversioner |
| Incredible | 85 Beskriv automation | 86 Se trigger og handling | 87 Prøvekør med eksempeldata | De tre aftalte FadedAI-prøver; referenceprodukt ikke entydigt identificeret |
| Mobilerun | 88 Vælg testenhed | 89 Se lokal/fjern | 90 Følg enhedssession | Enhedsadapter og fysisk prøve åbne |
| Droidrun | 91 Vis enhedsskærm | 92 Vis næste kontrol | 93 Skjul følsomme værdier | Docker-skrivebord er ikke bevis for mobiladapter |
| Browser Use | 94 Vis browser | 95 Vis aktivt trin | 96 Overtag og fortsæt | LabComputerScreen, LabProfile; samme session skal bevises |
| Skyvern | 97 Gem browserforløb | 98 Gennemse felter | 99 Kvittering for indsendelse | Browserforløb og kvittering skal prøves sammen |
| agent-device | 100 Gem UI-skærmbillede | 101 Registrér betjent kontrol | 102 Gentag brugerrejsen | Kræver enhed eller simulator |
| arbigent | 103 Beskriv UI-test på dansk | 104 Angiv synligt slutmål | 105 Find første afvigelse | Kræver UI-testdriver |
| argent | 106 Optag og afspil forløb | 107 Sammenlign referencebillede | 108 Mål hakken mens svar streames | Kræver platformmåling og native referenceoptagelser |

Før IPA: kontrollér de seks centrale ruter med rigtige interaktioner (Gmail, modelhentning, billedvariation, oplæsning, PC-parring og genoptagelse), test sletning af ejede data, og sammenlign native skærme med det godkendte design ved normal og stor tekst. Markér enheder, afhængigheder og åbne afvigelser ved resultaterne.
