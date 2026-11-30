# Live PC

Live PC er et særskilt forløb under **Giv mig en opgave → Se mit PC-vindue → Live PC · video og fjernstyring**. Brugeren vælger en skærm, vælger PC-lyd til eller fra og trykker Start. Den eksisterende hjælp til ét vindue er bevaret ved siden af.

## Funktion

- En rigtig WebRTC-videostrøm fra den valgte Windows-skærm, med et mål på op til 24 billeder/s og højst 1.280 pixels i bredden. En 16:9-skærm sendes som 1.280 × 720. Opnået hastighed afhænger af PC, skærmstørrelse og netværk.
- Valgfri stereolyd fra Windows' aktuelle standard-højttalerudgang gennem WASAPI loopback. Ingen telefon- eller PC-mikrofon åbnes. Det er PC'ens samlede udgangslyd, ikke kun lyd fra et bestemt vindue. Ved fejl kan video og styring fortsætte uden lyd.
- Klik, dobbeltklik med to hurtige tryk, højreklik ved at holde, træk, rulning med to fingre, tekst og udvalgte genvejstaster. En fysisk mus/trackpad kan også sende musebevægelser og træk gennem siden.
- Videoen tager højde for sorte kanter ved forskellig skærmform. Tryk uden for selve skærmbilledet sendes ikke til PC'en.
- Valget **Større video** skjuler betjeningsområdet. **Vis betjening** bringer det tilbage. Visningen kan også bruges liggende.
- Lyd kan slås fra undervejs. FadedAI giver plads til PC-lyden ved at pause sin almindelige musikafspiller gennem den eksisterende besked for lokal video.
- Stop/Luk og appens baggrundsskift afslutter den lokale forbindelse og sender stop til PC'en. Hvis stopbeskeden mistes, lukker PC'en efter højst cirka 23 sekunder uden heartbeat. En museknap frigives også ved fuld inputkø og afslutning.

## Transport og afgrænsning

Opkobling, status og stop bruger appens eksisterende parrede API. Video, lyd og input kører gennem WebRTC (SRTP/DTLS/SCTP). Parringsnøglen gives ikke til JavaScript. Der er ingen offentlig STUN-/TURN-tjeneste i opsætningen: PC og telefon skal kunne nå hinanden direkte på LAN eller gennem Tailscale. En almindelig mobilforbindelse uden adgang til PC'ens netværk giver ikke i sig selv forbindelse.

Der åbnes højst én session pr. serverproces. Siden er lokal HTML i en separat WKWebView uden gemte browserdata. Den kan ikke navigere videre til eksterne hjemmesider. Der gemmes ingen skærmbilleder eller lydfiler, og Live PC bruger ingen AI-model.

Windows skal være tilgængeligt og PC'en tændt. Der implementeres ikke adgang gennem Windows' låseskærm eller beskyttede UAC-dialoger. Beskyttet video kan blive sort. Dette er fjernbetjening af brugerens PC, ikke en erstatning for agentens computeropgaver.

## PC-installation

De tre Python-moduler kopieres med den almindelige backend-opdatering gennem `install_module_tabs.py`. Valgfrie mediepakker er låst i `backend/requirements-remote-desktop.txt` og kan installeres i checkpointets eksisterende miljø med:

```powershell
.\tools\Install-LivePC.ps1 -CheckpointRoot 'STIEN TIL DET EKSISTERENDE PC-CHECKPOINT'
```

Hjælperen installerer pakker og genstarter ikke serveren. Appen viser en forklaring, hvis PC'en endnu mangler komponenterne. Det eksisterende backend kan stadig starte uden mediepakkerne, fordi de først indlæses, når Live PC startes.

Open source, som dette bygger på:

- [aiortc](https://github.com/aiortc/aiortc) til WebRTC.
- [python-mss](https://github.com/BoboTiG/python-mss) til skærmlæsning.
- [PyAudioWPatch](https://github.com/s0d3s/PyAudioWPatch) til Windows-lyd fra højttalerudgangen.
- Apples WebKit til afspilning på iPhone; ingen ekstra WebRTC-frameworkpakke indlejres i IPA'en.

## Kontroller 29. november 2026

- 25 tests af den nye funktion: begrænset input, Unicode, parring, oprydning, fuld inputkø, mistet heartbeat og en rigtig WebRTC-forbindelse med skiftende syntetiske videoframes, lydframes og input til en falsk mus/tastaturmodtager. Den indbyggede HTML er desuden forhandlet og afspillet i en isoleret, skjult Brave-testproces. Disse tests omfatter ikke fysisk styring fra iPhone.
- Otte Node-kontroller af den faktiske sides bro, tilbud, koordinater/sorte kanter, slip efter træk, tryk, genvejstast, mute og oprydning.
- Rigtig Windows-læseprøve: to skærme fundet, 25 frames i 1.280 × 720 med stigende tidsstempler, samt 25 stereolydframes ved 48 kHz fra standardudgangen. Ingen medier blev gemt, og der blev ikke sendt rigtige muse-/tastaturhandlinger.
- De eksisterende 92 backend-tests bestod fortsat, med tre eksisterende spring over. Swift-syntaks og Xcode-projekthenvisninger er kontrolleret lokalt.

Skal fortsat prøves på fysisk iPhone efter en godkendt IPA og PC-opdatering: WebKits opkobling på LAN og Tailscale, mærkbar forsinkelse, lyd i højttaler/høretelefoner, klik/træk/rulning, skærmskift, liggende visning, tastatur og stop ved baggrundsskift. Swift-syntakskontrol er ikke Apple SDK-typekontrol eller en enhedstest.

Der er ikke pushet, bygget IPA, installeret pakker i det kørende checkpoint eller genstartet PC-serveren i denne omgang. De ekstra pakker og browserprøver blev kørt i en Git-ignoreret testinstallation.
