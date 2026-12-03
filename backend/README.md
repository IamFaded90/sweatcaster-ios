# FadedAI PC backend extensions

## FadedAI til Windows

Brug **FadedAI på PC** på skrivebordet. Windows-vinduet bruger din eksisterende FadedAI-installation, forbindelse til iPhone og hentede modeller. Det starter den almindelige PC-tjeneste i baggrunden, når den mangler. Den tidligere genvej kan stadig bruges til den normale terminalbaserede opstart.

Brug **Tænd FadedAI** eller **Sluk FadedAI** øverst i vinduet. Før slukning kontrolleres den fælles opgavekø. Knappen lukker selve PC-tjenesten, så iPhone er offline over for PC’en, indtil du tænder igen. Lukker du kun vinduet med **X**, kører tjenesten videre. Brug **FadedAI – Reserveopstart** ved behov for terminalopstart.

- **Hjem** samler Arian, dine igangværende opgaver og **Fortsæt**. Brug **Ctrl+K** til at åbne studier og indstillinger. Ét klik i Fortsæt åbner gemte projektindstillinger, kilder og resultater fra denne PC.
- Træk billed- eller lydfiler ind hos **Arian** eller i et studie. Resultater med referencer kan åbnes side om side. Sangstudiet kan skifte mellem original og resultat ved samme tidspunkt. **Windows live** følger det valgte vindue med opdaterede billeder. Brug **Jeg tager over** for at afslutte styringen og lukke visningen.
- Åbn **PC-center** for at se iPhone-forbindelsen, modeller og motorer, GitHub-builds samt opstart og gendannelse.
- **Modelcenter** viser modeller, motorer og målt plads, RAM og grafikhukommelse. **Tjek efter nyere modeller** bruger Ollamas offentlige katalog. Der vises anvendelse og et hardwareestimat. Modelopdateringer kræver godkendelse, bruger en reel prøve og bevarer den tidligere modelversion, når en opdatering kan rulles tilbage.
- **Auto** i chatvælgeren vælger blandt egnede modeller, der er hentet på PC’en. Du kan også vælge en bestemt model og læse, hvad den egner sig til. **Forbedr modelvalg** i Modelcenter afprøver én model ad gangen. Windows gemmer prøveresultater og udfald fra almindelig Auto-chat pr. modelversion. Privat chat bidrager ikke til historikken.
- **Forbedr FadedAI** hos Arian gennemgår PC-tjenesten og motorerne. Ved en fejl kan den foreslå en konkret reparation ud fra diagnosen og tidligere efterkontroller på denne PC. Når kontrollerne er i orden, bruger den en ledig PC til at afprøve et modelvalg. Du kan også sige **Forbedr dig selv** under et opkald.
- **Fiks det** kan måle, hvad der bruger ressourcer, kontrollere og afprøve billedmotoren og bruge et konkret Windows-vindue efter dit valg. Du kan tale dansk med FadedAI med **Start stemmesamtale**, når PC’ens lokale talegenkendelse er klar.
- Skriv fx **Installér Git fra GitHub** i **Fiks det**. Godkend den konkrete version og kilde i vinduet. Installationen bruger det præcise, verificerede WinGet-program til din Windows-bruger. Hvis FadedAI ikke har et verificeret program til linket, viser den projektets officielle udgivelser.
- **Reparér FadedAI** starter den eksisterende installation og kontrollerer den lokale forbindelse. **Rul tilbage** vælger den foregående Windows-app fra skrivebordsgenvejen. Parring, porte og PC-tjenestens indstillinger bruges som hidtil. Vinduesstyring, modelhentning og lokale motorer bruger den almindelige Windows-bruger.
- **Undersøg en kodefejl** bruger det eksisterende kodebibliotek og reparationsværktøj. Gennemgå forskellen og gem en gennemprøvet ændring på en separat lokal gren.
- **Billedstudie**, **Videostudie** og **Sangstudie** gemmer færdige resultater på PC’en, så de stadig vises efter genstart. Brug **Slet** ved resultatet og bekræft. Eksporterede kopier kan administreres i den mappe, hvor du gemte dem.
- **Agenter og chat** og **Privat chat** har agent- og modelvalg ved skrivefeltet. Brug **Ny samtale** til at begynde forfra eller **Ryd samtalen** i Privat chat.
- Åbn **Stemmer** for at høre de danske og engelske stemmer, der er klar på PC’en. Vælg først, hvem stemmen er til, og tryk **Lyt** eller **Vælg** ved stemmen. Valget bruges til **Læs højt** i Windows-chat eller til reparationssamtaler og gemmes lokalt i Windows-appen.
- Brug **Ring til FadedAI** for at forklare en opgave på dansk. Du kan spørge videre, mens FadedAI søger kilder, laver medier eller arbejder i et Windows-vindue. Samtalen viser og læser de vigtigste fremskridt op. Ved vinduesstyring vælger du vinduet og godkender opgaven. En installation viser WinGet-pakken, udgiverens GitHub-udgivelse og version, før du godkender.
- Åbn **GitHub-builds**, eller sig fx **Ret build 125**. FadedAI undersøger det valgte builds fejllog. Ved en entydig fejl i en understøttet Python- eller Swift-fil kan den foreslå en lille rettelse og vise forskellen. **Push og byg** godkender den viste version på den valgte FadedAI-gren. GitHub kører den fulde iPhone-test, og Windows-appen følger den nye commit frem til resultatet og eventuelle IPA-downloads.

