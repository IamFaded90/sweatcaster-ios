# Plan 11 — Chat-runden: Research & QoL (Fase 1)

**Dato:** 2026-12-27 · **Status:** Kun analyse/research. Ingen kode, ingen build, ingen beslutning truffet.
**Formål:** Mønstre fra de bedste chat-/agentprodukter, set gennem brugerens mål, plus en prioriteret QoL-liste til FadedAI-chatten.

## Sådan læses markeringerne

- **[VERIFICERET — officiel kilde]** = læst direkte på producentens hjælpe-/dokumentside i denne research (link vedlagt).
- **[VERIFICERET — sekundær kilde]** = en offentlig guide/artikel, der eksplicit bygger på producentens dokumentation og er tjekket i denne research. Svagere end officiel kilde; navne på knapper/planer kan afvige på brugerens egen konto.
- **[USIKKERT / ALMEN VIDEN]** = almen viden eller ikke dokumenteret i denne research. Skal ikke bruges som facit uden nyt tjek.

> Ærlighedsnote: Flere produkter ændrer navne og menuer ofte (i kilderne ses fx ChatGPTs modelvælger og Geminis modelnavne ændret flere gange i 2026). Mønstrene nedenfor er stabile; de konkrete menunavne er det ikke nødvendigvis.

---

# 1. Mønstre fra de bedste

Produkter undersøgt: **ChatGPT (OpenAI), Claude (Anthropic), Google Gemini, OpenBot, Muse (Meta)**.

Advarsel om OpenBot: Navnet dækker i de offentlige kilder over **mindst tre forskellige projekter** — (1) en plugin-host dokumenteret på docs.openbot.build, (2) et open-source, self-hosted bot-team på GitHub (regnull/openbot), og (3) open-bot.app med plugin-marketplace. De må ikke blandes sammen. Nedenfor markeres det, hvilken kilde et mønster kommer fra, og OpenBot-påstande skal gen-tjekkes mod det konkrete produkt, brugeren bruger, før de bruges i design.

## (a) Samtaledesign og composer

**Mønster: Én composer i bunden er hele indgangen — værktøjer, filer, stemme og tilstande bor i eller ved den, ikke i separate skærme.**

- ChatGPT: Deep Research startes fra `+`-menuen i beskedfeltet, med `/Deepresearch` som genvej eller fra sidebaren — samme samtale, tre indgange. [VERIFICERET — officiel kilde] https://help.openai.com/en/articles/10500283-deep-research-in-chatgpt
- ChatGPT: Model-/tænkeniveau vælges i selve beskedfeltet (web) eller øverst i samtalen (mobil), ikke i Indstillinger. [VERIFICERET — sekundær kilde, bygger på OpenAI release notes] https://help.openai.com/en/articles/6825453-chatgpt-release-notes
- Claude: Model + effort vælges i pillen ved siden af send-knappen; stemme- og dikteringsikoner sidder i selve indtastningsfeltet. [VERIFICERET — sekundær kilde] https://freakyjolly.com/claude-extended-thinking-effort/ og [VERIFICERET — officiel kilde for stemme] https://support.claude.com/en/articles/11101966-use-voice-mode
- Gemini: Deep Research og kildevalg startes fra tekstfeltet (Add Files > Deep Research; Sources). [VERIFICERET — sekundær kilde, bygger på Googles hjælpesider] https://www.llms.blog/posts/how-to-use-gemini-deep-research
- Muse: Brugeren kan sende flere beskeder i træk uden at vente på svar; agenten arbejder videre i baggrunden. [VERIFICERET — sekundær kilde] https://www.graniteai.co/tools/getting-started-with-muse
- [USIKKERT / ALMEN VIDEN] Alle fem bruger streaming-svar som standardoplevelse og en stop-mulighed under generering. Det er branchestandard, men blev ikke dokumenteret produkt for produkt i denne research — behandl det som designkonvention, ikke som verificeret produktfaktum.

**Læring:** Composer'en skal være smal og konstant. Alt ekstra (vedhæft, stemme, kamera, tilstand) er ikoner i/ved feltet — ikke menuer, brugeren skal lære først.

## (b) Automatisk værktøjs-/funktionsvalg uden menuer

**Mønster: Modellen vælger selv værktøj ud fra værktøjets beskrivelse; appen — ikke modellen — udfører kaldet og kan validere/stoppe det.**

- Claude API (officiel dokumentation): Med standard `tool_choice: {"type":"auto"}` afgør Claude pr. tur, om den kalder et værktøj eller svarer direkte. Den kalder, når anmodningen matcher værktøjets beskrevne evne, og svaret ikke allerede er i konteksten; den svarer direkte ved stabil viden, kreative opgaver og samtale. Grænsen kan styres via systemprompten. Modellen udfører aldrig selv noget: den sender et struktureret `tool_use`-kald, appen kører det og sender `tool_result` tilbage. [VERIFICERET — officiel kilde] https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview
- Samme kilde: Værktøjsbeskrivelsen er den vigtigste faktor for korrekt valg; `strict: true` tvinger kald til at følge schemaet. Hvert værktøj koster tokens i konteksten (navn + beskrivelse + schema + et fast tool-use-systemprompt-tillæg). [VERIFICERET — officiel kilde] https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview
- OpenAI function calling følger samme kontrakt: modellen beslutter (`tool_choice: "auto"` som standard), udsender `function_call` med JSON-argumenter, appen udfører og returnerer resultatet; parallelle kald er mulige. [VERIFICERET — sekundær kilde, opsummerer OpenAIs dokumentation] https://www.neurals.ca/tech/openai/function-calling/
- ChatGPT som produkt: Den tidligere separate "agent mode" er ifølge sekundære kilder fjernet, og agent-evnerne er flyttet ind i den almindelige chat/Work — brugeren beskriver bare opgaven i chatten. [VERIFICERET — sekundær kilde; OpenAIs egen formulering ikke åbnet direkte i denne research] https://promptlyfound.com/platforms/openai/chatgpt-agent
- OpenBot (regnull/openbot, GitHub): Bots vælger fra et register af indbyggede værktøjer + egne Python-værktøjer + MCP-værktøjer, valgt pr. bot; kerneværktøjer som `ask_human`, `recall_messages` og hukommelsesværktøjer er altid til stede. [VERIFICERET — sekundær kilde, projektets egen README] https://github.com/regnull/openbot
- OpenBot (docs.openbot.build): Systemet er bygget som plugins på én host; chats-pluginet leverer "Chats, Turns, tools og Live connections". [VERIFICERET — sekundær kilde, projektets egen dokumentation] https://docs.openbot.build/plugins/

