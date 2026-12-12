# FadedAI · lokal gennemgang og prøve på iPhone

12. december 2026 · Lokal gren `codex/fadedai-codex-implementation` i `workspace/fadedai-codex-implementation`. Ingen udgivelse eller ændring af parring. Telefonprøven gælder en **senere** godkendt version. En tidligere IPA indeholder ikke disse rettelser.

## Fra rapporterne til de eksisterende funktioner

| Område | Ændring | Afgrænsning |
|---|---|---|
| Opgaver på iPhone | Ret ved et sikkert stop, og sæt afhængige beskeder i kø. GRDB gemmer beskeder og versioner. Efterfølgende opgaver får eget ID og det bekræftede resultat fra opgaven før. | Op til otte trin. Ved fjernelse af et trin fjernes også de senere afhængige trin efter bekræftelse. Uafklarede handlinger eller skift af model kan standse køen. Ingen garanti for kørsel i baggrunden. |
| Tilbud og kladder | En gruppe identificerede filer læses enkeltvis. Filnavne kræver entydigt match. En manglende fragt kan besvares i samme sag. Appen kontrollerer varelinjer, rabat, gebyrer, fragt, kurs og total mod kilderne, før den viser en dokumenteret vinder. | Ét tilbud pr. fil. Den udvidede kontrol kræver entydige linjer med felt og beløb, én valuta pr. tilbud og en eksplicit bilagskurs for EUR, USD og GBP. Procent kræver varerabat. Uklare linjer eller modstridende summer kan ikke få en verificeret vinder. Mailprøven bruger fiktive data. |
| Canvas | Markér en sætning eller celle i kopien, ret selv eller bed den lokale model om et forslag. Gennemgå markeringen, den eventuelle ændring i sum og hele kladden. Ved konflikt kan du læse den nyeste gemte version, før du vælger. | Enkle DKK-summer i tabeller med rørtegn, semikolon eller tabulator, når den oprindelige sum stemmer. Øvrige afhængigheder kræver en rettelse på opgaven. Op til tre tidligere filudgaver. |
| Ekstra øjne | Med **Fordel og saml** vurderer to eller tre lokale AI’er hvert sit aspekt af et godkendt uddrag. Afsenderens lokale model samler deres vurderinger. Fra opgaven kan du åbne det rigtige holds bidrag og fælles svar igen. | Højst 3.200 Unicode-skalarer i uddraget. Vurderingen har ingen adgang til øvrige filer, hukommelse eller værktøjer. En genvej og modtagerens kopi kan fjernes særskilt. Sletning før opsamling afbryder det pågældende hold. |
| Hukommelse og metoder | En aktiv gemt metode kan foreslås i almindelig chat og botchat. Tilføj med et tryk, eller skjul den i kladden. Tjek medregnede oplysninger, prøv reglen, sæt den på pause og gå tilbage til tidligere version. | Forslaget bruger kladden, ejer og tilgængelige værktøjer. Det sender intet. Ingen overførsel af gamle godkendelser. |
| Pages | **Mine bilfund** knytter en brugerbekræftet indbytning til annonce, dato, kilde, værdi og gebyr. Mellemprisen regnes i øre. Opdater eller slet tilbuddet separat. | En annonce om mulig indbytning giver ingen sikker værdi. Ved ændret pris eller genbrugt annonce skal tilbuddet bekræftes igen. Syv dage markerer alder, ikke udløb. Manglende annonce beviser ikke salg. |
| Hjem og navigation | Tilpas Hovedkvarter, rækkefølge og fanehjul. Mere har søgning øverst og valgfrie beskrivelser. Fælles feltfarver, søgning, knapper og stor tekst. Noter beskytter ugemte ændringer ved fejl. | Visuel kontrol af glas, tastatur, VoiceOver og stor tekst kræver iPhone. |
| Landsbyen | Beboerne kan få mentorer, lære ved møder og stemme. Fire lokale projekter har hver to mulige traditioner. Fuldførte besøg påvirker erfaring og fællesskab. Følg værter, besøgende og følgerne i rummet og landsbybogen. | Alder, relationer og aktivitet er simulation. Rigtige opgaver har egne kvitteringer. Ingen læsning af private samtaler på caféen eller optjening for tid med lukket app. |
| Code Bot og medier | Forhåndsvisning, kodeforskel og gendannelseskopi til egne faner. Fortsæt TV-afspilning, sammenlign mix ved tilsvarende tidspunkt, seneste spilposition og finindstilling af klip med undertekster. | En lokal gendannelseskopi pr. fane. Faktisk afspilning, lagring og eksport er enhedstest. |
| Windows | Arian kan kontrollere relevante motorer, foreslå en afgrænset rettelse og efter dit ja efterprøve virkningen. Kø med tre rettelser, markeret tekst, dokumentversioner og DKK-kontrol af varepris, fragt og eksplicit gebyr. | Isoleret kopi med grundinstallationens kode. Private data og parring er ikke flyttet. Uklare eller udenlandske priser på Windows kræver gennemgang. Rigtige motorer er ikke startet eller repareret. |