Installer eller opdatér genvejen fra repoet på Windows med `backend/Install-FadedAI-Desktop.ps1`. Installationen kopierer skrivebordsappen til din brugermappe og registrerer en separat genvej. Appens lokale kontrolflade lytter kun på `127.0.0.1:48766`.

## Composio

Åbn **Forbind Composio** i Windows-opdateringsvinduet, og gem din projektnøgle fra Composio Dashboard. FadedAI finder eller opretter loginopsætningen til Google Drive og GitHub, når du vælger **Log ind**. Dine egne login-id’er er valgfrie. Windows krypterer nøglen under den bruger, der kører FadedAI. Miljøvariablerne `COMPOSIO_API_KEY`, `FADEDAI_COMPOSIO_GOOGLEDRIVE_AUTH_CONFIG` og `FADEDAI_COMPOSIO_GITHUB_AUTH_CONFIG` går forud for den gemte opsætning.

Åbn **Forbindelser → Tjenester på PC’en → Composio** på iPhone. Log ind hos hver tjeneste. På en agentcomputer bruges **Brug en PC-forbindelse** til at vælge ét opslag, der kun sendes til den aktuelle opgave. FadedAI fjerner opslaget fra køen, hvis opgaven ikke starter inden for 30 minutter.

På en agentcomputer kan du åbne **Gmail-aftaler**, logge ind og slå aftalesøgning til for den valgte agent. PC’en søger i de sidste 30 dages mail efter aftalebekræftelser via Composio og udtrækker forslag med den lokale tekstmodel. FadedAI gemmer forslagene, mens mailteksten bruges til analysen. Du godkender kalender, alarm og påmindelse på iPhone. Aftalesøgning kræver, at FadedAI kører på PC’en.

## Christel

Åbn **Forbind Christel** i Windows-opdateringsvinduet. Med Azure CLI installeret og logget ind skal du vælge din eksisterende Speech-ressource. Opdateringen henter nøglen, og Windows gemmer den krypteret. Hvis PC-programmet allerede har `SPEECH_KEY` og `SPEECH_REGION` eller de tilsvarende `AZURE_SPEECH_*`-variabler, læser FadedAI dem automatisk. På Lumi sender **Læs med Christel** det valgte svar til Microsoft.

## Tilføjelser fra GitHub

Åbn **Code Bot → Tilføjelser → Fra GitHub**, indsæt linket til et offentligt projekt, og gennemgå forslaget. En godkendt tilføjelse kan bruges og slettes fra biblioteket. Offentlige opslag kræver ingen GitHub-nøgle.

- En FadedAI-pakke bruger filen `fadedai-addon.json` i repoets rod. Den indeholder `version: 1`, `title`, `text` og `actions`. Hver handling har `type`, `label` og `value`. Typerne er `tool`, `prompt` og `link`. Værktøjer er `checklist`, `stats`, `sum`, `average`, `percent`, `discount`, `split` og `days`.
- Udgivne GitHub Pages-projekter åbnes i appens browser. Vælg **Hent en lokal webpakke** for at gemme en bestemt GitHub-version på PC’en, hvis projektet har `index.html` i roden, `dist` eller `docs`, relative filer og en samlet størrelse på højst 6 MB. Den lokale kørsel bruger en midlertidig kopi på iPhone og er til webfiler, der fungerer uden internet og en server.