**Læring:** "Ingen menuer" opnås ikke med en større menu, men med: få, skarpt beskrevne værktøjer + auto-valg + schema-validering i appen + mulighed for at indlæse værktøjer efter behov (tool search) i stedet for at vise alle til modellen på én gang.

## (c) Statusvisning under lange opgaver

**Mønster: Plan først (som kan rettes), derefter synlig fremdrift trin for trin, mulighed for at afbryde/ændre kurs undervejs, og notifikation ved færdig — opgaven kører videre i baggrunden.**

- ChatGPT Deep Research: (1) foreslået research-plan, som brugeren kan gennemse og ændre **før** start, (2) fremdrift kan følges live, og man kan afbryde undervejs for at justere fokus/kilder, (3) færdig rapport åbner i fuldskærm med indholdsfortegnelse, "sources used" og **aktivitetshistorik** over forløbet. [VERIFICERET — officiel kilde] https://help.openai.com/en/articles/10500283-deep-research-in-chatgpt
- Gemini Deep Research: Samme form — plan vises, "Edit plan" før start, derefter "Start research"; typisk 5-10 min.; sidepanel viser fremdrift; mobilappen sender notifikation, når rapporten er klar. [VERIFICERET — sekundær kilde, bygger på Googles hjælpesider] https://www.llms.blog/posts/how-to-use-gemini-deep-research og https://hestaren.com/articles/gemini-deep-research-for-business/
- ChatGPT planlagte opgaver: Opgaver bor på en "Scheduled"-side, kan redigeres/pauses/slettes, og notifikation vælges som Push, Email eller begge i Settings > Notifications. [VERIFICERET — sekundær kilde, bygger på OpenAI Help] https://workbranch.ai/guides/chatgpt-scheduled-tasks
- Claude stemme-opgaver: Brugeren kan give en opgave (dokument/præsentation/regneark) med stemmen og **blive ved med at tale, mens Claude arbejder**; resultatet meldes tilbage i samme samtale. [VERIFICERET — officiel kilde] https://support.claude.com/en/articles/11101966-use-voice-mode
- Muse: Lange jobs fortsætter, efter appen lukkes, og Muse "kommer tilbage, når den har brug for dit OK". [VERIFICERET — sekundær kilde] https://agentmsgr.com/blog/how-to-use-meta-muse/
- OpenBot (regnull/openbot): Godkendelsesspørgsmål **pauser** kørslen, indtil et menneske svarer (`ask_human`). [VERIFICERET — sekundær kilde, projektets README] https://github.com/regnull/openbot

**Læring:** Status er ikke en spinner. Det er: plan → trinliste der tikkes af → "arbejder stadig" ved ventetid → afbryd/justér altid mulig → færdig-notifikation + en aktivitetshistorik, man kan åbne bagefter.

## (d) Hukommelse — hvad gemmes, hvad kan brugeren se/rette/slette

**Mønster hos alle: To lag — (1) det brugeren selv har bedt om at gemme, (2) det systemet lærer automatisk. Begge lag er samlet ét sted, kan læses, rettes og slettes enkeltvis, og sletning af en chat sletter IKKE automatisk hukommelsen fra den.**

- ChatGPT: Kilder kan være tidligere chats, gemte minder, custom instructions, gemte filer og forbundne apps (fx Gmail). Brugeren kan se et "memory summary", rette det ved at markere tekst og skrive en rettelse, vælge "Don't mention this again" (dæmper brug, sletter ikke kilden) eller "Delete and turn off memory". Når personlig kontekst bruges, kan "Sources" under svaret vise, hvilken chat/hukommelse/fil der bidrog, med mulighed for at rette/slette/markere irrelevant. Sletning kræver sletning **hvert sted**, detaljen bor. [VERIFICERET — officiel kilde] https://help.openai.com/en/articles/8590148-memory-in-chatgpt
- Claude: Hukommelse gemmes som emner ("Topics") under Settings > Your Claude; hvert emne kan åbnes, redigeres og slettes; "Pause memory" beholder, "Reset memory" sletter alt permanent; sletning af en chat fjerner ikke hukommelsesemner fra den. Brugeren kan også rette hukommelse direkte i chatten. [VERIFICERET — sekundær kilde, bygger på Anthropics hjælpesider] https://thetidychat.com/blog/claude-memory
- Gemini: "Saved info / Personal context" (i nyere kilder omdøbt til "Instructions for Gemini" under Personal Intelligence) kan tilføjes både manuelt og ved at bede Gemini huske noget i chatten; hvert punkt kan findes, redigeres og slettes; funktionen virker ikke i Gemini Live-samtaler og kræver 18+ og personlig konto. Når gemt info bruges, markeres det med "Your saved info" under svaret. [VERIFICERET — officiel kilde] https://support.google.com/gemini/answer/16413516?hl=en&co=GENIE.Platform%3DAndroid
- Muse: Hukommelse ligger i en læsbar/redigerbar fil (Memory.md); identitet/personlighed i tilsvarende filer (Soul.md / Identity.md); en "forget"-funktion sletter emner, og fuld reset sletter chats, filer og aktive opgaver. [VERIFICERET — sekundær kilde] https://agentcomparison.net/agents/muse/ og https://agentmsgr.com/blog/how-to-use-meta-muse/
- OpenBot (regnull/openbot): Pr.-bot langtidshukommelse (LangMem), som botten selv kan søge i og opdatere, med automatisk baggrundsrefleksion efter hver kørsel; værktøjerne `manage_memory`/`search_memory` er kerneværktøjer. [VERIFICERET — sekundær kilde, projektets README] https://github.com/regnull/openbot

