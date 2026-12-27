# 10 · QoL og research — hvad runden lukkede, og hvad der står åbent

**Grundlag:** Fase 1's `06-research-og-qol.md` (research på projekternes
egne sider + 38 QoL-punkter + 8 ambitiøse idéer A1–A8). Denne fil er
regnskabet: hvilke punkter fase 2 lukkede, og hvilke der bevidst eller
nødvendigvis står åbne. **Lukket** = implementeret og statisk
kontrolleret i fase 2 — ikke funktionstestet.

## Research-konklusioner, runden byggede på

- **Ingen ny motor var nødvendig:** Delta/DeltaCore var allerede
  integreret og pinnet (`8d768919`); gevinsten lå i at eksponere
  DeltaCore-funktioner, FadedAI ikke brugte. Runden fulgte det:
  `rate` og cheats er eksponeret; ingen nye afhængigheder tilføjet.
- **Licensbilledet er uændret** (Delta AGPLv3, kernernes egne vilkår,
  personlig brug) — kort gentaget i `06-kompatibilitetsmatrix.md`.
  Lukket distribution kræver fortsat licensrådgivning først.
- **JIT er fortsat et bevidst, dokumenteret fravalg:** nuværende systemer
  (≤ DS) kører på fortolker; intet i runden bygger på JIT-omveje.
- **RetroAchievements (rcheevos, MIT)** er fortsat den grønne byggesten
  på papiret, men integrationen står og falder med verificeret
  RAM-adgang i de pinnede kerner — ubekræftet, derfor separat beslutning
  (se A1 nedenfor og `08` pkt. 3).

## QoL-regnskab (fase 1's 38 punkter)

### Lukket af runden (8 nummererede punkter, ét af dem delvist)

| QoL | Punkt | Sådan lukket |
|---|---|---|
| 1 | Fast forward med valg af hastighed | **Lukket og udvidet:** hastighedsmenu 0,5×/1×/1,5×/2×/3× via `emulatorCore.rate` — 0,5× dækker også slow-motion-punkt 5's behov i menuform |
| 2 | Cheat codes-UI pr. spil | **Lukket:** tilføj/slet/slå til i detaljen, live til/fra i spilmenuen, typer verificeret pr. kerne |
| 6 | Flere navngivne save-slots med screenshot og dato | **Lukket:** `slots.json`-pladser med miniaturekvittering og dato, opret i menuen, administrér i detaljen |
| 7 | Lås en save state mod overskrivning | **Lukket med forbehold:** lås håndhæves i spilmenuen; i detaljen/lageret er den vejledende (dokumenteret valg, `11` (c)) |
| 8 | Roterende auto-backups (seneste 3) | **Lukket:** rotation før overskrivning af plads/checkpoint; gendannelse kan selv fortrydes |
| 9 | Quick Save/Quick Load | **Delvist lukket:** hurtig gem/indlæs findes nu som navngivne pladser i menuen — men **ikke** bundet til en controller-knap, som punktet lød. Markeres ærligt som delvist |
| 21 | Skærmbillede-knap til Fotos/klipbibliotek | **Lukket (Fotos-delen):** "Gem skærmbillede i Fotos" med addOnly-mønsteret. Gem direkte i klipbiblioteket er ikke bygget |
| 33 | Spilletid pr. spil og i alt | **Lukket (måling + visning):** pr. spil på kort/detalje og samlet på indstillingssiden. "Din arkade-uge"-opsummering på forsiden er ikke bygget |
| — | Indstillingsside (fase 1-planens pkt. 1, ikke et nummereret QoL-punkt) | **Lukket:** profiler, biblioteksinfo, favorit-toggle, licenser samlet |

### Åbne (30 punkter) — med kort grund

**Spiloplevelse/motor:** 3 hold button (intet verificeret API) ·
4 rewind (prototype/Codex) · 5 slow-motion som selvstændigt punkt
(delvist dækket af 0,5×, ikke lukket som eget punkt) ·
10 eksport/import af ét spils saves som fil.

**Controller:** 11 fuld per-knap-remapping (kun A/B findes) ·
12 controller-testskærm · 13 system-remapping-visning/glyffer ·
14 controller-batteri + auto-pause ved frakobling · 15 rumble/haptik ·
16 spiller 2 · 17 tastaturstyring.

