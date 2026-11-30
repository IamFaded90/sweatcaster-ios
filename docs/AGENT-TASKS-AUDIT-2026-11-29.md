# Agenter og opgaver · 29. november 2026

Lokal kodegennemgang af agentlisten, agentbrowseren, iPhone-skærmdeling, PC-skærmhjælp og indgangene under **Giv mig en opgave**. Ingen push, workflow-start, IPA-build eller genstart/opdatering af den kørende PC-server er foretaget. Tidligere lokale ændringer er bevaret.

Efter denne gennemgang er der desuden tilføjet en særskilt **Live PC**-visning med WebRTC-video, valgfri PC-lyd og manuel fjernstyring. Se [Live PC](LIVE-PC.md) for ændringer, kontroller og krav til næste opdatering. Øjebliksbillederne beskrevet nedenfor findes fortsat som den separate hjælp til ét vindue.

## Ændringer

- Agentlisten er skjult som udgangspunkt og åbnes med **Vælg agent** i toppen. Listen lukker efter valg og bruger samme afrundede glasflade som resten af agentområdet.
- Opgaveteksten i agentens computer har et glasfelt i stedet for den sorte systemramme. En fælles feltstil og baggrund er tilføjet til opgavearkene. Felter med deres egen sorte/afrundede systemstil er også rettet i de gennemgåede mail-, research-, kode-, projekt- og sagsforløb.
- Agentbrowseren undersøger synlige samtykkedialoger og relevante samtykke-iframes. Den giver siden til brugeren ved et fund. Brugeren vælger på hjemmesiden og trykker derefter **Fortsæt med agenten**. Proben observerer alene; den vælger ikke samtykke.
- Browserens JavaScript-alert, confirm og prompt vises nu via Gepettos offentlige dialog-API. FadedAI viser ét sæt danske agentkontroller under siden, så ekstra kontrolkort ikke dækker hjemmesiden. Pause, overtagelse og stop bliver i bunden, når siden rulles.
- Mikrofonen bygger en ny AVAudioEngine pr. start, undersøger det aktuelle inputformat og installerer sin tap uden at tvinge et gemt format. Samtale under ReplayKit bruger ikke voiceChat-tilstanden. Afbrydelse af mikrofonen eller frakobling af lydenhed stopper lytningen med en forklaring.
- PC-skærmhjælp har søgbare vindueskort, hurtig billedhentning uden billedmodel, særskilt AI-læsning og valgfri billedopdatering cirka hvert andet sekund, mens appen er aktiv.
- Browserfaner kan hentes fra det valgte PC-vindue gennem Windows UI Automation. Faneskift bruger et kortlivet valg, som er bundet til det samme vindue, og bekræfter valget efter handlingen.
- **Arbejd i dette PC-vindue** viser fjernbetjening direkte: klik på billedet, rulning, tekst, Enter, Tab, Escape, Backspace og adresselinje. Agentopgaver er et separat valg. Løbende billedhentning bruger ikke agentens planlægger eller billedmodel.
- Værktøjsbyggeren afviser en ekstra start, mens den allerede arbejder. Retursagens læsning og research får nu den valgte PC-forbindelse som mulig fallback. Kreative forløb forlades ikke efter en fejlet gemning.

## Gennemgåede opgaveindgange

| Område | Gennemgang og afgrænsning |
| --- | --- |
| Mail og aftaler | Dagens overblik, mødeforberedelse, flyttet aftale, opfølgning, Gmail-oprydning, mailsvar, agentmail, kalender, påmindelser, alarm og præferencer. Ruter og fælles brugerflade er gennemgået; eksisterende backend-tests for mailoprydning og ændrede aftaler er kørt. Ingen rigtig mail er sendt i denne omgang. |
| Indkøb | Liste, tilføjelse og sammenligning af tilbud. Indgang, kladde og fælles felter er gennemgået. Ingen køb er foretaget. |
| Skærmhjælp og PC | iPhone-skærmdeling, PC-vinduer, browser og computeropgaver. PC-funktionerne er kontrolleret med enhedstests og en læseprøve mod Brave; iPhone-krashet er ikke reproduceret på en fysisk enhed her. |
| Projekter og salg | Research, lokale arbejdsrum og kode, værktøjsbygger, kreative forløb, sager, retur og salgs-/sociale indgange. Fokus på videresendt forbindelse, input, lukning og lagring. Eksterne opslag eller annoncer er ikke publiceret. |
| Prøv to og vælg | Stemme, billedstil og landsbyfigur: ruter og fælles arkstil gennemgået. Lyd og figurgengivelse skal prøves på iPhone. |

Dette er en gennemgang af kode og indgange, med konkrete rettelser i de nævnte forløb. Det er ikke en bekræftelse af fuld ende-til-ende-afprøvning af hver tjeneste fra iPhone.

## Kontroller

- 92 backend-tests bestået; tre sprunget over: to opt-in-prøver med native vinduesfixtures og én prøve, der kræver den fulde upstream-router. Dækker vinduer, fjernbetjening, telefonskærm, agentcomputere, Gmail-oprydning, flyttede aftaler og sager.
- 20 portable Swift/XCTest-tests bestået, inklusive browserens resultatbevis. Disse typekontrollerer ikke SwiftUI-skærmene.
- Syv Node-prøver af den faktiske samtykkeprobe bestået: synlig dansk dialog, skjult/udenfor-skærm-dialog, samtykke-iframe, almindelig video-iframe og sider uden samtykkedialog.
- Swift-syntaks kontrolleret for App og Tests; projektkontrol godkendt med 1.136 objekter. Python-syntaks og diff-whitespace kontrolleret.
- Læseprøve på Windows: ét Brave-vindue, 19 tilgængelige faner og et hentbart billede fra YouTube-vinduet. Ingen klik, faneskift eller indtastning i brugerens vinduer under prøven. Prøvebilledet ligger kun i den Git-ignorerede lokale testmappe; ingen fanetitler eller billeder er tilføjet denne note.

## Kræver stadig enhedsprøve efter en godkendt opdatering

1. Åbn iPhone-skærmdeling, slå samtale til/fra flere gange, og prøv skift mellem mikrofon, oplæsning og eventuelle høretelefoner. Audioændringen er en fejlforebyggelse, ikke et bevis på, at det rapporterede crash er væk.
2. Besøg en side med cookie-popup i agentbrowseren. Foretag valget, fortsæt opgaven, og prøv Pause/Stop samt en JavaScript-dialog. Kontrollerne skal være tilgængelige uden at dække sidens knapper.
3. Åbn/luk agentlisten, vælg flere agenter, og prøv inputfelterne med tastatur og større tekst.
4. Vælg Brave under PC-skærmhjælp, hent faner, vælg en fane og hent nyt/løbende billede. Prøv derefter manuel fjernbetjening i et ufarligt prøvevindue.
5. Luk eller erstat et valgt vindue under afprøvning. FadedAI skal kræve et nyt valg. Vinduesvalg udløber fortsat efter fem minutter; billedopdatering er øjebliksbilleder og ikke en videostrøm. Beskyttet video kan være utilgængelig gennem Windows.

De nye PC-endpoints kræver opdatering af PC-serveren sammen med den kommende app. Den kørende installation er ikke opdateret som del af denne gennemgang.