**Læring:** Det afgørende er ikke at *have* hukommelse, men at brugeren kan **se den som en liste, rette én linje og slette én linje** — og at svaret viser, *når* hukommelse blev brugt ("Sources"-mønsteret). Skjult hukommelse skaber utryghed og fejl, der aldrig rettes.

## (e) Godkendelser før handlinger udadtil

**Mønster: Læsning kører frit; skrivning/handling udadtil stopper ved en godkendelse med præcis scope: én gang / denne opgave / dette site / altid / afvis. Afgørelsen kan gemmes som regel, så samme godkendelse ikke spørges igen.**

- Muse: Pr.-connector læse/skrive-gates; godkendelsesvalg dokumenteret som "Allow once / for this task / for this site / Always allow / Deny"; aktivitetslog; som standard sendes e-mail og andre vigtige handlinger ikke uden godkendelse, og køb/pengbevægelser kræver eksplicit godkendelse. [VERIFICERET — sekundær kilde] https://agentcomparison.net/agents/muse/ og https://www.stork.ai/en/muse
- ChatGPT agent/Work (sekundære kilder): Spørger før den åbner et nyt site, før booking/betaling; login overtages af brugeren selv via sikker formular (aldrig kodeord i chatten); visse sites kræver overvågning ("watch mode"). [VERIFICERET — sekundær kilde] https://promptlyfound.com/platforms/openai/chatgpt-agent
- OpenBot (regnull/openbot): `ask_human` eller godkendelsesflag pr. værktøj; kørslen pauser, til mennesket svarer. Vigtig undtagelse i samme kilde: bots, der kører via en ekstern coding-CLI, styres af CLI'ens egne regler — OpenBots godkendelser gælder ikke dér. [VERIFICERET — sekundær kilde, projektets README] https://github.com/regnull/openbot
- ChatGPT Deep Research: Bruger kun **læse**-handlinger fra forbundne apps under research — skrivehandlinger er bevidst udeladt. [VERIFICERET — officiel kilde] https://help.openai.com/en/articles/10500283-deep-research-in-chatgpt

**Læring:** Godkendelseskortet skal vise *hvad, til hvem, med hvilke data* — og tilbyde scope-valg, så brugeren gradvist kan give stående tillid til sikre handlinger i stedet for at blive spurgt om alt, hver gang. Det matcher direkte FadedAIs eksisterende regel-sprog ("Del aldrig" osv.), som i dag ifølge tidligere review ikke håndhæves af kald — mønsteret her er, at håndhævelsen sker i app-laget ved hvert værktøjskald, ikke i modellens prompt.

## (f) Modelvalg og indsatsniveauer ("thinking")

**Mønster hos alle tre store: To akser, ikke én — (1) modelklasse (hurtig / balanceret / stærkest), (2) indsatsniveau (instant/lav → høj/max). Standard er automatisk routing; manuel kontrol er ét tryk væk i composer'en, og højere indsats koster synligt mere tid/kvote.**

- ChatGPT: Modelvælgeren blev forenklet til Instant / Medium / High / Extra High (+ Pro-varianter på Pro); Instant kan auto-skifte til Medium, hvis opgaven kræver det, og den automatik kan slås fra i Settings > General. [VERIFICERET — officiel kilde, release notes gengivet i søgeresultat] https://help.openai.com/en/articles/6825453-chatgpt-release-notes
- Claude: Effort-niveauer Low / Medium / High / Extra high / Max i samme menu som modellen ved send-knappen; "Default" markerer modellens anbefalede niveau; på nyere modeller er thinking altid til og kan ikke slås fra — man skruer i stedet ned for effort. Højere effort = mere grundig, men langsommere og større kvoteforbrug, sagt direkte i menuen. [VERIFICERET — sekundær kilde, bygger på Anthropic Help] https://freakyjolly.com/claude-extended-thinking-effort/
- Gemini: Tidligere Fast / Thinking / Pro som tilstande er ifølge kilderne erstattet af modelvalg + separat thinking-niveau (Low/Medium/High) og en Auto-tilstand, der vælger for brugeren. Navnene har skiftet flere gange — selve mønsteret (auto som standard, niveau som separat akse) er det stabile. [VERIFICERET — sekundær kilde; navne USIKRE, skifter ofte] https://www.aiwhatsnew.online/blog/gemini-fast-vs-thinking-vs-pro/
- Claude stemme: Stemmetilstand starter med sidst brugte tekstmodel og kan skifte model/effort midt i samtalen. [VERIFICERET — officiel kilde] https://support.claude.com/en/articles/11101966-use-voice-mode

