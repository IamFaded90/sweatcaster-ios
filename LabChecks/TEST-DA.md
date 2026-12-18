# FadedAI Test · lokal chat og opgavemotor

## Første runde på iPhone efter næste godkendte testbuild

Åbn **FadedAI Test** med det grønne ikon. Behold den almindelige FadedAI installeret.
Hent en model og eventuelle stemmepakker, mens der er internet. Sluk PC’en.
Brug en testbot med opdigtede oplysninger. Den første runde kræver ingen betalte kald.

| Prøve | Det gør du | Det skal du se |
|---|---|---|
| 1. Tal med botten | Vælg en lokal model og Apple-stemme. Tryk på bølgen i en tom chat, vælg dansk og **Tal nu**. Sig »Skriv tre korte ideer til en fridag«. Ret teksten, og tryk **Send og lyt**. | Mikrofonen slukker, mens botten svarer. Tryk **Afbryd og tal**. Den gamle oplæsning stopper, og du kan sige noget nyt. Gentag med engelsk (USA). |
| 2. Håndfri | Slå **Håndfri samtale** til og tryk **Start samtale**. Sig en sætning, hold en pause og vent. Lås telefonen under næste optagelse. Prøv også at afvise mikrofonadgang. | Ét svar ad gangen. Efter fuld oplæsning åbner mikrofonen igen. Ved stop, lås eller afvisning sendes ingen halv besked. Hvis sproget mangler lokalt, skal du se en forklaring. Ingen skjult serverdiktering. |
| 3. Testcenter | Åbn **☰ → Testcenter**. Lad forbindelsen stå på **Kun på iPhone** og tryk **Kør lokal test**. Prøv først med flytilstand efter download. | Se adskillelse mellem to testbots, den rigtige lommeregner, lokal kontooversigt, et tilfældigt tal fra den valgte model, taleberedskab og lyd. Prøven må hverken tilføje en samtale eller ændre din kladde. Konto og mikrofon beskriver, hvad du selv skal kontrollere. |
| 4. Stemmer og afbrydelse | Vælg din godkendte egen stemme i **Stemmestudie**. Slå **Sammenlign lokale stemmer** til i Testcenter. Afbryd en runde med **Stop** og kør igen. | Lyt til de tilgængelige motorer. Apple og en installeret Supertonic kan prøves i samme runde som din valgte egen stemme. Der sendes intet til ElevenLabs. Den stoppede prøve kan ikke fuldføre den næste runde. |
| 5. RAM | Vælg XXS. Send en lidt længere besked, få svaret læst op og skift til HauhauCS 9B Q4_K_M. Åbn **Testcenter → RAM på iPhone** og prøv **Frigiv ledige modeller**. | Se forbrug før, højeste målte forbrug, efter, ledigt råderum og svartid. Ved lav RAM eller varme skal årsagen fremgå. En model må gerne blive afvist, hvis den ikke kan køre forsvarligt. Downloads bevares. |
| 6. Status uden læsning | Tryk på kæden i chatten, eller skriv »Hvilke forbindelser kan du bruge?« og »Har du adgang til min Gmail?«. Gentag uden valgt model og med en anden bot. | Se kun den valgte bots opsætning. Ingen mailtekst, automatisk godkendelse eller Cloud-kald. Tjenester kan være slået fra. En gemt konto skal være markeret som uprøvet, indtil du selv kontrollerer den. |
| 7. Login og én opgave | Slå nettet til igen, stadig med PC’en slukket. Tryk **Kontrollér** på en godkendt konto. Prøv eventuelt at vælge netop den i Testcenter og trykke **Kør med net**. Bed dernæst chatten om at finde en testmail. | Konto- eller værktøjsoplysninger kontrolleres uden at læse beskeder. Afvis første gang, kontrollér at kladden står der, og godkend dernæst én læsning. Ved flere konti vælger du selv. Der må ikke sendes mail. Cloud kræver sit eget samtykke. Prøv også en selvstændig MCP-tjeneste, hvis du har en. |
| 8. Fejlrapport | Åbn **Testcenter → Gennemse fejlrapport**. Læs felterne, annullér og prøv igen med **Gem JSON i Filer → På min iPhone**. Ryd målingerne bagefter. | Filen skal matche forhåndsvisningen. Kun motortyper, status, målinger og fejlkoder. Ingen tekst fra chatten, e-mailadresse, kontonavn, modelsti, nøgle, lyd eller ID. Rydning påvirker hverken samtaler eller gemte filer. |

