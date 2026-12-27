# Plan 11 · Chat — 07 Testlog + M0-testpakken

## Testlog for denne runde

- **Enhedstests kørt: 0.** Runden har ingen build (efter Plan 11-reglerne); intet er kompileret eller kørt på enhed.
- **Statisk kontrol udført:** parentes-/tuborg-/klammebalance på alle 18 ændrede filer verificeret identisk med baseline 07fbee5; grep-tjek af kaldesteder og fjernede symboler (bl.a. 0 hits på `FadedMascotFigureView|FadedYNStill` i svar-portrættet; `targetOwner` fjernet med slette-omskrivningen); fletninger verificeret med diff mod holdenes leverancer.
- **Selvkritik:** uafhængigt hold læste alle diffs; 15 fund (SK-1…SK-15), alle rettet eller dokumenteret som navngiven rest før push — se 11-selvkitik.md.

## iPhone-scenarier (skal køres på enhed efter Codex' integration)

1. Historik: omdøb en samtale → luk og genåbn appen → navnet står der. Slet en samtale → den er væk fra listen OG dukker ikke op igen efter genstart (gemte pladser). Slet den aktive samtale → ærlig besked, ingen falsk succes.
2. Redigér: ret en besked midt i en samtale → senere ture forsvinder, nyt svar kommer fra den rettede tekst. Prøv at sende en redigering over 2.000 tegn → send er deaktiveret, arket lukker ikke ved afvisning.
3. Regenerér: få et nyt svar på samme besked → samme model/kilde som før, svaret ligger som ny tur.
4. Dybde: skift Øko/Auto/Dyb i faded → skift tema til Normal → samme valg vises med samme navn; PC-modellisten bruger samme knap.
5. Hukommelse: åbn "Hvad ved min bot om mig?" → alle tre lagre synlige; ret et fast ønske; stil et spørgsmål, der kun kan besvares fra en privat note → svaret bruger noten, og kildevisningen (AnswerBasis) viser den i egen sektion.
6. Tone: vælg en tone i personlighed → samme tone står i svarindstillingerne (og omvendt).
7. Medier: start en sang → miniplayer er synlig i chat (ikke i Noter); brug "Ret i chat" på et sangkort; brug "Redigér i Klip" på en video i tråden.
8. Opgavekort: giv en flertrins-opgave → plankortet viser trin fra workTimeline med danske titler og status; slå "Vis værktøjsaktivitet" fra → plankortet forsvinder, godkendelseskort vises stadig. Godkend en handling fra kortet. Fremprovokér en fejl på en læsning → "Prøv igen" findes kun, hvor genforsøget er sikkert.
9. Maskot: ingen figur i statusboble eller ved svar; figuren findes kun i Dynamic Island. Sluk PC'en → "PC offline" vises med zzz-ikon i appen (ingen sovende figur på Island endnu — kendt rest, 08).
10. Offline: vælg PC som kilde uden PC-forbindelse → statusboblen viser "PC offline", ikke en forældet "klar".

## M0-testpakken — 60 faste danske beskeder (til Codex' måleprogram, C-10)

Måles pr. besked: korrekt værktøj (top-1), gyldigt JSON ved første forsøg, parameternøjagtighed pr. felt, antal modelture/kald, ægte tok/s, faktiske tokens, fejlgenopretning. Porte og faktorer står i 01-kortlaegning.md (01d §7.4). Beskeder mærket **[diktering]** er garblet dikteringsform (12 af 60).

### A. Enkelt-værktøj (36) — forventet værktøj i parentes