**Læring for FadedAI:** Brugeren skal som udgangspunkt **aldrig** vælge model. Vis i stedet én rolig oplysning: hvor svaret kom fra (iPhone/PC/Cloud — den allerede aftalte segmenterede pill) + et reelt målt tal, og lad indsats være en enkelt kontrol ("Hurtig / Normal / Grundig") gemt i model-chippen. Auto-eskalering skal være synlig ("skiftede til Cloud, fordi opgaven krævede flere trin"), ikke skjult.

## (g) Svarhandlinger — regenerér, redigér, forgrening, del

- Claude: Redigering af egen tidligere besked skaber en ny version/forgrening af samtalen fra det punkt; Retry giver nyt svar på samme besked; svar har kopiér-knap. I den nyere sammenlagte Chat/Cowork-oplevelse er forgrening fra tidligere punkt ifølge kilderne midlertidigt ikke tilgængelig — dvs. selv store produkter mister funktionen ved redesigns. [VERIFICERET — sekundær kilde, bygger på Anthropic Help] https://workbranch.ai/guides/claude-branch-conversation
- ChatGPT: Deling sker som link til et **øjebliksbillede** (snapshot) af samtalen; nye beskeder kommer ikke med, før linket opdateres; links administreres/slettes under Settings > Data controls > Shared links; deling af ét enkelt svar er muligt. [VERIFICERET — sekundær kilde, bygger på OpenAI Help] https://freakyjolly.com/share-chatgpt-chat/
- ChatGPT Deep Research-rapporter kan downloades som Markdown, Word eller PDF. [VERIFICERET — officiel kilde] https://help.openai.com/en/articles/10500283-deep-research-in-chatgpt
- Gemini Deep Research-rapporter kan eksporteres til Google Docs inkl. kildehenvisninger. [VERIFICERET — sekundær kilde] https://www.llms.blog/posts/how-to-use-gemini-deep-research
- [USIKKERT / ALMEN VIDEN] Kopiér, regenerér og "fortsæt" findes i praksis overalt, men blev ikke dokumenteret produkt for produkt her. Behandl dem som forventet standardadfærd, ikke som differentiering.

**Læring:** De handlinger, der betyder noget for brugeren, er: **redigér egen besked** (retter misforståelser uden ny samtale), **regenerér** (nyt forsøg uden at skrive igen), **forgrening light** (behold begge svar ved et redigeret punkt) og **del som snapshot** (modtageren ser præcis det, man delte — ikke senere beskeder).

## (h) Stemmesamtaler

**Mønster: Tre adskilte ting, som ikke må blandes sammen i UI: (1) diktering (tale → tekst i feltet, kan rettes før send), (2) stemmesamtale (to-vejs, kan afbrydes midt i en sætning, transskript gemmes i chatten), (3) baggrundsstemme (samtalen fortsætter med låst skærm / i andre apps).**

- Claude (officiel): Voice mode har hands-free (lytter løbende, svarer ved naturlige pauser) og push-to-talk (til støjende omgivelser); man kan skifte mellem tekst og stemme i samme samtale uden at miste kontekst; stemme kan bruge forbundne værktøjer og sætte opgaver i gang, mens man taler videre; lyd gemmes som standard **ikke** — kun transskriptet gemmes i chathistorikken; dansk er på listen over understøttede stemmesprog (beta uden for engelsk). [VERIFICERET — officiel kilde] https://support.claude.com/en/articles/11101966-use-voice-mode
- ChatGPT Voice: Live-samtale, hvor man kan afbryde ved at tale ind over; diktering er en separat knap; baggrundssamtaler kan fortsætte i andre apps; transskript lander i chatten; kamera/skærmdeling findes på mobil på betalte planer ifølge kilderne. [VERIFICERET — sekundær kilde, bygger på OpenAI Help] https://aidigested.com/tutorials/how-to-use-chatgpt-voice-mode
- Gemini Live: Kan afbrydes ved at tale (kan slås fra, så tryk på skærmen afbryder i stedet); Mute / Hold / End er tre forskellige tilstande (mikrofon fra men samtale i live / pause / afslut med transskript); captions kan slås til; Live virker ikke til at gemme info i Personal context. [VERIFICERET — sekundær kilde, bygger på Google Help] https://www.lilachbullock.com/how-to-interrupt-mute-and-add-captions-in-gemini-live/ og [VERIFICERET — officiel kilde for Live-begrænsningen] https://support.google.com/gemini/answer/16413516?hl=en&co=GENIE.Platform%3DAndroid

**Læring:** For en bruger med hovedpine og meget diktering er rækkefølgen: diktering først (kan rettes før send), derefter stemmesamtale med **afbrydelse + transskript i chatten**, og altid en tydelig mikrofon-tilstand. Push-to-talk som alternativ til støj er et lille, men reelt mønster.

## (i) Kildehenvisninger ved research

**Mønster: Påstande bærer klikbare henvisninger; der findes en samlet "sources used"-liste; planen kan rettes før søgning; kilder kan begrænses til valgte sites; og produktet siger selv, at henvisning ≠ bevis — brugeren skal åbne kilden ved tal/datoer/citater.**

