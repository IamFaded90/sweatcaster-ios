# 10 — Forslag til yderligere forbedringer

Ud over rettelserne i 08. Licenser er tjekket på projekternes egne sider/dokumentation den 26. december 2026. Intet her er implementeret eller testet.

## 1. Sangtekster fra LRClib (løser K2)
- **Hvad:** Gratis API (lrclib.net) med ren tekst + tidskodede tekster (LRC-format), opslag på titel/kunstner/album/varighed (±2 sek.), ingen nøgle — kun et beskrivende User-Agent. Passer direkte ind i den eksisterende `FollowLyrics`-visning.
- **Licens/status (tjekket på lrclib.net og projektets API-dokumentation):** Selve tjenesten og dens serverkode er åbne (server MIT, Lyricsfile-format CC0), **men teksterne er crowdsourcede og tilhører stadig sangskrivernes forlag** — LRClib giver ingen rettigheder videre. Til en personlig app er det den løsning, open source-afspillere bruger; til en kommerciel udgivelse kræver viste tekster en aftale (fx Musixmatch/LyricFind). Forslaget er derfor ærligt betinget af appens personlige brug.
- **Værdi:** Den største enkeltstående funktionsgevinst i musikken for mindst kode.

## 2. Albumdata og covers fra MusicBrainz + Cover Art Archive (løser K1 delvist)
- **Hvad:** MusicBrainz giver album/kunstner-struktur (udgivelser, sporlister); Cover Art Archive leverer forsider i 250/500/1200 px. Gratis API, ca. 1 kald/sek. og beskrivende User-Agent.
- **Licens (tjekket hos MetaBrainz):** MusicBrainz' kernedata er **CC0 (public domain)**. Tillægsdata (tags, ratings) er CC BY-NC-SA. **Coverbillederne forbliver rettighedshavernes ejendom** — arkivet giver ingen licens på billederne ("brug på eget ansvar", med attribution og rate-limit-overholdelse som praksis). Egnet til personlig brug med attribution; ikke en kommerciel billedlicens.
- **Værdi:** Giver album- og kunstnersider rigtigt indhold i stedet for tomme strukturer.

## 3. EQ via AudioKit — kun sammen med et motorskift (udskyder M4 bevidst)
- **Hvad:** AudioKit/SoundpipeAudioKit indeholder færdige EQ-filtre (parametrisk EQ, hylder) som Swift-pakker.
- **Licens (tjekket på GitHub-repositorierne):** **MIT** — fri at bruge, også kommercielt, med attribution.
- **Ærlig begrænsning:** Den nuværende motor er en bar `AVPlayer`, som ikke kan EQ-behandles. EQ kræver et skift til `AVAudioEngine`-baseret afspilning — et større indgreb, der bør være sin egen beslutning, ikke en sidegevinst. Forslaget er derfor parkeret som strategisk valg, ikke som en rettelse.

## 4. Køen som delt oplevelse på tværs af app og pc
Appen har allerede en pc-bro. En "fortsæt på pc'en"-knap i den store afspiller (samme kø, samme position via det eksisterende snapshot-format) ville gøre musikken til den første funktion, der flyder mellem enhederne. Kræver kun protokolarbejde på den eksisterende `MusicPlaybackSnapshot` — ingen nye afhængigheder.

## 5. Roligere afspiller som standard for brugeren
Giv den store afspiller en "Rolig visning"-tilstand (samme idé som appens eksisterende rolige bevægelsesindstilling): kun cover, titel, transport og spol — kø, tekster og indstillinger bag ét tryk. Det er den direkte designmedicin mod hovedpine-belastningen og genbruger de eksisterende komponenter.

## 6. Allerede i projektet — og i orden
Til sammenligning er disse open source-forhold allerede håndteret korrekt i koden: **Mixtape** (MIT) driver Dit mix, og licensen vises inde i appen (`MusicMixView`); **MusicWorkbenchRuntime** (MIT ifølge dens `Package.swift`) driver stem-adskillelse; **Kingfisher** (MIT) leverer cover-indlæsning; den Spotube-inspirerede katalogkode har `Dependencies/Spotube/NOTICE.md` i repoet. Eneste hul: Spotube-attributionen vises ikke inde i appen, som Mixtapes gør — det bør følge samme mønster.