## Fælles opdatering på Windows

Lad igangværende FadedAI-opgaver afslutte. Dobbeltklik på `setup_aio_windows.pyw`, vælg den eksisterende FadedAI-mappe, og tryk **Opdatér FadedAI**. Vinduet opdaterer botopgaver, forbindelser, FPS-kommentarer og stemmer samlet. Det tjekker kompatibiliteten, før det skriver til den eksisterende installation. Åbn derefter den sædvanlige FadedAI-genvej efter genstart. Du kan åbne **Forbind YouTube** fra samme vindue.

`repository_library.py` is an additive PC module. Copy it into the existing Python installation's `sweatcaster` package. The current HTTP contracts stay as shipped. Use the PC's existing Git credential helper for private GitHub access, configured under the same Windows account that runs this command. The module never accepts a token or an arbitrary clone URL.

From the PC backend directory, replace the two example paths with the configured Agent Workspace and the existing local ONNX embedding directory:

```powershell
$repoArgs = @('--workspace', 'D:\AgentWorkspace', '--database', 'D:\FadedAIData\code-index.sqlite', '--embedding-dir', 'F:\FadedAIModels\embedding')
.\.venv\Scripts\python.exe -m sweatcaster.repository_library @repoArgs clone owner/project
.\.venv\Scripts\python.exe -m sweatcaster.repository_library @repoArgs index owner/project
```

The optional `mcp` subcommand requires the official Python `mcp` SDK. Configure it as a local stdio server in the agent host, passing the same paths. It exposes `read_repository_file` and `search_repository`. It reads regular tracked source blobs from a local Git snapshot. Keep the workspace and index private, especially for private projects. Existing PDF ingest and scheduling remain available through the installed backend.

## Dynamic tabs and Kortscanner

Run `python backend/install_module_tabs.py <checkpoint-directory>` and restart the PC server. The installer validates the existing hook locations and keeps copies of the two original files. The separate `/api/modules/v1` endpoints use the existing pairing authentication. The first compatible iOS build is required once.

Export JSON from Kortscanner, open Kortsamling on the phone and choose the file. Import replaces the previous collection on this PC. In v2 chat, type `Kortsamling: Hvilke kort har jeg dubletter af?` or `Kortsamling: Hvilke kort mangler en pris?`. These answers use a local lookup.

Add more native information tabs by placing `module-tabs.json` in the configured output directory, for example `[{"id":"status","title":"Status","text":"Alle rutiner er klar."}]`. The phone refreshes the manifest on foreground and pull-to-refresh. Other renderers and actions require a new app build.


## Opslag til botopgaver

I en bots **Opgaver** kan du gennemse et opslag fra **Brug Vault** eller **Brug en PC-forbindelse**. Et vedhæftet opslag bruges i den næste opgave. PC’en fjerner det vedhæftede opslag fra køen, når opgaven afsluttes eller annulleres. Den færdige rapport kan indeholde oplysninger fra opslaget.