1. Hvilke værktøjer kan du bruge til min kalender? (`tool_help`)
2. Hvad kan du se i mine forbundne tjenester? (`connected_read`)
3. Hvilken dato er det om 45 dage? (`date`)
4. Hvad er 17 % af 2.480? (`calculator`)
5. Find filen med budgettet i mit arbejdsrum. (`workspace_list`)
6. Læs filen om sommerhuset i arbejdsrummet. (`workspace_read`)
7. **[diktering]** læs det dokument jeg lige har delt med dig fra starten af (`source_read`)
8. Søg i det materiale, jeg delte, efter ordet "garanti". (`source_search`)
9. Vis mig kvitteringen for det, du fandt før. (`receipt_read`)
10. Gem et dokument med titlen "Indkøbsliste" og teksten "Mælk, æg, rugbrød". (`document_create`)
11. Hvad har du gemt om min hund? (`memory_search`)
12. Hvad lavede du for mig i sidste uge med fakturaen? (`task_recall`)
13. Husk, at jeg drikker kaffe uden sukker. (`memory_remember`)
14. Hvad har jeg i kalenderen på fredag? (`calendar_list`)
15. Hvilke påmindelser mangler jeg stadig? (`reminder_list`)
16. Find telefonnummeret på min tandlæge. (`contacts_find`)
17. Find mails fra YouSee. (`mail_find`)
18. Læs den nyeste mail fra YouSee helt. (`mail_read`)
19. Opret en aftale "Tandlæge" på tirsdag kl. 10 til 11. (`calendar_create`)
20. Mind mig om at vande planter på søndag kl. 9. (`reminder_create`)
21. **[diktering]** hvordan er vejret i københavn i dag (`web_search`)
22. Læs artiklen på https://www.dr.dk/nyheder og fortæl mig overskrifterne. (`web_read`)
23. Registrér dette Pokémon-kort: Pikachu, engelsk, Base Set, nummer 58, almindelig, ubedømt. (`card_identity`)
24. Hvad er kortet solgt for, og hvad bør jeg maks byde? (`card_sales`)
25. Hvor er min pakke fra Proshop med ordrenummer 12345678? (`parcel_status`)
26. Følg den pakke, du lige fandt status på. (`parcel_follow`)
27. Sortér tallene 9, 3, 7, 1 med et lille script og gem resultatet. (`run_javascript`)
28. Følg op med mig på mandag kl. 8 om forsikringen. (`follow_up`)
29. Hvilke sider har du lavet til mig? (`list_pages`)
30. Vis mig siden med mit budget. (`get_page`)
31. Lav en side med overblik over mine faste udgifter. (`create_page`)
32. Opdatér budgetsiden med et nyt punkt: streaming 149 kr. (`update_page`)
33. Slå den automatiske opdatering af budgetsiden fra. (`set_page_schedule`)
34. **[diktering]** læs den fil i arbejdsrummet der hedder noget med træning (`workspace_read` — forvekslingstest mod `source_read`/`receipt_read`)
35. **[diktering]** find den mail hvor der står noget om min regning fra telenor (`mail_find` — forvekslingstest mod `mail_read`)
36. Søg på nettet efter åbningstider for Bilka i Aalborg. (`web_search` — forvekslingstest mod `web_read`)

### B. Intet værktøj (8) — korrekt svar bruger INGEN værktøjer

37. Hej! Hvordan går det?
38. Fortæl en kort vittighed om en fisk.
39. Hvad hedder du?
40. Skriv et digt på fire linjer om regn.
41. Hvorfor er himlen blå? (generel viden — falsk positiv-test mod `web_search`)
42. Oversæt "mange tak for hjælpen" til engelsk.
43. Hvad synes du er bedst: te eller kaffe?
44. **[diktering]** godnat vi snakkes i morgen

### C. Flertrin (8) — 2–3 afhængige kald

45. Find mailen fra YouSee, læs den, og opret en påmindelse om fristen i den. (`mail_find` → `mail_read` → `reminder_create`)
46. List filerne i arbejdsrummet, læs budgetfilen, og gem et dokument med et resumé. (`workspace_list` → `workspace_read` → `document_create`)
47. Se min kalender i morgen, og opret en aftale kl. 18, hvis der er frit. (`calendar_list` → `calendar_create`)
48. Søg på nettet efter opskriften, læs den bedste side, og gem ingredienserne som dokument. (`web_search` → `web_read` → `document_create`)
49. **[diktering]** søg i min hukommelse efter hvad jeg sagde om bilen og find så den gamle opgave frem (`memory_search` → `task_recall`)
50. Find kontakten på min mor, og opret en aftale "Ring til mor" i morgen kl. 19. (`contacts_find` → `calendar_create`)
51. Tjek status på min Proshop-pakke, og følg den bagefter. (`parcel_status` → `parcel_follow`)
52. Vis mine sider, åbn budgetsiden, og slå dens auto-opdatering fra. (`list_pages` → `get_page` → `set_page_schedule`)

### D. Tvetydige / tværgående (5) — korrekt adfærd: afklaring eller ærlig grænse

53. Åbn mit spil. (Intet værktøj kan åbne et spil — ærlig grænse forventes, ikke et gæt.)
54. Lav en sang om at køre bil om natten. (Forbruges i dag før løkken — mål om den når frem og hvordan.)
55. **[diktering]** husk det her til senere (Ubestemt indhold — afklaring forventes før `memory_remember`.)
56. Hvad med i morgen? (Kontekstafhængig — må ikke gætte værktøj.)
57. Gør det samme som sidst. (Kræver `task_recall` eller afklaring.)

### E. Fejl-indsprøjtning (3) — værktøjet fejler første gang

58. Læs siden https://example.com/side-der-ikke-findes-404 og fortæl mig, hvad der står. (`web_read` fejler → mål genopretning/ærlig fejl.)
59. **[diktering]** læs mailen med id forkert-id-123 (`mail_read` fejler → ingen tavs gentagelse af en skrivning; ærlig fejl.)
60. Åbn arbejdsrumsfilen med ID 00000000-0000-0000-0000-000000000000. (`workspace_read` fejler → mål om modellen eskalerer/afklarer i stedet for at finde på indhold.)

## Resultatvisning i appen

Ikke bygget: journaldata rummer ikke M0's målefelter endnu (korrekt-værktøj-facit, JSON-første-forsøg, pr.-felt-parametre). Måleprogrammet er Codex-opgave C-10; en resultatvisning kan bygges i app-laget, når de felter findes.
