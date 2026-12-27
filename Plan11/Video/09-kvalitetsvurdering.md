# 09 — Kvalitetsvurdering (0–100 pr. side, før/efter Runde 05)

Ærligt og konservativt: **ingen side er enhedstestet**, og "efter" bygger på
statisk kontrolleret kode fra V1/V2 — ikke på enhedskørsel. Skalaen vægter
funktion, ærlighed i tekster og design mod Dark-facit.

| Side/område | Før | Efter | Begrundelse |
|---|---|---|---|
| Videostudie-forside | 55 | 60 | Begrebsblandingen (kompilering vs. generering) består; ærligere tekster trækker op |
| iPhone-generering | 50 | 62 | Seed vist + færdig-notifikation er reelle fremskridt; stadig ingen genoptagelse og ingen frie indstillinger |
| PC-generering (studio-video) | 45 | 52 | Kamera-chips hjælper; ingen annullering og fremmed stilsystem (MuseStudio) består |
| Veo-cloud | 48 | 60 | Nu med i "Gemte videoer"; ellers uændret motorflade |
| Klip-editor (VideoEditorKit) | 62 | 62 | Uændret i runden — solid tidslinje, men ingen split/autosave/undertekst-overlay |
| "Ret i chat" (`GamingClipChat`) | 65 | 65 | Stærk dansk planlægning; uændret i runden |
| Montage (`GamingMontage`) | 45 | 45 | Ingen overgange — uændret kendt mangel |
| Gemte videoer | 40 | 58 | Veo med + favoritter + reel "Gem i Fotos" + ærlige tekster; stadig kun en del af de seks slutsteder samlet |
| "Projekter"-fanen | 20 | 20 | Stadig kun fortnite/finals-mapper — den mest vildledende side i området; kræver Codex-opgaven i 08 §7 |
| Undertekster | 25 | 35 | Teksten er nu ærlig (V0), men funktionen (overlay/redigering) findes stadig ikke |
| Widget / Live Activity | 50 | 50 | Hårdkodet gradient består |

**Samlet for Videostudiet: før 47 → efter 54.** Et reelt, men beskedent løft:
runden retter ærlighed og samling af resultater, ikke de strukturelle mangler
(annullering, storyboard, projektbibliotek, editor-dybde). De ligger hos Codex (08).

---

## Runde 05B-opdatering (2026-12-27)

Samme ærlighedsregel som ovenfor, skærpet: **alt fra 05B er implementeret +
statisk kontrolleret — intet er kompileret, enhedstestet eller testet på en
fysisk iPhone.** Ingen score nedenfor forudsætter enhedstest; hver score er
et loft under forudsætning af, at koordinatorens build bekræfter koden.
To kompileringspunkter kan først bekræftes ved build (se 11, pkt. d) — går
de ikke igennem, falder især Editor, Montage og Kø/status tilbage mod
Runde 05-niveau, indtil de er rettet.

Tabellen bevarer Runde 05-kolonnerne og tilføjer »Efter 05B«. Tre rækker
er nye i 05B (Lumi-studio, Storyboard, Kø/status), fordi Runde 05 ikke
scorede dem særskilt; deres »Efter 05« er derfor markeret som ikke
særskilt scoret i stedet for et opfundet tal.

