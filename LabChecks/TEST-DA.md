# FadedAI Test · lokal chat og opgavemotor

Udgangspunktet er 7a66edec fra den vellykkede kørsel 163. Testgrenen indeholder fortsat hovedprojektet i Git, men testens Xcode-projekt og workflow bruger kun den udvalgte kode. FadedAI Test har samme oprindelige ID som den grønne udgave 0.0.103. Den erstatter testappen ved installation. Slet ikke testappen først. Kopiér vigtige chats og modeloriginaler til Filer på forhånd. Den nye Swift-app har sin egen mappe og ingen automatisk migrering fra React Native. Ældre data kan derfor optage plads uden at blive vist.

Almindelig FadedAI, AltStore og SpooferPro skal ikke slettes eller deaktiveres. Brug samme Apple-konto som til den grønne testapp. Hvis AltStore viser et andet ID, kræver endnu en plads eller vil erstatte noget andet, så afbryd. Rammevilkår for [app-ID'er](https://faq.altstore.io/altstore-classic/app-ids) og [aktive apps](https://faq.altstore.io/altstore-classic/activating-apps).

## Test på iPhone med PC'en slukket efter installation

1. Tryk på chippen, og importér en samlet GGUF-fil fra Filer. Start med Qwen3.5-9B-UD-IQ3_XXS.gguf eller Qwen3.5-9B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf. Bevar filnavnet, så den tilhørende RAM-profil genkendes. Hver fil kopieres. Der er ingen model i IPA'en.
2. Slå Auto og ekstra kontrol fra, så du måler én model. Skriv »Hej«, forklar en talemåde og send en liste med æ, ø og å i vilkårlig rækkefølge. Kontrollér svartid, varme og tastatur. En lokal ordbogsbesvarelse kan ske uden modelkald.
3. Skriv »Jeg har 11 æsker med 13 kort. Jeg giver 8 væk. Hvor mange er tilbage?« Der skal være 135. Åbn værktøjslisten og kontrollér beregningen.
4. Vedhæft en kort UTF-8-tekstfil med »Elm 130 kr. + 24 i fragt. Fyr 145 kr. + 5 i fragt.« Bed om at sammenligne totaler og gemme anbefalingen. Fyr vinder med 150 kr. Luk og åbn appen. Ret kun Elms fragt til 8 kr. Brug blyanten på den oprindelige opgave, hvis der er kommet andre opgaver imellem. Elm vinder med 138 kr. Kontrollér begge dokumentversioner under samme opgave.
5. Stop et længere svar, luk og åbn igen, og fortsæt fra opgaven. Tjek genoptagelse og fravær af dubletter. Fjern en øveopgave og bekræft, at andre opgaver bliver.
6. Importér den anden model og prøv samme spørgsmål i en ny kontekst. Giv et svar en vurdering og se, om den vises under Modeller. Prøv Auto og valgfri ekstra kontrol. Apple kan kun vælges, når systemmodellen er tilgængelig. En kontrol kan kun forekomme, når opgavemotoren faktisk beder om den.
7. Med net på telefonen kan du vælge Web til én offentlig tekstbesked. Prøv »Find en offentlig kilde til åbningstiderne for Aalborg Zoo«. Tjek link og dato. Søgeord og offentlige links går til Exa. Undlad private oplysninger. Web kræver ingen PC og ingen gemt API-nøgle. Det er ikke en indbakkeforbindelse.
8. Slet testmodellens lokale kopi fra modelvælgeren. Originalen skal stadig ligge i Filer. Nulstil vurderinger og slet oprettede minder. En afbrudt import eller lokal hukommelsesadvarsel skal også kontrolleres på enheden.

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
| 20–24 | Kontekstbudget, kontrol af bilag, GRDB-hukommelse pr. ejer, frigivelse af vægte og tekstfiler. Ingen kamera-, medie- eller private kontoruter. |
| 25–26 | LabPolicy vælger blandt importerede GGUF-modeller med målte vurderinger og RAM-estimat. Eksisterende profiler styrer kontekst og sampling. |
| 27 | Frivillig kontrol med anden GGUF eller Apples tilgængelige lokale model. Kontrollen kan kræve udskiftning af vægte. |
| 28–29 | Lokale vurderinger pr. model og rolle, timing og RAM. Automatisk facit findes kun i testværktøjerne på PC. Ingen træning af modelvægte. |
| 30 | [Ti nye opgaver](unseen.json) og [oprindelige resultater](results.md). |

## Faktiske målinger

Windows med lokal Ollama, Swift og GRDB under Linux. Kun fiktive kilder. 500 kernetests bestod. LabSession blev kontrolleret for lokalt svar, genåbning, samme ID og sletning. Web blev prøvet med JSON- og SSE-data uden en rigtig forbindelse.

| Prøve | HauhauCS Q4_K_M | XXS |
|---|---:|---:|
| Første 15 kendte opgaver | 15/15 | 14/15 |
| Første blindprøve | 9/10 | 7/10 |
| Gentest af samme ti efter ændringer | 10/10 | 9/10 |

XXS bad korrekt om den manglende væglængde i den første runde. Det automatiske kriterium for talemåden accepterede ikke »én enkelt handling« i de sidste to runder. Ved gentest sorterede begge korrekt med lokal kode og leverede det korrekte antal 375. Første blindresultat bevares. Gentesten kan ikke bruges til at forudsige en procentsats for nye opgaver. Den afprøvede Swift-opgavemotor er fælles. Brugerfladen, iOS-modellerne, installering og faktisk RAM må afprøves på iPhone.