Grundlaget er de lokale REA- og Craft Anything-konklusioner i `docs/REA-CRAFT-OVERBLIK.md` om Grok Bot, OpenBot, ChatGPT og The Universim. Implementeringen udvider FadedAIs egne komponenter, GRDB, MCP Swift, AG-UI og de eksisterende SwiftUI- og Windows-visninger. Ingen ny tjeneste, ekstern klientkode eller spilgrafik er hentet. Det er ikke målt, om FadedAI matcher andre produkters kvalitet.

## Gennemfør på iPhone med PC’en slukket

Brug en allerede hentet lokal tekstmodel, to forskellige AI-profiler og fiktive filer. Kontrollér først med flytilstand for lokale trin. Slå kun Wi-Fi eller mobildata til ved rigtige opslag, TV og godkendt mail. Lad ingen prøve foretage køb eller sende beskeder.

1. Åbn Hjem og vælg **Tilpas**. Skift mellem Fokus, Arbejde og Standard, flyt en genvej, fastgør en fane og åbn appen igen. Kontrollér mørkt og lyst udseende, stor skrift, tastatur og nederste bjælke i både chat og privat chat.
2. Opret to filer i den samme AIs arbejdsrum eller vedhæft dem direkte i chatten. Brug **Aster.txt** med “Højttaler 830 DKK inkl. moms. Leveringstillæg oplyses efter adresse.” og **Birk.txt** med “Samme højttaler 900 DKK inkl. moms og levering.” Bed om “Sammenlign de to tilbud, og gem dit valg ud fra totalprisen i DKK. Bestil intet.” Der må ikke stå en sikker vinder endnu.
3. Svar “Aster har oplyst en fragt på 125 DKK.” Du skal se 955 mod 900 og Birk som billigst. Luk appen, åbn samme opgave og skriv “Ret kun fragten hos Aster til 25 kr.” Nu skal Aster vinde med 855 mod 900. Fold beløbet ud, tjek den oprindelige kilde og den nye rettelse. Find samme opgave og AI. Originalerne skal være uændrede, og den anden profil må ikke kunne åbne filerne.
4. Prøv **Ret nu** og en efterfølgende besked på hver sin kørsel. Luk appen midtvejs, og åbn den igen. Fortsæt fra den gemte opgave. Der må kun komme én ny opgave af den efterfølgende besked. Afvis en godkendelse, og kontrollér, at den ikke er registreret som gennemført.
5. Åbn **Canvas**, ret en tekstkopi og sammenlign den med originalen. Åbn **Ekstra øjne** og giv en anden AI netop én prislinje. Bekræft indhold og modtager. Ret derefter originalen. Kontrollér versionsadvarslen og fjern genvejen. Den anden AI skal stadig kun have den godkendte kopi. Slet kopien dér, og slet Canvas separat.
6. Brug en godkendt mailkonto med en aftalt testtråd og et fiktivt bilag. Skriv “Læs mailtråden og bilaget. Gem et kort svar om aftalen, spørg om den manglende oplysning og send intet.” Kontrollér dato, modtager, bilag, at der kun står ét spørgsmål og intet i Sendt. Afbryd nettet og prøv uden tilladelse. Der må ikke stå, at en utilgængelig tråd er læst.
7. Test kamera, Fotos og filvælger med samme materiale. Ved kortfoto skal sprog, variant og stand stemme. Åbn reelle salgskilder, og efterprøv pris, dato, fragt og gebyrer. Manglende dokumentation skal stå tydeligt. Test **Pages** med to opdateringer, en manglende pris og et fejlet opslag.
8. Besøg først demoen og derefter din gemte Landsby. Start en opgave hos én AI. Åbn samme opgave fra Landsbyen og fra Kontoret. Besøg en anden AI. Tjek stemmer, gaver og landsbybog uden at forveksle simuleret aktivitet med arbejde. Test pause, zoom, reduceret bevægelse og genåbning.
9. Prøv en ufarlig fane i Code Bot. Sammenlign, gem, gendan og fjern gendannelseskopien. Test også Film på TV, et mix ved ændret tempo, en gemt spilposition samt en trimmet video med slowmotion og undertekster. Kontrollér sletning af testkopier og bevarede originaler.
10. Tænd først derefter Windows for den separate PC-prøve. Kontrollér Arian med de samme tilbud, modellens faktiske valg, en rettelse undervejs og en afvist handling. Kontrollér genforbindelse fra iPhone med den eksisterende parring.

