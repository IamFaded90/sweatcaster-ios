# 02 · Designanalyse side for side (før Runde 04)

**Udgangspunkt:** Den godkendte FadedAI Dark-stil (blå→lilla glas, cyan, store billedflader) er facit. Analysen vurderer hver flade mod den og mod hovedpine-hensynene fra research-notatet: få ord, store trykflader (min. 44 pt), én primær handling pr. skærm, rolig ventetid.

**Maskot-regel (brugerrettelse):** Statusbadgen bruger altid brugerens egen valgte maskot fra det eksisterende maskotsystem — Young YN (varm brun hud, camo-bøllehat) eller en af de tre godkendte maskotter (twists-mand, hestehale-dame, space-buns-dame) — aldrig en ny eller tilfældig figur. Reglen gælder både den byggede app (badgen drives af det eksisterende maskotsystem) og alle designskitser; se 04 for de gældende skitser og de forkastede.

| Side | Før: hvad brugeren mødte | Designproblem |
|---|---|---|
| Billeder-fanen / forside | Komponisten øverst; handlinger spredt i menuer og kort længere nede | Ingen visuel indgang: man skal læse sig frem til "hvad kan jeg her". Ingen store fliser, ingen Seneste-række |
| Komponist / generering | Promptfelt + rutemenu + referencevælger; stilvalg som 3 små chips | Fungerer, men uden hjælp til at formulere en beskrivelse; ingen bygger/struktur |
| Stilvælger | Kun 3 stile (Foto, Akvarel, Tegning) som chips med board-fotos i Faded-tema | Alt for få stile ift. motorernes formåen; ingen egne stile |
| Galleri | Gitter + 4 filtre + tag-menu | Ingen søgning eller sortering; billeder er svære at genfinde, jo større biblioteket bliver |
| Fremviser | Stryg mellem billeder, ellers intet | Ingen Del/Favorit/Info ved hånden — metadata findes i sidecar, men kan ikke ses eller ændres herfra |
| Modeller / download | `StudioImageDownloadsView` + spredte lister fem steder | Ingen samlet oversigt; samme model optræder med forskellige navne/status forskellige steder |
| Modelregister | Findes ikke | Brugeren kan ikke se alle modeller, deres placering og ærlige status ét sted |
| Lumi-billeder | Forhåndsvisning i Lumi; slettes ved luk | Billeder "forsvinder" — designet signalerer ikke, at de er midlertidige, og giver ingen vej til galleriet |
| AgentImageWorkbench | Prompt + referencer, resultat til chat | Ingen negativ prompt; resultater uden metadata bliver andenrangs galleri-borgere |
| Privat studie | Låst, hukommelses-kun, auto-ryd | Designmæssigt det stærkeste område; tekster om PC-ruten og arkivet er dog for svage ift. R1/R2 |
| Chat-billedflow | Billede i chatten | Ingen metadata, ingen vej til galleri-handlinger; uden for rundens kode, men med i vurderingen (09) |

**Tværgående:** Ærlighed er et designproblem, ikke kun tekst: "Opgrader til 4K" (interpolation), PC-metadata stemplet "Stable Diffusion 1.5" og FLUX.3-navnesammenfaldet er alle steder, hvor UI'et lovede eller påstod noget, koden ikke holdt.