Testcenter bruger en styret værktøjsanmodning og kontrollerer resultatet 37 × 13 = 481.
Den separate modelprøve kontrollerer, at den valgte model kan svare præcist på en enkel opgave.
Brug tilbudsprøven længere nede for at afprøve modellens egen planlægning og opfølgning.
En prøve med net kontakter kun den valgte forbindelse. PC-parring og Docker kræver den tilhørende vært.
Ved opdatering skal AltStore genkende den eksisterende testapp. Stop hvis den vil erstatte hovedappen.

### Lokal kontrol før et godkendt build

- Kør `python EngineLab/project.py` efter ændringer af filerne. Det opdaterer projektbeskrivelsen lokalt.
- Kør `LabChecks/check_agent.sh` med de eksisterende Swift-testmoduler. Brug `python LabChecks/check_ready.py --manifest` til at kontrollere filerne og skrive en lokal liste med SHA-256 i `.build/engine-lab/pending-mobile.json`.
- Tilføj `--native` eller `--docker faded-k12-test` til den sidste kommando for også at kontrollere overførsler, billedgrænser, portræt og tale. Ingen af kommandoerne starter GitHub Actions eller laver en IPA.

Se [Stemmestudiets 20 prøver med PC’en slukket](STEMMESTUDIE-DA.md) for Apple, egne stemmer, Supertonic og ElevenLabs.

Start med [de 65 punkter og iPhone-prøven](AGENT-65-DA.md) for værktøjer, Cloud og genoptagelse. Brug [PC- og Docker-prøven](COMPUTER-DA.md) til parring og bottens computer. Tallene nederst på denne side stammer fra den tidligere motorprøve.

Udgangspunktet er 7a66edec fra den vellykkede kørsel 163. Testgrenen indeholder fortsat hovedprojektet i Git, men testens Xcode-projekt og workflow bruger kun den udvalgte kode. FadedAI Test har samme oprindelige ID som den grønne udgave 0.0.103. Den erstatter testappen ved installation. Slet ikke testappen først. Kopiér vigtige chats og modeloriginaler til Filer på forhånd. Den nye Swift-app har sin egen mappe og ingen automatisk migrering fra React Native. Ældre data kan derfor optage plads uden at blive vist.