- ChatGPT Deep Research: Struktureret rapport med citations/source links "so you can verify the information", sources-used-sektion, aktivitetshistorik; kilder kan begrænses via Sites > Manage sites (slås fuld web-søgning fra, søges kun på de valgte domæner); forbundne apps bruges kun med læse-adgang. [VERIFICERET — officiel kilde] https://help.openai.com/en/articles/10500283-deep-research-in-chatgpt
- Gemini Deep Research: Rapport med inline-citations og kildeliste; Google Search er standardkilde, Gmail/Drive/Chat kan vælges til/fra under Sources; eksport til Docs beholder henvisningerne. [VERIFICERET — sekundær kilde] https://www.llms.blog/posts/how-to-use-gemini-deep-research
- Claude server-værktøj web_search: Anthropic kører søgningen og returnerer **citerede** resultater i samme svar. [VERIFICERET — officiel kilde] https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview
- ChatGPT Memory-"Sources" er samme mønster vendt indad: også *personlige* kilder (hvilken hukommelse/chat der formede svaret) vises under svaret. [VERIFICERET — officiel kilde] https://help.openai.com/en/articles/8590148-memory-in-chatgpt

**Læring:** I FadedAI skal et research-svar altid kunne foldes ud til: hvilke kilder, hvilken dato, hvilket citat. Og samme gennemsigtighed bør gælde hukommelse: "Jeg brugte dette om dig" som en lille, trykbar linje — ikke en skjult prompt.

---

# 2. Brugerens mål som linse

**Målet:** Brugeren skriver til sin AI i FadedAI, ligesom han skriver til Muse her: AI'en finder selv værktøjerne, brugeren bliver i chatten og involveres **kun ved beslutninger**. Tre motorer bag: lokal model på iPhone + PC + cloud.

## Afgørende mønstre for præcis det mål

1. **Auto-værktøjsvalg med app-styret udførelse (fra 1b).** Det er kernen i hele målet. Modellen foreslår kald; FadedAI-appen validerer schema, tjekker delingsregler og udfører. Uden det lag er "AI'en finder selv værktøjerne" bare en prompt-forhåbning. Med det lag kan samme chat køre på alle tre motorer.
2. **Tre-vejs routing vist ærligt (fra 1f).** Lokal til det simple og private, PC til det tunge/lokale, cloud til flertrins og research. Routingen skal være automatisk, men **synlig** (den aftalte iPhone/PC/Cloud-pill øverst) og **forklarlig med én linje**, når den skifter. Det er FadedAIs ækvivalent til ChatGPTs auto-skift Instant→Medium — bare gjort synlig i stedet for skjult.
3. **Godkendelse kun ved beslutninger, med scope (fra 1e).** Læs frit, spørg ved send/køb/slet/del. Valgene én gang / denne opgave / altid / aldrig gør, at brugeren over tid bliver spurgt *mindre*, ikke mere. Det er forskellen på "bliv i chatten" og "bliv afbrudt af chatten".
4. **Plan + trinstatus + baggrundskørsel (fra 1c).** Lange opgaver (sang, video, research, PC-jobs) skal vise plan, afkrydsede trin og kunne forlades. Notifikation ved færdig er ikke ekstra — det er det, der gør, at brugeren tør sætte noget stort i gang.
5. **Synlig, retbar hukommelse (fra 1d).** Fordi AI'en handler på egne vegne, er fejl i hukommelsen farligere end i en ren chat. Liste-visning, ret/slet pr. linje og "brugt hukommelse"-markering under svar er afgørende tillidsinfrastruktur — og passer til, at FadedAI allerede har hukommelsesfiler som koncept (Muse-mønsteret).
6. **Kilder ved research (fra 1i).** Når AI'en selv vælger at researche, skal svaret bære sine kilder, ellers kan brugeren ikke skelne fund fra gæt — særligt vigtigt, fordi den lokale model (se afsnit 4) ikke må være kilde til fakta.
7. **Stemme som fuld indgang (fra 1h).** Diktering + afbrydelig stemmesamtale, der kan sætte opgaver i gang og bruge samme værktøjer som tekst. For denne bruger er stemme ikke en feature ved siden af chatten — det er ofte hovedindgangen.

## Mønstre, der er mindre afgørende (bevidst nedprioriteret)

- Avanceret forgreningstræ med pile mellem versioner: nyttigt, men tungt at forstå; "redigér + behold gammelt svar" dækker 90 %.
- Mange modelnavne i en vælger: strider direkte mod målet. Ét auto-valg + én indsats-kontrol er nok.
- Delingslinks til hele samtaler: praktisk, men ikke kernen i en personlig, lokal-først agent — og det rejser privatlivsspørgsmål, som snapshot-princippet kun delvist løser.

---

# 3. QoL-punkter til chatoplevelsen (42 punkter)

Prioritet: **Høj** = uden den føles chatten ufærdig i daglig brug. **Mellem** = mærkbar lettelse, bør med i runden eller næste. **Lav** = god, når kernen sidder.

## Høj prioritet

