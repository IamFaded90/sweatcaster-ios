# 10 · QoL og research — 58 punkter

Status: **I** = implementeret i runden · **D** = dokumenteret (kortlægning/08/09) · **F** = forslag, ikke bygget.
Punkt 1–30 er research-notatets (`~/workspace/fadedai-billedstudie-research-2026-12-26.md`); 31–58 er rundens egne fra kortlægning og implementering.

## Research-notatets 30
| # | Punkt | Status |
|---|---|---|
| 1 | Udkast først (lav opløsning/få trin) → "Gør skarp" bagefter | F |
| 2 | Stop-knap der altid virker; delvist resultat beholdes | F (stop findes; delvist resultat ikke dokumenteret) |
| 3 | Termisk pause med automatisk genoptagelse | F (varme-afbrydelse findes; auto-genoptagelse ikke) |
| 4 | Batteri-budget pr. session | F |
| 5 | Model-download kun på Wi-Fi + strøm, størrelse før start | D |
| 6 | Cache af sidste model i hukommelsen i sessionen | F |
| 7 | Tryk-på-motiv-redigering via Vision i stedet for kun pensel | F |
| 8 | "Fjern baggrund" og "Ny baggrund" som store knapper | **I** (fjern baggrund: forside + galleri; ny baggrund: F) |
| 9 | Tre faste ændringsknapper under hvert billede | F (fremviser fik Del/Favorit/Info i stedet) |
| 10 | Skyder med ord: Ændring Lidt/Mellem/Meget | F (referencetilstande findes på SD-vejen) |
| 11 | Format som tre store ikoner: Firkant/Høj/Bred | F + D (08, pkt. 2) |
| 12 | Stemme-prompt med ét tryk, tekst vises før afsendelse | F |
| 13 | "Samme, men …"-knap: samme billede, ét ændringsfelt | D (delvist dækket af "Viderebyg på billede") |
| 14 | Historik som billedstrimmel, ikke liste | **I** (Seneste-række på forsiden) |
| 15 | Fortryd på tværs af alt i 10 sekunder | F |
| 16 | Fire variationer som standard i 2×2-gitter | **I** delvist (flisen "Skab variationer" sætter antal = 4; gitter-visning uændret) |
| 17 | Før/efter med hold-tryk overalt | D (findes i 3 implementeringer; ikke samlet) |
| 18 | Favorit = ét tryk; resten slettes automatisk efter 30 dage | **I** delvist (favorit nu også i fremviseren; auto-slet: F) |
| 19 | "Prøv igen med samme" vs. "nyt tilfælde (seed)" som to knapper | F |
| 20 | Altid én kort statussætning + fremdriftsbar under generering | D (faser findes; reel % mangler — 08, pkt. 7) |
| 21 | Ingen blink/pulsering under ventetid — rolig bar | D |
| 22 | Dæmpet tilstand: store trykflader min. 44 pt i studiet | **I** delvist (nye flader er bygget med min. 44 pt) |
| 23 | Én primær knap pr. skærm | D |
| 24 | Fejlbeskeder på maks. én linje + én handlingsknap | F |
| 25 | Lyde/haptik fra som standard; blødt tryk ved "færdig" | F |
| 26 | Auto-gem alt; genåbn samme sted inkl. kø | D (delvist eksisterende) |
| 27 | Én-knaps auto-forbedring via Core Image `autoAdjustmentFilters` | F |
| 28 | Filterstrimmel med live miniaturer af brugerens eget billede | F |
| 29 | Opskalér ×2/×4 med Real-ESRGAN Core ML som valgfri download | F + D (08, pkt. 3) |
| 30 | Beskær med færdige mål (profil, story 9:16, A4) | F |

## Rundens egne (31–58)
| # | Punkt | Status |
|---|---|---|
| 31 | Samlet modelregister "Alle billedmodeller" på tværs af iPhone/PC/cloud | **I** (C) |
| 32 | Ærlig PC-modeltekst i metadata ("PC · generisk" i stedet for falsk SD 1.5-stempel) | **I** (A) |
| 33 | Færdig-notifikation for billedjobs — kun ikke-privat | **I** (A) |
| 34 | Stilkatalog udvidet 3 → 19 stile, gamle navne bevaret som alias | **I** (A) |
| 35 | Egne stile: gem/slet egne prompt-tilføjelser i vælgeren | **I** (A) |
| 36 | Beskrivelsesbygger med synlig, redigerbar prompt (ingen skjult magi) | **I** (A) |
| 37 | Referencebillede fra appen Filer, ikke kun Fotos | **I** (A) |
| 38 | Fremviser-handlinger: Del / Favorit / Info på samme sidecar som galleriet | **I** (A) |
| 39 | Galleri: tekstsøgning i prompt/tags/model | **I** (B) |
| 40 | Galleri: sortering Nyeste/Ældste/Model | **I** (B) |
| 41 | Galleri: mest brugte tags som "Samlinger"-chips | **I** (B) |
| 42 | Fjern baggrund direkte i galleriet (nyt billede, original urørt) | **I** (B) |
| 43 | Ærlig 4K-tekst: "Forstør til 4K — interpolation, ikke AI" | **I** (B + rettelse `c335f95`) |
| 44 | Lumi-billeder kan gemmes i galleriet med metadata | **I** (B) |
| 45 | Værkstedsbilleder får sidecar-metadata (prompt/negativ/seed/model) | **I** (B) |
| 46 | Negativ prompt i værkstedet med ærlig PC-begrænsningstekst | **I** (B) |
| 47 | FLUX.3-navne adskilt: "· Cloud (NVIDIA)" vs. "· PC" | **I** (C) |
| 48 | RealVisXL-status vises ærligt som ubekræftet | **I** (C) |
| 49 | PC-FLUX-advarsel om negativ prompt i registeret | **I** (C) |
| 50 | Chatbilledflow skal have samme sidecar-metadata | D (08, pkt. 1) |
| 51 | Versionshistorik for afledte billeder | D (08, pkt. 4) |
| 52 | Ægte mapper i datamodellen (ikke kun tags) | D (08, pkt. 5) |
| 53 | Maskot-billedtilstand + Live Activity for billedjobs | D (08, pkt. 6) |
| 54 | Målt hastighed pr. model i produktionskode | D (08, pkt. 12) |
| 55 | Fælles slette-koordinering mellem chat og galleri | D (08, pkt. 13) |
| 56 | Privatliv: garanteret PC-oprydning (R1), krypteret arkiv (R2), passcode-fallback (R3) | D (08, pkt. 9–11; 11) |
| 57 | Ægte samme-motiv-stilminiaturer som assets | D (08, pkt. 14; 12, S2) |
| 58 | Saml de 3 før/efter-implementeringer til én | D (01; ikke tildelt endnu) |