- **SearXNG** bruger den lokale container på `127.0.0.1:8080`. JSON skal være aktiveret i containerens `search.formats`. SearXNG sender søgningen videre til sine konfigurerede søgemaskiner. [SearXNG Search API](https://docs.searxng.org/dev/search_api.html)

Vælg **Brug nettet** på en almindelig agentopgave for at lade PC-modellen formulere en søgning. FadedAI henter op til tre offentlige kilder og viser, hvor agenten har læst selve siden eller brugt søgeuddraget. Det separate AIO-skrivebord bruger sin eksisterende netværksopsætning. [SearXNG](https://github.com/searxng/searxng) · [lxml](https://github.com/lxml/lxml)
- **Tradera** bruger et app-id og en appnøgle fra Tradera Developer Program. Gem dem under **Mere → Vault → Tradera-adgang**. FadedAI søger i aktive annoncer. [Tradera API](https://api.tradera.com/documentation/rest-getting-started)
- **YouTube** bruger en Google OAuth-klient af typen Desktop-app fra et projekt med YouTube Data API v3 slået til. Installér `google-auth-oauthlib` i Python-miljøet til opsætning. Åbn `setup_youtube_windows.pyw`, vælg klientfilen, og godkend læseadgang hos Google. PC’en gemmer adgangen under den nuværende Windows-bruger. Brug **Forbindelser → Tjenester på PC’en → YouTube** for at teste. [Google Desktop OAuth](https://developers.google.com/identity/protocols/oauth2/native-app) · [YouTube Data API](https://developers.google.com/youtube/data/guides/authentication)

[Botpostkasser med Google Workspace](BOT-MAILBOXES.md)

## Local Code Bot batch queue

Copy `sweatcaster/code_batch.py` into the same installed Python package as `repository_library.py`. Run from the checkpoint directory:

```powershell
.\.venv\Scripts\python.exe -m sweatcaster.code_batch enqueue owner/project 'Describe a usable change' path/first.py path/second.py
.\.venv\Scripts\python.exe -m sweatcaster.code_batch worker
.\.venv\Scripts\python.exe -m sweatcaster.code_batch show <job-id>
```

The queue persists under the PC output directory. The worker starts with the PC HTTP server after installing the module hooks. It serializes jobs and acquires the existing Ollama model lease shared with chat and rendering. A job produces a unified diff for up to five selected tracked files and a test plan. In the compatible iOS app, open **Code Bot → Forslag til flere filer** to submit and review jobs. Approval creates a local `fadedai/review-*` branch in the bare repository snapshot. The source branch remains unchanged. `worker --once` is also available for standalone diagnostics.

Set `FADEDAI_CODE_BATCH_ENGINE=crewai` and point `FADEDAI_CREW_PYTHON` to a separate Python environment with `backend/requirements-crewai.txt` installed to enable draft and review. The dispatcher requests both model calls from the running FadedAI process, which retains the existing Ollama lease and proposal approvals. If the dispatcher cannot start, the existing single-pass proposal path remains available. An interrupted review is reported as a failed proposal or requeued when the model is busy.

## Forbindelse med QR

Brug **FadedAI – Scan QR** på skrivebordet, hvis genvejen er installeret. Som alternativ kan du åbne Windows Terminal i projektmappen og køre QR-værktøjet med Python-pakken `qrcode`.

```powershell
python -m pip install qrcode
python backend/show_pairing_qr.py 192.168.1.50
```

Brug PC’ens egen LAN- eller Tailscale-adresse. Indsæt det eksisterende token i den skjulte prompt, eller tilføj `--token-file 'D:\FadedAIData\PAIRING_TOKEN.txt'` med stien til tokenfilen. Vælg **Scan QR fra PC’en** på iPhonen, og tryk derefter **Test og Forbind**.

Åbn en ny QR-kode, hvis de fem minutter er gået. Vis koden på din egen skærm, og luk terminalvisningen med Enter efter scanning. Forstør vinduet, hvis koden ikke kan være der.
- **Google Drive direkte.** Aktivér Google Drive API i Google Cloud-projektet til din Desktop OAuth-klient. Start `python setup_youtube_windows.pyw --drive` under samme Windows-bruger som FadedAI, vælg klientfilen, og godkend læsning af filnavne hos Google. Åbn **Forbindelser → Tjenester på PC’en → Google Drive direkte** på iPhone. Dokumentlinks åbnes hos Google. FadedAI læser mappenavne og filnavne gennem den parrede PC og gemmer login krypteret på PC’en.
### Kreativt Studio · 3D på PC

**Generér 3D på PC** bruger den eksisterende parring. Shap-E kan tage tekst eller ét billede. Blender pakker modellen som USDZ, så iPhone kan vise og dele den. Der kan køre ét 3D-job ad gangen. Hvis forbindelsen afbrydes, kan samme afsendelse gentages med samme id.

Start PC-backenden med disse lokale stier, når de tilsvarende programmer er installeret.

| Indstilling | Lokal sti |
| --- | --- |
| `FADEDAI_BLENDER` | Blender med USDZ-eksport |
| `FADEDAI_SHAPE_PYTHON` | Python-miljø med Shap-E og dets afhængigheder |
| `FADEDAI_SHAPE_CACHE` | Valgfri særskilt mappe til Shap-E-vægtene |
| `FADEDAI_SHAPE_IMPORTS` | Valgfrie mapper med separate Python-biblioteker til Shap-E. Brug semikolon mellem absolutte stier på Windows. |

PC’en behandler teksten og referencebilledet lokalt. Førstegangsopsætningen kan hente modelvægte. Det færdige USDZ ligger på PC’en og kan hentes igen i appen. [Shap-E](https://github.com/openai/shap-e) · [Blender USDZ](https://docs.blender.org/manual/en/dev/files/import_export/usd.html)