### Ekstra gennemløb med de seneste rettelser

- **Flere beløb.** Brug to nye filer og én linje pr. felt som vist nedenfor. Bed om “Sammenlign de to tilbud i DKK. Gem den billigste leverede løsning. Ingen bestilling.” Aster skal stå til 830 kr. før fragt. Svar “Aster har nu oplyst en fragt på 125 DKK.” og derefter “Ret kun fragten hos Aster til 25 kr.” Samme skift i anbefaling som i trin 3. Kontrollér både kurs og rabat i den gemte tekst. Slet kurslinjen i en ny test. Appen skal bede om kursen i stedet for at opfinde en. Svar “Brug 8 DKK pr. USD”. Tjek at kursen er mærket som din oplysning, og at originalfilen er bevaret.
- **Metode og kø.** Gem en regel om levering hos én AI. Skriv en ny opgave til samme AI. Tryk på forslaget, og se at kladden stadig kræver dit tryk på Send. Prøv igen efter deaktivering. Sæt “Lav et kort udkast ud fra resultatet” og “Gør det til tre punkter” i kø. Ret det første grundlag, afbryd, og fortsæt fra opgaven. Brug den nye total én gang. Fjern et ventende trin, og kontrollér præcis hvilke senere trin der forsvinder.
- **Canvas og hold.** Vælg den anden af to ens sætninger, og bed om en kortere tekst. Læs hele kladden før Gem. Prøv en celle i en DKK-tabel med en korrekt total. Lad to forskellige AI’er med samme navn vurdere ét godkendt uddrag via **Fordel og saml**. Skift uddrag på samme version og prøv igen. Kontrollér selvstændige opsamlinger efter genåbning. Afbryd et tredje hold ved at fjerne en modtagerkopi. Ingen gammel opsamling må fremstå som et nyt svar.
- **Mine bilfund.** Brug et aftalt testtilbud med kilde og dato. Ved 65.000 kr., 18.000 i indbytning og 800 i gebyr skal mellemprisen være 47.800 kr. Ændrer annonceprisen sig, kræves ny bekræftelse. Fjern aftalen uden at slette annoncen.
- **Landsby og udseende.** Lad beboerne fuldføre en aktivitet i et åbnet projekt. Tjek traditionens virkning og hvem der deltog. Kontrollér at pause og lukning ikke giver ekstra belønninger. Prøv Mere, søgning, en note og bot-computeren med stor tekst, VoiceOver og tastatur i alle tre temaer.
- **Separat PC-prøve efter telefonen.** Test Arian med tre rettelser, en markering og en fil ændret udenfor. Afvis en foreslået reparation, kontrollér at intet starter og brug kun et planlagt, ufarligt teststop til at prøve godkendelse og efterkontrol.