**Skærm og lyd:** 18 billedfiltre pr. konsol (egne Metal-shaders) ·
19 skærmtilstande/DS-layout · 20 GBA-farvekorrektion · 22 lydvalg i menuen.

**Bibliotek og import:** 23 sorteringer + listevisning ·
24 egne samlinger/lister · 25 egen vurdering/note · 26 omdøb visningsnavn ·
27 ZIP med flere spil (vælger i stedet for fejl) · 28 deleark/træk-og-slip-
import · 29 download-kø i browseren · 30 spilhelbred-tjek ·
31 BIOS/firmware-status på detaljen (afhænger af Codex' DS-afklaring) ·
32 7z-vurdering.

**Statistik, genveje, tilgængelighed:** 34 Arkade-widget/App Shortcut ·
35 touch-knap-editor · 36 ydelsesoverlay/lavstrømstilstand ·
37 børne-/gæstelås med Face ID · 38 samlet VoiceOver-oplæsning på kort.

Ingen af de åbne punkter er påbegyndt i koden; der er ingen halve
implementeringer af dem i leveringen.

## De ambitiøse idéer (A1–A8) — status

| Idé | Status efter Fase 2 |
|---|---|
| A1 RetroAchievements, softcore-først | **Åben — separat beslutning.** Afhænger af verificeret RAM-adgang i de pinnede kerner (Codex, `08` pkt. 3). Ikke påbegyndt |
| A2 Young YN som medspiller (screenshot → hjælp) | **Lukket i lokal-model-udgave:** "Spørg Young YN" i spilmenuen (pause → snapshot → lokal vision/tekst-model, spoilerfri, 3 hint-niveauer). OCR af spiltekst er ikke en separat bygget del — modellen svarer ud fra billedet/konteksten som dokumenteret i `05` pkt. 8b |
| A3 Automatiske højdepunkter (lydtoppe/billedændringer) | **Åben — prototype/Codex.** Løbende detektion under spil er ikke bygget; den manuelle 15-sek.-knap er urørt |
| A4 Tidslinje-rewind (ringbuffer) | **Åben — prototype.** GB/GBA først, jf. `08` pkt. 9. Ikke påbegyndt |
| A5 Eget omslag fra Billedstudiet (FADED-omslag) | **Åben — blokeret af navigation.** Ingen tvær-vej Arkade → Billedstudiet uden `HomeView`-ændring (Codex, `08` pkt. 7). Ingen falsk knap sat ind |
| A6 Saves på tværs af iPhone/PC via egen bro | **Åben.** Ikke påbegyndt; kræver konfliktregler og sletteflow |
| A7 Lokal 2-player stafet-tilstand | **Åben.** Ikke påbegyndt |
| A8 PS1-forundersøgelse som spike | **Åben.** Ikke påbegyndt; licens (AGPL-arv + PCSX-vilkår) og ydelse skal undersøges isoleret, før nogen beslutter et nyt system |

## AI-idéerne fra fase 1 (`05-ai-i-arkaden.md`) — kort regnskab

- **Idé 1 (assistent i Arkaden):** bygget som assistentark på lokal model.
  Hovedchat-udgaven kræver Codex-værktøj (`08` pkt. 4).
- **Idé 2 + 9 (hjælp ved fastkørsel / Spørg Young YN):** bygget i
  pause-snapshot-udgaven med hint-niveauer. Walkthrough-viden via
  web/backend er ikke en del af den — svarene er kun så gode som den
  lokale models viden + billedet.
- **Idé 5 (anbefalinger over egne spil):** bygget i assistentarket;
  id'er valideres mod biblioteket.
- **Idé 6 (dansk søgning):** bygget for konsol/favorit/titelord.
  Genre-delen kan ikke lukkes uden metadata (idé 3, Codex pkt. 5).
- **Idé 3 (automatisk genre/serie), 4 (importgenkendelse — småforbedring),
  7 (løbende highlight-detektion), 8 (sang-job fra klip):** åbne; 7 og
  8 kræver Codex/backend, 3 kræver ekstern database.