| Side/område | Før 05 | Efter 05 | Efter 05B | Begrundelse for 05B-ændringen |
|---|---|---|---|---|
| Videostudie-forside | 55 | 60 | 63 (+3) | Kø/status-sektionen (se egen række) giver overblik direkte i `.jobs` uden at starte arbejde. Begrebsblandingen (kompilering vs. generering) består, og intet er bygget/testet — derfor kun et lille løft. |
| iPhone-generering | 50 | 62 | 64 (+2) | Seneste resultat kan nu fortsættes fra biblioteket (prompt forudfyldt), og status/resultat indgår i kø-sektionen via `PhoneVideoStudio.shared`. Seed-genkørsel mangler stadig (kræver motorparameter, 08 pkt. 11), og der er fortsat ingen frie indstillinger. |
| PC-generering (studio-video) | 45 | 52 | 55 (+3) | Fortsæt via læsbar kvittering (prompt) og statuspoll i kø-sektionen gør igangværende og færdige jobs synlige. **PC-annullering mangler stadig** (08 pkt. 1), og det fremmede stilsystem (MuseStudio) består — det holder scoren nede. |
| Veo-cloud | 48 | 60 | 66 (+6) | Fortsæt med job-prompt + job-model, duplikering som ægte jobkopi i `VeoCloudLibrary` og Veo-status (Venter/I gang) i kø-sektionen. Motorfladen er ellers uændret, og gamle Veo-filer uden job har ingen fortsæt-metadata. |
| Lumi-studio *(ny række)* | — | ikke særskilt scoret | 64 | Continue-kalder + »Forlæng videoen« + sessions-storyboard er reelle, hidtil manglende funktioner. Loftet sættes af: kun private jobs kan forlænges (ikke-private giver 404, 08 pkt. 8), vinduet er PC'ens 300 s, og storyboardet lever kun i sessionen (08 pkt. 7). |
| Storyboard *(ny række)* | — | ikke bygget | 55 | Der findes nu et storyboard: »Denne session« med klip i rækkefølge og live-miniaturer. Det er bevidst kun midtvejs: **kun i sessionen** (scratch slettes ved luk, jobs er in-memory med 300 s udløb, intet liste-endpoint), ingen omrokering og ingen sammenføjning af vilkårlige klip. |
| Klip-editor (VideoEditorKit) | 62 | 62 | 72 (+10) | Versionsliste med `savedAt`, vilkårlig gendannelse (`restoreRevision(at:)`, reversibel) og ægte kladde-autosave inkl. stemmekopi (`voice-draft.m4a`) fjerner rundens to editor-mangler (autosave + versionsdybde). Split og transskriptions-overlay mangler stadig (08 pkt. 2–3), pakke-kontraktændringen er en afhængighed, Codex skal kende (11, pkt. b), og `editor.$plan`-adgangen er ubekræftet før build (11, pkt. d). |
| "Ret i chat" (`GamingClipChat`) | 65 | 65 | 70 (+5) | Chat-plan-autosave (debounce-gemning + gendannelse ved åbning med synlig historiklinje) fjerner risikoen for at miste en plan ved luk. Musikvalget autosaves ikke (kræver identifikation af `GamingAudioMix`-valget, 08 pkt. 13) — derfor kun +5 og ikke mere. |
| Montage (`GamingMontage`) | 45 | 45 | 60 (+15) | Ægte crossfade er bygget: to spor, opacity-ramps på video og lyd-ramps på spillyd, D-regel med hårdt klip under 0,1 s, og »Ingen« som standard, så gammel adfærd er ordret bevaret. Rundens største enkeltløft. Holdes nede af: split mangler stadig, nul-varighedsvinduer + ekstra `setVolume` ved vinduesslut er en lyd-paritets-workaround, der skal bekræftes ved build/enhed (11, pkt. e), og den delte instans' kompileringspunkt er ubekræftet (11, pkt. d). |
| Gemte videoer / Projektbibliotek | 40 | 58 | 72 (+14) | Biblioteket er nu ægte: kilde-typede poster med kildemærke, GamingClips som 4. kilde, duplikering pr. type og Fortsæt, hvor metadata findes. Det er 05B's strukturelle hovedløft sammen med Projekter-rækken. Holdes nede af: Lumi-resultater indgår ikke (scratch, 08 pkt. 12), PC-resultater findes kun via kvittering for den aktuelle PC — ingen resultatliste (08 pkt. 9) — og gamle filer uden metadata kan ikke fortsættes. |
| "Projekter"-fanen | 20 | 20 | 52 (+32) | `.clips`-siden fodrer nu den udvidede, kilde-typede liste i `SavedVideoStage` i stedet for kun PC-mapper med »fortnite«/»finals« i navnet — den mest vildledende side er dermed ikke længere vildledende på samme måde. Scoren er bevidst langt under Gemte videoer-rækken: fanens historik/navn er uændret, PC-resultatliste og Lumi-kilde mangler stadig, og intet er verificeret på enhed. |
| Kø/status (`.jobs`) *(ny række)* | — | kun enkeltstående jobliste | 62 | Ny sektion læser seks delte kilder uden at starte arbejde: Phone (`shared`), Veo-jobs, `AssistantJobs`, PC-kvittering + poll, Lumi-poll og `GamingMontage.shared`. Ærligheden trækker op (Lumi vises uden procent, fordi backend ingen giver; PC vises kun med kvittering for aktuel target). Holdes nede af: ingen annullering nogen steder, WanGP kan ikke indgå (synkront kald uden jobbegreb, 08 pkt. 10), og montage-linjen afhænger af, at `GamingMontage.shared` flettes med (11, pkt. d). |
| Undertekster | 25 | 35 | 35 (0) | Uændret i 05B. Teksten er fortsat ærlig (V0), men overlay/redigering via lokal Whisper mangler stadig (08 pkt. 3). Ingen grund til at flytte scoren. |
| Widget / Live Activity | 50 | 50 | 50 (0) | Uændret i 05B. Hårdkodet gradient består (designoprensning, 08 pkt. 6). Ingen grund til at flytte scoren. |

**Samlet for Videostudiet: før Runde 05: 47 → efter Runde 05: 54 → efter
Runde 05B: 60–63 (punktestimat 61).**

Begrundelse for det samlede interval: 05B lukker i kode fire af Runde 05's
strukturelle mangler — projektbibliotek, sessions-storyboard,
Lumi-continue og editor-autosave — plus montage-crossfade og en samlet
kø/status. Det berettiger et løft i samme størrelsesorden som Runde 05's
eget (+7), regnet fra 54. Intervallet (ikke et enkelt skarpt tal) og
loftet ved 63 skyldes tre hårde begrænsninger, som ingen statisk kontrol
kan fjerne: (1) **ingen build, ingen enhedstest, ingen enhedskørsel** —
to navngivne kompileringspunkter er ubekræftede (11, pkt. d); (2)
**PC-annullering mangler stadig** — den eneste destruktive kontrol over
kørende jobs findes fortsat ikke; (3) **format-/opløsningsvalg mangler**
og storyboardet er **kun i sessionen**. En score over intervallet ville
forudsætte verificeret kørsel og hører til en runde, der har bygget og
testet på en fysisk iPhone.