| # | Punkt | Begrundelse (én linje) |
|---|------|------|
| Q1 | Streaming af svar, ord for ord | Brugeren ser med det samme, at der arbejdes, og kan afbryde et forkert spor tidligt. |
| Q2 | Stop-knap under al generering og alle værktøjskald | Én tydelig udvej ved fejl, ventetid eller fortrudt besked — også midt i et værktøjsforløb. |
| Q3 | Skriv videre, mens AI'en arbejder (besked-kø) | Brugeren dikterer ofte flere tanker i træk; køen opsamler dem i rækkefølge i stedet for at blokere feltet. |
| Q4 | Fortryd send i få sekunder + redigér egen besked | Dikteringsfejl og garblede ord rettes uden ny samtale og uden at miste konteksten. |
| Q5 | "Fortsæt"-knap ved afbrudt svar | Netværks- og grænseafbrydelser er uundgåelige på mobil; ét tryk genoptager i stedet for at starte forfra. |
| Q6 | Statuslinje pr. opgave: plan, aktuelt trin, forløbet tid | Erstatter spinner-angst med ro: brugeren kan se, hvad der sker, og hvor langt det er. |
| Q7 | Baggrundskørsel + notifikation ved færdig lang opgave | Brugeren kan låse telefonen og lave andet; resultatet kommer til ham, ikke omvendt. |
| Q8 | Godkendelseskort i chatten med scope (én gang / opgave / altid / aldrig) | Beslutninger tages, hvor brugeren allerede er, med præcis rækkevidde — ingen indstillingsjagt. |
| Q9 | Synlig motor-pill (iPhone/PC/Cloud) + ægte målt tal | Brugeren kan stole på, hvor svaret kom fra, fordi visningen er målt, ikke pynt. |
| Q10 | Auto-eskalering med én linjes forklaring | "Skiftede til PC — opgaven kræver flere trin" bevarer tilliden, når den lokale model giver op. |
| Q11 | Kopiér-knap på hele svar + kopiér på hver kodeblok | Kode og tekst skal ud af chatten med ét tryk, ikke markering på en lille skærm. |
| Q12 | Diktering med redigér-før-send og dansk tegnsætning | Brugerens primære indtastning er tale; teksten skal kunne rettes, før den sendes. |
| Q13 | Kontekst-meter + automatisk komprimering med synligt resume | Lange samtaler dør ikke stille; brugeren ser resumeet og kan rette det, før noget glemmes. |
| Q14 | Hukommelses-linje under svar ("Brugte: …") + tryk for at rette/slette | Fejl i hukommelsen opdages i det øjeblik, de bruges — ikke måneder senere. |
| Q15 | Fejlbeskeder på almindeligt dansk med "Prøv igen"-knap | "Noget gik galt" uden handling er en blindgyde; hver fejl skal have en næste handling. |
| Q16 | Søgning i samtalen + spring til treff | Gamle beslutninger og tal skal kunne findes på sekunder i lange tråde. |

## Mellem prioritet

| # | Punkt | Begrundelse (én linje) |
|---|------|------|
| Q17 | Regenerér svar (og behold det gamle ved siden af) | Et dårligt svar skal kunne rulles om uden at omskrive spørgsmålet eller miste første forsøg. |
| Q18 | Foreslåede opfølgninger som 2-3 trykbare chips | Ét tryk erstatter en ny diktering — særligt værdifuldt ved hovedpine og korte svar. |
| Q19 | Fastgør besked (pin) øverst i samtalen | Mål, budget eller facit-listen bliver stående synlig i stedet for at rulle væk. |
| Q20 | Planlagt opgave direkte fra chatten ("hver fredag kl. …") | Brugeren siger det én gang i chatten; appen opretter og viser opgaven uden formularer. |
| Q21 | Genoptag afbrudt opgave efter app-luk/genstart | En dræbt app må ikke betyde en dræbt opgave; trinlisten overlever og fortsætter. |
| Q22 | Læs op (TTS) pr. svar med stop ved tryk | Lange svar kan høres i stedet for læses, når øjne/hoved har brug for pause. |
| Q23 | Oversæt svar med ét tryk (dansk ⇄ engelsk) | Engelske kilder og dansk bruger mødes ofte; oversættelse skal ikke kræve en ny besked. |
| Q24 | Markdown, der faktisk renderes: tabeller, lister, kode | Sammenligninger og planer er ulæselige som rå tekst på en telefonskærm. |
| Q25 | Kilder fold-ud under research-svar (titel, dato, link) | Brugeren kan verificere ét tal på 10 sekunder i stedet for at stole blindt. |
| Q26 | Billed-/filvedhæftning direkte fra composer (+, kamera, filer) | Skærmbilleder og dokumenter er halvdelen af reelle spørgsmål; vejen skal være ét tryk. |
| Q27 | "Kortere / mere detaljeret"-knapper under svar | Længde styres med tryk, ikke med en ny, præcis formuleret besked. |
| Q28 | Stemmesamtale med afbrydelse + live-transskript | Brugeren kan rette kurs midt i et svar og bagefter læse, hvad der blev sagt. |
| Q29 | Offline-kø: beskeder skrevet uden net sendes automatisk | Tog, kælder og dårlig dækning må ikke æde en dikteret besked. |
| Q30 | Samtale-resumé ved genåbning af gammel tråd ("Sidst: …") | Brugeren slipper for at genlæse 200 beskeder for at huske, hvor I slap. |
| Q31 | Eksport af samtale (Markdown/PDF) + del som snapshot | Resultater skal kunne forlade appen og deles præcis, som de så ud. |
| Q32 | Tommel op/ned på svar, gemt lokalt som signal | Ét tryk giver systemet noget at lære smag af, uden at brugeren skal forklare sig. |

## Lav prioritet

| # | Punkt | Begrundelse (én linje) |
|---|------|------|
| Q33 | Forgrening: prøv en anden retning fra en besked, behold begge | God til reelle vejvalg, men tung UI for en sjælden situation. |
| Q34 | Midlertidig chat (uden hukommelse) med tydelig markering | Nyttig til følsomme spørgsmål, men må aldrig være standard eller forveksles med normal chat. |
| Q35 | Indsats-kontrol: Hurtig / Normal / Grundig i model-chippen | De fleste skal aldrig røre den; den er til de få tunge opgaver. |
| Q36 | Lydsignal/haptik ved færdig opgave (kan slås fra) | Diskret bekræftelse, når telefonen ligger med skærmen nedad. |
| Q37 | "Spørg om dette" på markeret tekst i et svar | Præcise opfølgninger på ét afsnit uden at citere det manuelt. |
| Q38 | Genveje: `/research`, `/husk`, `/opgaver` i composer'en | Power-genvej for den, der lærer dem; må aldrig være den eneste vej. |
| Q39 | Reaktioner på enkelte trin i en opgave ("dette trin var forkert") | Fin feedback til systemet, men kræver moden trin-UI først. |
| Q40 | Flere udkast: AI'en viser 2 korte varianter ved kreative svar | Valg med tryk slår omskrivning med ord — når opgaven er kreativ. |
| Q41 | Samtale-mapper/projekter med egen hukommelsesgrænse | Holder emner adskilt på sigt, men er struktur, brugeren skal vedligeholde. |
| Q42 | Del ét enkelt svar (ikke hele samtalen) | Mindre privatlivslæk end samtale-deling, men stadig en sjælden handling. |