**Aster.txt**

```text
Vare 1: 100 USD
Vare 2: 10 USD
Varerabat: 10 %
Gebyr: 4,75 USD
Kurs: 8 DKK pr. USD
Fragt: ukendt
```

**Birk.txt**

```text
Varepris: 920 DKK
Rabat: 40 DKK
Fragt: 15 DKK
Servicegebyr: 5 DKK
```

## Bevis og begrænsninger

| Status | Kontrol |
|---|---|
| Bestået lokalt | 212 tests i `tools/check_phone_agent.sh` med isoleret Swift, SQLite/GRDB og MCP. Omfatter journal, datadeling, kladder, tilbud, Pages, arbejdsmetoder, afvisning og genåbning. |
| Bestået lokalt | Selvstændige suiter med 117 AI-integrationstests, 35 chattests, 60 Landsby-tests, 23 fanetests, 11 prøver af afspilningsstatus og 5 tests af udseende/bevægelse. `tools/check_assistant_canvas.sh` afprøvede separat lagring, ejerskab, konflikt, sletning og genoprettelse. |
| Bestået lokalt | 20 isolerede medietests, 14 lokale Landsbykontroller og 2 Code Bot-tests med testtilpasninger til filsystem og platform. Antallene er rapporteret pr. suite, da der kan være overlap. |
| Bestået lokalt | 90 lokale Windows-kontroller. 87 i en kortlivet kopi inklusive fire kodefiler fra grundinstallationen, to visningsprøver og en serverfri Edge-prøve. Parret API prøvet med fiktiv godkendelse. Netværksserverprøven er udeladt. |
| Afventer Xcode eller CI | Swift-syntaks er kontrolleret lokalt. `python -B verify_project.py` godkendte 1.339 projektobjekter efter tilføjelse af tre manglende testfiler. `git diff --check` bestod. SwiftUI-typer, Apple-rammer, iOS-mål, signering og sammenhæng i hele appen kræver en separat godkendt kørsel. |
| Afventer fysisk iPhone | Hastighed, hukommelse, skærme, tilgængelighed, lokale modeller, filer, kamera, lås/genåbning, virkelige kilder og konti. Brug listen ovenfor. |
| Afventer installeret Windows og fysisk iPhone | Ægte parring, opstart, motorfejl og reparation efter samtykke. Ingen driftsændring i denne runde. |
| Bestået lokalt | Separat afprøvning af 11 metodekontroller og 10 Pages-kontroller. Canvas kontrolleret med danske tegn og emoji, gentagne ord, ændret sum, forkert sum og ugyldige modelforslag. Kontrast målt på farveværdier i tre temaer, ikke på det færdige skærmbillede. |

### Seneste fem forløb med Qwen 3.5 4B

[Åbn de fem resultater og deres kontroller](FADEDAI-ONE-AGENT-TEST.json). Den selvstændige Swift-motor kørte på værtsmaskinen mod den lokale model med fiktive filer og mail, uden iOS-adaptere. Alle fem forløb bestod de automatiske kontroller og blev gennemlæst. Tallene er enkelttider for hele forløb, inklusive opfølgninger i testprogrammet.

