# FadedAI Test · Stemmestudiet

Åbn chatten, tryk på bottens ansigt, og vælg **Profil → Stemmestudie**. Du kan også vælge **Stemmestudie** i modelmenuen eller **Åbn i Stemmestudiet** under de tre prikker ved et færdigt svar.

**Status** · Koden ligger lokalt på testgrenen. Prøverne på iPhone nedenfor er åbne. De kræver en senere installeret testversion. Du kan lade PC’en være slukket under hele prøven.

## Første prøve på fem minutter

1. Vælg en dansk Apple-stemme på A og en anden på B. Tryk **Lav og afspil** for hver. Du kan genafspille klippene uden ny generering.
2. Vælg **Gem** på ét klip, og find det under **På denne iPhone**. Slå **Læs nye chatsvar op** til, vælg den ønskede side og tryk **Brug til bot**.
3. Skriv »Hej igen« i chatten med en hentet lokal chatmodel. Stop oplæsningen, genåbn tråden og se, om det gamle svar forbliver stille.
4. Brug **Min egen stemme** eller **Supertonic 3** til næste prøve. De kræver en særskilt download over internet første gang.

## Alle 20 prøver

Brug gerne en ekstra testbot, din egen lydoptagelse og tekst uden private oplysninger. Hent først de ønskede modeller med Wi-Fi, og slå så flytilstand til med Wi-Fi slukket på de lokale prøver.

| Nr. | Prøve | Det skal du se eller høre |
| --- | --- | --- |
| 1 | Åbn **Min egen stemme** og hent Chatterbox. | Den er først klar efter kontrol af pakken. Ved pladsmangel vises en fejl. |
| 2 | Vælg en original lydfil fra **På min iPhone**. Brug 10–60 sekunders tydelig tale, højst 20 MB. Bekræft brugsretten og opret stemmen. | Et navn kan redigeres. Lyt til hele prøven, godkend den og tryk **Brug til bot**. En afbrudt prøve kan ikke godkendes. |
| 3 | Optag med mikrofonen. Prøv også at afvise adgang. | En optagelse på 25–30 sekunder kan afspilles. Afvisning blokerer ikke filvalg. |
| 4 | Skift mellem dansk og engelsk (USA). | Prøv »Rødgrød med fløde« og »Meet me at the theater at five«. Vælg Apple en-US for en bestemt amerikansk stemme. De to neurale motorer bruger generelt engelsk. |
| 5 | Luk appen, slå flytilstand til og åbn den igen. | Lav ny lyd fra ny tekst med de hentede stemmer. Manglende pakker må ikke sende teksten til en onlinetjeneste. |
| 6 | Slå internet til. Åbn **ElevenLabs**, og indtast en nøgle i det sikre felt. | Kontrollen skal lykkes, før nøglen gemmes for denne bot. En forkert nøgle må ikke erstatte den gamle. |
| 7 | Tryk **Hent mine stemmer**. | Egne stemmer vises. Prøv en anden bot, som ikke har samme adgang. |
| 8 | Åbn en stemme og vælg den tilgængelige prøve. | Prøven kan afbrydes. En manglende prøve udløser ikke en ny betalt oplæsning. |
| 9 | Prøv **Vis mine originaloptagelser** med en understøttet stemme og **Gem MP3 på iPhone** under tidligere oplæsninger. | En tilgængelig original kan åbnes i det lokale oprettelsesforløb. En gemt MP3 kan høres offline. |
| 10 | Vælg ElevenLabs til oplæsning. Kontrollér teksten og annullér. Godkend kun en ny prøve, hvis du ønsker at bruge credits. | Ét konkret ja dækker én oplæsning. Ingen automatisk gentagelse. Fjern nøglen og kontrollér, at den gamle stemme ikke længere kan bruge den. |
| 11 | Giv to bots hver sin stemme og genåbn appen. | Stemmer og klip følger den valgte bot. Fælles modelpakker skal kun hentes én gang. |
| 12 | Juster afspilningstempoet, og prøv også tonehøjden med Apple. | Tempo ændrer afspilningen. Den eksporterede fil har oprindeligt tempo. |
| 13 | Slå automatisk oplæsning til på en lokal stemme. | Et nyt fuldført svar læses én gang. Ældre svar, afbrudte svar og ventende godkendelser starter ingen oplæsning. |
| 14 | Se botten under oplæsning og i en talepause. | Munden følger lydstyrken. Kontrollér også **Reducer bevægelse**. |
| 15 | Stop under klargøring og under tale. Skift tråd, lås skærmen og afbryd høretelefonerne. | Lyden stopper og et forsinket svar starter ikke forfra. En godkendt onlineforespørgsel kan allerede have kostet credits. |
| 16 | Hent Supertonic 3, ca. 220 MB. | Vælg mellem 10 stemmer. Afprøv en ny tekst i flytilstand. |
| 17 | Skift flere gange mellem 9B-chat, egen stemme og Supertonic. | Ingen nedlukning eller selvvalgt tjenesteskift. Notér model, ventetid og eventuel RAM-advarsel. |
| 18 | Sæt en hentning på pause. Genåbn, genoptag, afbryd igen og prøv at slette en testpakke og hente den på ny. | Færdige filer genbruges. En afbrudt fil kan starte forfra. Bekræft sletning særskilt. Sletning af fælles model påvirker alle bots, men bevarer profiler og gemte klip. |
| 19 | Brug samme tekst til A og B og skift hurtigt mellem dem. | Hver prøve og tid til lyd tilhører det rigtige valg. Ny tekst rydder prøverne. Kun **Brug til bot** ændrer valget i chatten. |
| 20 | Gem et klip, del til Filer, genåbn, annullér sletning og slet derefter kun en testkopi. | Original og eksporteret kopi bevares. Prøv at gemme et nyt klip bagefter. |

**Grænser** · Stemmestudiet gemmer ét klip ad gangen, op til 185 tegn med egen stemme, 220 med Supertonic, 500 med Apple eller 1.000 med ElevenLabs. Længere lokale chatsvar opdeles under oplæsning. [ElevenLabs tillader ikke eksport af selve stemmeklonen](https://elevenlabs.io/docs/help-center/product/voices/voice-cloning/can-i-export-my-voice-clones). En lokal stemme fra [egne tilgængelige originaler](https://elevenlabs.io/docs/api-reference/voices/samples/get) kan lyde anderledes. Tidligere oplæsninger er [lydfiler](https://elevenlabs.io/docs/api-reference/history/get-audio).

## Hvad er kontrolleret lokalt?

- `bash LabChecks/check_agent.sh --voices` kører Swift-prøver på Linux og kontrollerer iOS-syntaks. Den bruger fiktive filer, simuleret RAM og HTTP-svar samt den faktiske Supertonic-filliste.
- `python LabChecks/check_speech.py` tester oplæsning, afvisning, tilbagekaldt adgang, dobbelttryk og genafspilning. Den bruger testudgaver af lyd, nøglering og net. Den kan køres med `--docker` efterfulgt af navnet på en eksisterende Swift-testcontainer.
- `bash LabChecks/check_agent.sh` kører også chat, brugerindstillinger, genåbning, forbindelser og botadskillelse. Den kræver de lokale testobjekter beskrevet i [agentprøven](AGENT-65-DA.md).
- Disse kontroller måler ikke lydkvalitet, rigtig netkontakt, en fysisk iPhones RAM eller om iOS kan køre de hentede modeller.