Almindelig FadedAI, AltStore og SpooferPro skal ikke slettes eller deaktiveres. Brug samme Apple-konto som til den grønne testapp. Hvis AltStore viser et andet ID, kræver endnu en plads eller vil erstatte noget andet, så afbryd. Rammevilkår for [app-ID'er](https://faq.altstore.io/altstore-classic/app-ids) og [aktive apps](https://faq.altstore.io/altstore-classic/activating-apps).

## Test på iPhone med PC'en slukket efter installation

1. Tryk på **Hent model** i en tom chat eller åbn **☰ → Hent modeller**. Vælg XXS eller HauhauCS 9B Q4_K_M. Afbryd nettet, prøv pause og genoptagelse, luk og åbn igen. Kontrollér filen efter download og vælg den. Du kan også importere en samlet GGUF fra Filer. Bevar filnavnet, så RAM-profilen genkendes. Ingen model følger med IPA'en.
2. Slå Auto og ekstra kontrol fra, så du måler én model. Skriv »Hej«, forklar en talemåde og send en liste med æ, ø og å i vilkårlig rækkefølge. Kontrollér svartid, varme og tastatur. En lokal ordbogsbesvarelse kan ske uden modelkald.
3. Skriv »Jeg har 11 æsker med 13 kort. Jeg giver 8 væk. Hvor mange er tilbage?« Der skal være 135. Åbn værktøjslisten og kontrollér beregningen.
4. Vedhæft en kort UTF-8-tekstfil med »Elm 130 kr. + 24 i fragt. Fyr 145 kr. + 5 i fragt.« Bed om at sammenligne totaler og gemme anbefalingen. Fyr vinder med 150 kr. Luk og åbn appen. Ret kun Elms fragt til 8 kr. Brug blyanten på den oprindelige opgave, hvis der er kommet andre opgaver imellem. Elm vinder med 138 kr. Kontrollér begge dokumentversioner under samme opgave.
5. Stop et længere svar, luk og åbn igen, og fortsæt fra opgaven. Tjek genoptagelse og fravær af dubletter. Fjern en øveopgave og bekræft, at andre opgaver bliver.
6. Importér den anden model og prøv samme spørgsmål i en ny kontekst. Giv et svar en vurdering og se, om den vises under Modeller. Prøv Auto og valgfri ekstra kontrol. Apple kan kun vælges, når systemmodellen er tilgængelig. En kontrol kan kun forekomme, når opgavemotoren faktisk beder om den.
7. Med net på telefonen kan du vælge Web til én offentlig tekstbesked. Prøv »Find en offentlig kilde til åbningstiderne for Aalborg Zoo«. Tjek link og dato. Søgeord og offentlige links går til Exa. Undlad private oplysninger. Web kræver ingen PC og ingen gemt API-nøgle. Det er ikke en indbakkeforbindelse.
8. Slet testmodellens lokale kopi fra modelvælgeren. Originalen skal stadig ligge i Filer. Nulstil vurderinger og slet oprettede minder. En afbrudt import eller lokal hukommelsesadvarsel skal også kontrolleres på enheden.

## Botprofil og forbindelser med PC'en slukket

1. Stryg ind fra venstre og vælg **Mine bots → Opret bot**. Lav to med samme navn og forskelligt ansigt. Giv den ene en dansk stemme og den anden amerikansk engelsk. Luk og åbn appen. Kontrollér ansigter, stemme og tråde. Slå Reducer bevægelse til i iOS og kontrollér figuren.
2. Tryk på ansigtet over chatten. Prøv **Profil → Personlighed**, ret rolle og frisure, og gem. Opret en metode under **Skills** med instruktionen »Angiv beløb i kroner med to decimaler«. Stil et nyt spørgsmål, og slå metoden fra igen. Kontrollér svaret med samme model. En metode er en instruktion og giver ingen rettigheder.
3. Gem et ufølsomt minde via bogmærket under et svar. Rediger det under **Profil → Hukommelse**, vælg »Brug ikke«, og glem det. Kontrollér at bot nummer to aldrig får adgang. Test også søgning, fastgørelse, arkiv, flytning af kladder i køen og sletning af en testtråd.
4. Vælg **Aktivitet** og følg en opgave tilbage til den rigtige tråd. Afvis et foreslået dokument under **Godkendelser** og kontrollér, at ingen fil er oprettet. Prøv **Computer** med et harmløst HTTPS-link. Browseren er midlertidig, og botten har ikke adgang til browserens login.
5. Lav en påmindelse to minutter frem under **Planer**. Kontrollér, at meddelelsen ikke viser din private opgavetekst. Åbn kladden fra Planer og slet påmindelsen. Agenten kører først ved afsendelse.
6. Vælg **+**. Prøv samme korte tilbud som PDF med markerbar tekst, fra Fotos og med kameraet. Kontrollér cifrene. Prøv også et billede uden tekst, afvist kameraadgang og et scannet PDF-bilag uden tekstlag. Kamera og Fotos bruger lokal tekstgenkendelse.
7. Åbn **☰ → Forbindelser og MCP → Composio**. Brug projektets egen nøgle og det præcise bruger-id fra Connected Accounts. Indtast kun nøglen i nøglefeltet. Vælg **Hent mine konti** og test en konto. For en ny konto med en aktiv understøttet OAuth-konfiguration vælges **Tilslut en ny konto → Log ind → Kontrollér ny konto → Test og gem**. Gennemgå tjenestens rettigheder inden godkendelse. Ved direkte Google- eller Microsoft-login kræves en korrekt registreret iOS-klient.
8. Skriv »Har jeg fået nye e-mails som jeg skal tage stilling til?«. Afvis først, og bekræft at beskeden bliver stående uden opslag. Prøv igen med én godkendt Gmail-konto. Vælg **Læs én gang** og sammenhold med den faktiske indbakke. Kontrollér, at andet forsøg kræver ny adgang. Med to Gmail-konti skal du selv vælge konto. Test også **Afbryd** og genåbning. Afbryd fjerner den lokale adgang hos botten. En ekstern konto tilbagekaldes separat hos tjenesten.
9. Forbind en betroet HTTPS-baseret MCP-server med et læseværktøj. Gennemgå det valgte kald og argumenterne. Afbryd nettet og kontrollér, at en fejl ikke bliver rapporteret som et vellykket opslag. Foretag ingen køb, afsendelser eller publiceringer.

## De 30 punkter i testpakken

| Nr. | Funktion og afgrænsning |
|---|---|
| 1–2 | PhoneAgentLoop tager imod entydige lister og tomme ekstra felter. Tvetydige handlinger afvises. |
| 3–6 | AgentLanguage har målsprog, konservativ stavekontrol på iOS, lokale ordbogsdata og begrænsning af redigering. |
| 7–9 | Swift kontrollerer understøttede tal og kilder, sorterer entydige lister og kontrollerer sprog, når der er tilstrækkelig tekst. |
| 10–12 | Delvist dækket. Gyldigt indhold bevares ved formatfejl. Kontrollen kan standse et usikkert svar. Ingen generel garanti for at rangere to fritekstsvar korrekt. |
| 13–15 | Chat eller agent, afgrænset værktøjsvalg og afslutningskontrol. Ingen Android-runtime. Web kræver et aktivt valg. Ikke alle svar har et ekstra separat modelkald. |
| 16–18 | ChatExchange, PhoneMemoryBudget og GGUFPhoneRuntime genbruger kontekststyring, afbrydelse og begrænset genforsøg. |
| 19 | Web104-principper om søgning før læsning og begrænset antal forsøg. Exa er testet med fiktive svar. |
| 20–24 | Kontekstbudget, kontrol af bilag, GRDB-hukommelse pr. ejer, frigivelse af vægte og tekstfiler. Den nye prøve tilføjer lokal OCR, PDF og valgfri kontoadgang. |
| 25–26 | LabPolicy vælger blandt importerede GGUF-modeller med målte vurderinger og RAM-estimat. Eksisterende profiler styrer kontekst og sampling. |
| 27 | Frivillig kontrol med anden GGUF eller Apples tilgængelige lokale model. Kontrollen kan kræve udskiftning af vægte. |
| 28–29 | Lokale vurderinger pr. model og rolle, timing og RAM. Automatisk facit findes kun i testværktøjerne på PC. Ingen træning af modelvægte. |
| 30 | [Ti nye opgaver](unseen.json) og [oprindelige resultater](results.md). |

## Tidligere målinger før profil- og forbindelsesændringerne

Windows med lokal Ollama, Swift og GRDB under Linux. Kun fiktive kilder. 500 kernetests bestod. LabSession blev kontrolleret for lokalt svar, genåbning, samme ID og sletning. Web blev prøvet med JSON- og SSE-data uden en rigtig forbindelse.

| Prøve | HauhauCS Q4_K_M | XXS |
|---|---:|---:|
| Første 15 kendte opgaver | 15/15 | 14/15 |
| Første blindprøve | 9/10 | 7/10 |
| Gentest af samme ti efter ændringer | 10/10 | 9/10 |

XXS bad korrekt om den manglende væglængde i den første runde. Det automatiske kriterium for talemåden accepterede ikke »én enkelt handling« i de sidste to runder. Ved gentest sorterede begge korrekt med lokal kode og leverede det korrekte antal 375. Første blindresultat bevares. Gentesten kan ikke bruges til at forudsige en procentsats for nye opgaver. Den afprøvede Swift-opgavemotor er fælles. Brugerfladen, iOS-modellerne, installering og faktisk RAM må afprøves på iPhone.