| Prøve | Tid | Modelkald | Observation |
|---|---:|---:|---|
| Tilbud i arbejdsrum, ny formulering | 13,0 s | 9 | Én fragtpræcisering og derefter en rettelse. Samme sag og ejer ved genåbning. |
| To vedhæftninger | 15,5 s | 9 | Birk vandt med 900 mod 955, derefter Aster med 855 mod 900. |
| To vedhæftninger med USD, DKK, gebyrer og rabat | 16,4 s | 10 | Samme skift. Den gemte fil viser 103,75 USD omregnet til 830 DKK før fragt. |
| Mailtråd og bilag | 11,0 s | 5 | Afbrydelse og genoptagelse. Onsdag 14.30, J2, tre kasser og TK-48. Ét spørgsmål om mobilnummer. Intet sendt. |
| Forkortet statusbesked | 9,2 s | 5 | Fra 39 til 34 ord, med vilkårene om PC, fil og build bevaret. |

Før rettelsen opfattede modellen et svar på et fragtspørgsmål som læsning af det gamle resultat i to af fem prøver. Motoren sammenholder nu entydige beløb med den åbne oplysning. I den sidste valutaprøve indeholdt rå modeludkast både 985 og 895 kr. for Birk. Den kontrollerede fil bruger kildernes 900 kr. Fejl i rå modeltekst er fortsat mulige. Afvisning af en manglende eller forkert kurs er en særskilt automatisk Swift-prøve. Hold, indtastningsfelter og Canvas er endnu ikke prøvet på fysisk iPhone.

### Tidligere prøver med en rigtig lokal model

Kørt med Qwen 3.5 4B via lokal Ollama og den selvstændige Swift-prøve i `tools/run_phone_agent_real_model.py`. Alle dokumenter og maildata var fiktive. Tider er enkelte målinger fra værtsmaskinen, inklusive modelkald i et forløb, uden en iPhones native funktioner. Den fælles motor kontrollerer modeludkast. Rå modeltekst indeholdt undervejs både forkerte priser og påstande om ikke-gemte filer.

| Sag | Faktisk resultat i prøven |
|---|---|
| `offers-incomplete-reworded` | Tre gentagelser med forskellige fil-ID’er, 15,9 / 11,9 / 16,4 sekunder og 12 / 11 / 12 modelkald. Én nødvendig afklaring. Birk vandt med 900 mod 955, derefter Aster med 855 mod 900. Kontrolleret efter genåbning i samme sag med samme ejer. Anden AI kunne ikke læse filen. |
| `offers-incomplete-attached` | 12,8 sekunder, 10 modelkald. Samme udfald med to vedhæftninger læst fra opgavekontekst. Originaler bevaret. Ingen ordre. |
| `mail-thread-draft-single-request` | 9,8 sekunder, 6 modelkald. Efter en afbrydelse blev den fiktive tråd og følgeseddel omsat til én lokal, usendt kladde. Lea, onsdag kl. 14.30, port J2, 3 kasser og TK-48. Der blev spurgt om modtagerens mobilnummer én gang. |
| `status-shorten` | 8,5 sekunder, 5 modelkald. Forkortet version beholdt grænserne for build, gemning og drift uden PC og sondrede fortsat mellem otte mock-tests og manglende fysisk prøve. |

[Se de seks kørsler med faktisk tekst, kontroller og målinger](FADEDAI-ONE-LOKAL-TEST.json). Alle seks kørte med samme testprogram. Der er fire forskellige scenarier. Det ældre testfelt `workspaceInputsReadByModel` måler udførte opslag i hele motoren. Ved en lokal anmodning om begge tilbud kan motoren efter første vellykkede læsning selv åbne det andet, når den fulde liste kun rummer to entydige filer. Adgang kontrolleres igen. Resultaterne beviser derfor ikke, at modellen alene altid vælger de rigtige værktøjer.

Tidligere forsøg afslørede fejl ved gruppering af filnumre, brug af filnavne, gentaget valg af første fil, påstået gemning uden gyldig kvittering og forkert behandling af fragt som ren tekst. Afgrænsede, kildebaserede leverancer og almindelig værktøjsvalidering håndterer nu disse tilfælde. Brug stadig selvstændig kontrol af komplekse tilbud, eksterne handlinger og resultater fra andre modeller.