---

# 4. Begrænsninger — hvad en lokal telefonmodel realistisk ikke kan

Kilderne her er konkrete studier/projekter, ikke producentløfter. Tal gælder de nævnte opsætninger og må ikke generaliseres til "alle telefonmodeller" — men retningen er den samme overalt.

## De hårde grænser

1. **Kontekstvinduet er en hukommelsesbudget-grænse, ikke en indstilling.** I ét iPhone-projekt (Qwen 3.5 4B, MLX) fylder 4-bit vægte ~3 GB af en 8 GB-telefon, iOS lukker forgrundsapps omkring ~6,4 GB, og det realistiske lokale vindue blev cappet til 16.384 tokens af, hvad RAM var tilbage efter KV-cache m.m. [VERIFICERET — sekundær kilde, ét konkret projekt] https://mehran.dk/blog/orvena-iphone — Apples eget on-device fundament beskrives i en anden kilde med 4.096 tokens pr. session, delt mellem instruktioner, prompt, værktøjsdefinitioner og svar. [VERIFICERET — sekundær kilde] https://dev.to/tej_pandya_a973bc2256ba93/route-between-the-phones-model-and-the-cloud-in-about-40-lines-4hi
2. **Hvert værktøj stjæler kontekst og tid.** I et kontrolleret studie (Gemma 4 E2B på iPhone 15 Pro, 2.048 tokens vindue) kostede syv værktøjsdefinitioner alene ~6 sekunders ekstra opstart/læsning, og tid-til-første-token voksede lineært med promptstørrelsen. At erstatte syv værktøjer med ét generisk værktøj skar start-konteksten med 78 % uden at ændre, hvilke opgaver der lykkedes. [VERIFICERET — sekundær kilde, ét studie, 20 opgaver] https://jameskanyiri.com/articles/harness-engineering-for-on-device-agents
3. **Værktøjsvalg-kvaliteten falder hurtigt med antal og flertydighed.** Små modeller klarer ét værktøj med snævert schema godt og bliver markant dårligere, efterhånden som værktøjstallet vokser; samme kilde anbefaler en hård lokal grænse (fx maks. ~3 værktøjer lokalt) og validering med fallback til cloud. [VERIFICERET — sekundær kilde] https://dev.to/tej_pandya_a973bc2256ba93/route-between-the-phones-model-and-the-cloud-in-about-40-lines-4hi
4. **Den typiske fejl er at give op, ikke at løbe løbsk.** I on-device-studiet var den hyppigste fejl at stoppe efter første fejlslagne værktøjskald. En planlægnings-/todo-mekanisme hjalp mod tidligt stop — men brugte konteksten op på 5 af 12 flertrins-kørsler. [VERIFICERET — sekundær kilde, ét studie] https://jameskanyiri.com/articles/harness-engineering-for-on-device-agents
5. **Fakta, matematik og kode er svage punkter.** Små lokale modeller kender ikke nye begivenheder og opfinder svar i stedet; samme router-kilde fraråder (med henvisning til Apples vejledning) lokal model til matematik/kode og kræver, at fakta leveres af kode/værktøjer, ikke af modellens hukommelse. [VERIFICERET — sekundær kilde] https://dev.to/tej_pandya_a973bc2256ba93/route-between-the-phones-model-and-the-cloud-in-about-40-lines-4hi
6. **Varme og hastighed over tid.** Samme studie/kilder rapporterer termisk throttling på telefoner ved vedvarende kørsel (i ét benchmark ~40 % hastighedstab på iPhone efter få kørsler) og langsom prefill (~185 tok/s indlæsning i E2B-studiet). [VERIFICERET — sekundær kilde; ét benchmark, behandl tallet som eksempel, ikke garanti] https://jameskanyiri.com/articles/harness-engineering-for-on-device-agents
7. **Fejl kan være stille.** En lille model kan udsende et kald, der *ser* rigtigt ud, men intet gør (forkert format/udledning) — uden validering opdages det ikke. [VERIFICERET — sekundær kilde] https://dev.to/tej_pandya_a973bc2256ba93/route-between-the-phones-model-and-the-cloud-in-about-40-lines-4hi
8. **[USIKKERT / ALMEN VIDEN] Sprogdrift:** Små modeller kan glide over i kontekstens dominerende sprog (fx svare på dansk til et engelsk spørgsmål), medmindre sproget markeres pr. besked. Nævnt i Orvena-projektet som konkret oplevet problem med en konkret løsning (sprog-tag pr. besked). [VERIFICERET — sekundær kilde for netop det projekt] https://mehran.dk/blog/orvena-iphone

## Designmønstre, der ærligt kompenserer

