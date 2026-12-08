# OpenMinis: afsluttet forsøg med motorskifte

Beslutning 2026-12-08: Behold v86/Buildroot. Det midlertidige sammenligningskort,
fixture og den tilhørende test er fjernet fra appkoden. OpenMinis/iSH var
aldrig linket ind i FadedAI. GitHub-forsøget er afsluttet; ingen ny IPA.

## Genbrugt idé: adskil synligt output fra terminalmetadata

I FadedAIs eksisterende `AgentComputerScreen.visibleText` filtreres terminaltitler,
linkmetadata og en uafsluttet sidste kontrolsekvens. Det er en selvstændig
Swift-tilpasning inspireret af OpenMinis-parserens skel mellem terminaltekst
og kontrolkoder. Ingen upstream-kode, ny pakke eller motor er importeret;
filtre anvendes kun til den synlige forhåndsvisning.

På samme syv Swift-kontroller gik resultatet fra 3/7 til 7/7 i en lokal,
offline container. Dansk, japansk, linktekst, linjeskift og længdegrænsen
blev bevaret. Dette er ikke en test af appen på en fysisk iPhone.

Nedenstående er historiske forsøgsnoter, ikke instruktioner eller en plan
om at bygge den native motor. Kun små, uafhængige forbedringer kan vurderes
separat; der tilføjes ingen ny runtime.

---

# Beslutningsprøve: OpenMinis iSH vs. FadedAI v86

Status: Ingen motor er skiftet. Resultater fra samme fysiske iPhone mangler.
Det er Linux-motoren, der sammenlignes; model, chat og agentværktøjer ændres ikke.

## Afgrænsning

- FadedAI: den eksisterende v86/Buildroot-udgave. Den gemte, lokale browserprøve bestod 8 kontroller (13 observerede liveframes, 63,069 sekunder for hele pakken, inklusive forventede ventetider). Dette er ikke et benchmark på iPhone.
- OpenMinis: den udgivne [separate app](https://apps.apple.com/dk/app/open-minis/id6759188481) til en indledende enhedsprøve. [Kildens sandbox-specifikation](https://github.com/OpenMinis/OpenMinis/blob/1a71df0f381cefde80bf912b723de6f9831bc177/docs/specs/ios-sandbox-ish-summary.md) beskriver ARM64 iSH, Alpine og netværksadgang. Slå flytilstand til efter klargøring. Brug fiktive filer og giv ikke adgang til personlige filer eller tjenester.
- Sammenlign ikke den samlede App Store-størrelse med FadedAIs 12,6 MB Linux-download. Mål start, lager og hukommelse separat på samme enhed. Kør selve scripts uden model, hvis begge udgaver giver adgang til manuel kørsel. Ellers er resultatet ikke en direkte motorbenchmark.

## Samme prøver på begge motorer

1. **Start:** Fra kold start, mål fra Kør til første output. Kommando: printf 'klar\n'. Kør tre gange pr. motor og noter medianen. Kør under samme forhold og uden PC.
2. **Offline filarbejde:** Brug input Aster,830,25 og Birk,900,0 på hver sin linje. Kør LC_ALL=C awk -F, '{print $1 "," ($2+$3)}' med de to linjer på stdin. Forvent Aster,855 og Birk,900, og kontroller, at output kan hentes uden ændring af originalen. Med Aster,830,125 forventes Aster,955.
3. **Fejl:** Kør printf 'prøvefejl\n' >&2; exit 17. Udførelsen må ikke registreres som vellykket, og fejlen skal kunne ses.
4. **Stop:** Kør printf 'før stop\n'; sleep 20; printf 'efter stop\n' og stop, når første linje ses. Sidste linje må ikke dukke op. En ny printf 'klar\n' skal derefter virke. Mål fra Stop til kontrol er genvundet.
5. Hvis OpenMinis klarer grundprøverne, verificér også værdi på en konkret ønsket opgave, som nuværende miljø ikke kan løse. Registrér præcis hvilken ekstra kapacitet der behøves og med hvilke tilladelser.

## Før eventuelt skift

Skift kun, hvis der er mærkbar mindre ventetid eller en konkret nødvendig funktion, uden tilbagegang for offlinefiler, stop, stabilitet eller isolation. Afklar [GPLv3 og særskilt licenserede komponenter](https://github.com/OpenMinis/OpenMinis/blob/1a71df0f381cefde80bf912b723de6f9831bc177/THIRD_PARTY_LICENSES.md), kompatibilitet og hvordan netværk og native funktioner afgrænses, før direkte indlejring. Stock-appens resultat er kun screening; FadedAIs integration skal senere afprøves på iPhone, før gammel kode fjernes. Ingen ny IPA-build uden særskilt godkendelse.

## Prøvekort i FadedAI

Linux-terminalen har et sammenklappeligt prøvekort i standardkomponenterne. Det kører en fast, fiktiv prøve i FadedAIs nuværende motor, måler samlet tid, sammenligner hele outputtet og kan dele samme selvstændige kommando til en separat Open Minis-prøve. Ingen metadata, arbejdsfiler eller kladder sendes med, og prøven opretter ikke en opgave eller en fil i arbejdsrummet.

Tre lokale Swift-tests bestod. Det eksporterede script blev derefter kørt med sh uden net og gav præcis de tre forventede linjer. SwiftUI-filen blev syntaksparset, ikke kompileret med iOS SDK. Til en direkte, reversibel iSH-motorprøve kræves den native kernel og en separat gæstefilpakke ([upstreams byggevejledning](https://github.com/OpenMinis/OpenMinis/blob/1a71df0f381cefde80bf912b723de6f9831bc177/BUILDING.md)). Før prototypen kan erstatte motoren, skal den også bevise isolation af brugervalgte filer, begrænset netværk, Stop og sikker tilbagevenden til v86. Den native motor er ikke indlejret. Ingen app-build.

## Privat OpenMinis-prototype: kilde klar, ingen native kobling

Upstream 1a71df0f381cefde80bf912b723de6f9831bc177 henviser til iSH-revision 0fd17a135e78b7a0cf08a4f5831217bbb76ed22f. Motorens kildearkiv, byggeopskrifter, wrapper-header og licens er lagt i .build/openminis-native-prototype, som Git ignorerer. Arkivets SHA-256 er d26a47031c8ecf306e5c2c20989549be2383100c051c25cd0adab8d6e5c8e526. Kilden er ikke linket ind i appen eller udgivet.

OpenMinis' faktiske ANSI-parser kørte i Linux Swift med seks isolerede kontroller: delt farvekode, skjult kontroltekst, lange kontrolparametre og lange kontrolmeddelelser samt dansk/japansk tekst. Parseren er afgrænset før genbrug: numeriske parametre og OSC-tekst har loft, og visningsadapteren ignorerer kontrolhandlinger. Dette er kun en lokal terminalprøve, ikke en test af iSH eller SwiftUI på iPhone.

Næste milepæl kræver macOS med Xcode/iPhoneOS SDK (upstream kalder xcrun), ikke et ekstra Windows-program. Før en enhedsprøve: byg en separat iSH-kandidat, bevis at den ikke har net eller native handlinger i første prøve, kun monterer fiktive filer, terminerer tidsbegrænset og frigiver sin midlertidige arbejdsmappe. v86 forbliver valgt, indtil kandidaten er klar. Bygning, eventuel offentliggørelse og GPLv3-håndtering behandles separat.