| Begrænsning | Kompensation (ærlig, ikke kosmetik) |
|---|---|
| Lille kontekst | **Ekstern plan/todo i appen** (ikke i prompten): trinlisten bor i appens data, modellen ser kun aktuelt trin. Plus komprimering til et synligt, retbart resume (Q13). |
| Værktøjer æder kontekst | **Værktøjs-undersæt pr. tur:** modellen ser kun 1-3 relevante værktøjer, valgt af en billig router/regel — resten indlæses efter behov (samme idé som Anthropics tool search). |
| Svagt værktøjsvalg | **Strenge schemaer + validering + reparation:** ugyldigt kald afvises af appen, modellen får én kort fejl og prøver igen; fejler det igen, eskaleres til PC/cloud (Q10) i stedet for at gætte videre. |
| Giver op efter første fejl | **App-styret løkke med vedholdenhed:** appen (ikke modellen) ejer "prøv næste trin / spørg brugeren"-logikken, så ét fejlslagent kald aldrig afslutter opgaven lydløst. |
| Ingen fakta | **Fakta kommer altid fra værktøjer/kilder**, og svar, der bygger på dem, bærer henvisninger (Q25). Den lokale model formulerer — den er aldrig kilden. |
| Svag flertrins-ræsonnering | **Ærlig eskalering som standardvej:** korte, lokale svar lokalt; alt med afhængige trin rutes til PC/cloud fra start i stedet for at fejle langsomt lokalt. |
| Langsom prefill | **Stabil systemprompt + cache:** ingen tidsstempler/skiftende tekst i promptens start, så prefix-cache genbruges; vis streaming (Q1), så ventetid føles som fremdrift. |
| Varme/hastighed | **Korte lokale jobs, lange jobs væk fra telefonen:** baggrunds- og flertrinsarbejde hører til på PC/cloud; telefonen viser kun status (Q6/Q7). |
| Stille fejl | **Kvittering pr. handling:** hvert udført værktøjskald efterlader en synlig linje i aktivitetshistorikken ("Sendte mail til …", "Oprettede fil …"), så "gjort" kan tjekkes mod virkeligheden. |

**Bundlinje:** Den lokale model er en god *samtalepartner og formuleringmotor* og en upålidelig *beslutningstager og faktakilde*. Designet kompenserer ikke ved at love mere, men ved at flytte beslutninger, fakta og vedholdenhed ud i appen — og ved at gøre eskalering til PC/cloud til en synlig, normal del af chatten i stedet for en fejl.

---

## Kildeliste (brugt i denne rapport)

Officielle kilder åbnet direkte:
- OpenAI Help — Memory in ChatGPT: https://help.openai.com/en/articles/8590148-memory-in-chatgpt
- OpenAI Help — Deep research in ChatGPT: https://help.openai.com/en/articles/10500283-deep-research-in-chatgpt
- Anthropic Help — Use voice mode (Claude): https://support.claude.com/en/articles/11101966-use-voice-mode
- Anthropic Platform Docs — Tool use with Claude: https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview
- Google Gemini Help — Save info and reference past chats: https://support.google.com/gemini/answer/16413516?hl=en&co=GENIE.Platform%3DAndroid

Sekundære kilder (bygger ifølge dem selv på producentdokumentation / projekternes egen dokumentation):
- OpenAI release notes (modelvælger): https://help.openai.com/en/articles/6825453-chatgpt-release-notes
- Claude effort/thinking-guide: https://freakyjolly.com/claude-extended-thinking-effort/
- Claude memory-guide: https://thetidychat.com/blog/claude-memory
- Claude forgrening-guide: https://workbranch.ai/guides/claude-branch-conversation
- ChatGPT delingsguide: https://freakyjolly.com/share-chatgpt-chat/
- ChatGPT scheduled tasks-guide: https://workbranch.ai/guides/chatgpt-scheduled-tasks
- ChatGPT Voice-guide: https://aidigested.com/tutorials/how-to-use-chatgpt-voice-mode
- ChatGPT agent/Work-oversigt: https://promptlyfound.com/platforms/openai/chatgpt-agent
- Gemini Deep Research-guides: https://www.llms.blog/posts/how-to-use-gemini-deep-research · https://hestaren.com/articles/gemini-deep-research-for-business/
- Gemini Live-guide: https://www.lilachbullock.com/how-to-interrupt-mute-and-add-captions-in-gemini-live/
- Gemini modelvælger-oversigt: https://www.aiwhatsnew.online/blog/gemini-fast-vs-thinking-vs-pro/
- OpenAI function calling-oversigt: https://www.neurals.ca/tech/openai/function-calling/
- OpenBot (plugin-host-dokumentation): https://docs.openbot.build/plugins/
- OpenBot (regnull, GitHub README): https://github.com/regnull/openbot
- Muse-oversigter: https://agentcomparison.net/agents/muse/ · https://agentmsgr.com/blog/how-to-use-meta-muse/ · https://www.stork.ai/en/muse · https://www.graniteai.co/tools/getting-started-with-muse
- On-device studier/projekter: https://jameskanyiri.com/articles/harness-engineering-for-on-device-agents · https://mehran.dk/blog/orvena-iphone · https://dev.to/tej_pandya_a973bc2256ba93/route-between-the-phones-model-and-the-cloud-in-about-40-lines-4hi

## Hvad der bevidst IKKE er afgjort i denne fase

- Ingen valg af konkret router-regelsæt, værktøjsliste eller kontekstbudget for FadedAI — det er Fase 2-design, ikke research.
- OpenBot-afsnittet skal gen-verificeres mod det konkrete OpenBot-produkt, brugeren anvender, før noget mønster derfra bruges (navnet dækker flere projekter, se advarslen i afsnit 1).
- Muse-afsnittet bygger kun på sekundære kilder; Metas egne hjælpesider blev ikke åbnet direkte i denne research.
