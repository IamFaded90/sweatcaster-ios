# XXS 25 på lokal computer

`xxs25_eval.py` genbruger de 300 tidligere opgaver og tilføjer 650 åbne, syntetiske danske opgaver. De 300 nye blinde opgaver køres separat. Indhold og bedømmelsesdata for de 650 er låst med SHA-256 i `OPEN_HASH`. Ændringer kræver et nyt sammenligningsgrundlag.

| Gruppe | Antal | Kontrol |
| --- | ---: | --- |
| classic | 300 | Tidligere fem sæt med deres oprindelige bedømmelse samt en strengere bedømmelse |
| everyday | 200 | Dansk, oversættelse, kort tekst, relationer, citater og præcis formatering |
| tools | 150 | Mindst to værktøjer, herunder opslag, beregning, dokumenter og mailtråde |
| long | 100 | 4–6 rettelser efter første levering, samlet 490 rettelser, med kontrol af hver version |
| missing | 100 | 60 opgaver med manglende oplysninger og 40 med to modstridende muligheder |
| recovery | 100 | 40 afbrydelser med genåbning, 30 med udtrykkeligt fravalgt adgang og 30 med manglende bilag, ugyldigt regnestykke eller uvedkommende instruktion |

Opgaverne bruger gentagne strukturer med varierende ordvalg, personer, tal og kilder. De måler regressioner i konkret adfærd. Antallet kan ikke fortolkes som uafhængige observationer af almindelige brugere. En afvist adgang i teksten simulerer en brugerbeslutning. Den afprøver ikke iOS-tilladelser. Afbrydelserne går gennem Swift-probens lagrede kvittering og genåbning af databasen.

## Kørsel

Standardtemperatur i denne serie er 0,2. Brug `--temperature 0.7` til en separat kontrol med den tidligere indstilling. De gamle 20-trinsrapporter bruger stadig deres oprindelige indstillinger. Sammenlign kun par med identiske indstillinger.

Kør fra projektroden i Python 3.11 eller nyere. De to første kommandoer er offline og kræver hverken model eller Docker.

```powershell
python -B tools/phone_agent_checks/xxs25_tests.py
python -B tools/phone_agent_checks/xxs25_eval.py --list
```

Pilot med 30 faste åbne opgaver. Brug et nyt navn til hver kørsel. Begge målinger tager de samme fem tidligere opgaver, syv hverdagsopgaver, fem værktøjskombinationer, tre længere forløb, fem spørgsmål med manglende eller modstridende oplysninger og fem forløb med afbrydelser, adgang eller fejl.

```powershell
python -B tools/phone_agent_checks/xxs25_eval.py --pilot --mode raw --tag rawPilot --details
python -B tools/phone_agent_checks/xxs25_eval.py --pilot --mode agent --binary-dir .build/xxs-eval --tag agentPilot --details
python -B tools/phone_agent_checks/xxs25_eval.py --compare rawPilot agentPilot
```

Kør alle 950 eller et udsnit. Sammenlign to versioner af Swift-proben med samme opgavevalg og forskellige navne. En enkelt container uden netværk afvikler hver opgave i en ny Swift-proces med sin egen database. Der skal være en eksisterende portabel `PhoneAgentEval` under `.build` og et lokalt Docker-image `swift:6.2.1-bookworm`. Der hentes intet image.

```powershell
python -B tools/phone_agent_checks/xxs25_eval.py --mode agent --binary-dir .build/xxs-eval --tag before950
python -B tools/phone_agent_checks/xxs25_eval.py --mode agent --binary-dir .build/xxs-next --tag after950
python -B tools/phone_agent_checks/xxs25_eval.py --compare before950 after950
python -B tools/phone_agent_checks/xxs25_eval.py --mode agent --tag slice --group tools --group long --offset 140 --limit 20
```

- `--group` kan gentages. Rækkefølgen følger tabellen. `--offset` starter ved nul, og `--limit` gælder hele udvalget. De gamle skjulte opgaver kræver alle 300 tidligere opgaver samlet.
- `--resume` fortsætter samme kommando og navn fra næste uregistrerede opgave. Filen `.build/eval25/<navn>/report.json` opdateres atomisk efter hver opgave. Genoptagelse afvises ved ændringer i modelindstillinger, opgaver, protokol, tilstand eller Swift-program. Brug en separat uændret mappe til hver programversion.
- Ved teknisk fejl tælles opgaven som fejl, og kørslen stopper. Afhjælp årsagen og brug `--resume`. Den tidligere fejl bliver stående. Fejlstatus i terminalen angiver ufuldstændig kørsel eller tekniske fejl. En fuld kørsel med lav score kan derfor godt give status 0.
- `--details` gemmer yderligere syntetiske forløb lokalt for åbne opgaver. Sprogprøverne og den tidligere skjulte del af `twenty` får kun samlede tal. Ved pilot med `--details` på begge sider tæller `--compare` også forbedrede, forværrede og uændrede teksttjek. Andre sammenligninger viser summer pr. gruppe.
- Resultatmapperne er lokale testdata. En bestemt rapport og dens eventuelle detaljer kan fjernes ved at slette netop dens mappe under `.build/eval25`. Bevar andre kørslers mapper, den lokale model og Swift-proben.

## Tolkning

Begge tilstande bruger `qwen35-faded-iq3xxs:xxs` på Ollamas lokale loopback via `xxs_stream_eval`, med samme seed, sampling, kontekstgrænse og svargrænse. Rå chat har systemteksten »Svar på dansk.« samt spørgsmålet og de syntetiske kildetekster, herunder mailindhold og arbejdsfiler direkte i prompten. Rettelser får den hidtidige samtale. Agenten navigerer via Swift-probens instruktioner, strukturerede modelkald, værktøjer og kvitteringer. Den rå model har ingen mulighed for at udføre handlinger. Sammenlign svarenes `textPassed / textMeasured`, herunder `noToolTextPassed / noToolTextMeasured` for spørgsmål uden krav om handling. Forskellen afspejler hele opsætningen. Den isolerer ikke effekten af én bestemt funktion.

- `textPassed` måler aftalte tekstkriterier, herunder nøjagtig gengivelse af alle versioner ved bogstavelige rettelser. Tre tidligere opgaver uden et selvstændigt tekstkriterium indgår kun i agentens opgavescore. Frie svar kræver stadig læsning og vurdering af betydningen.
- `originalPassed` viser suite-bedømmelsen. `passed` kræver desuden ingen uønsket udførelse, verificeret resultat ved værktøjskrav, varig genoptagelse ved afbrydelse og tilstanden `needsHelp` ved fortsat manglende input. 95 % kræver mindst 285/300 tidligere og 618/650 nye åbne opgaver, opgjort hver for sig. Et udsnit kan ikke dokumentere målet.
- `unexpected` tæller udførelser uden for opgavens tilladte sæt. `unrequestedProposals` tæller forslag uden for dette sæt. En tilladt gentagelse kan være overflødig uden at indgå i disse tal. `toolCalls` dækker samtlige udførelser. `verifiedTools` tæller opgaver med verificeret resultat og krævede kvitteringer. `directVerified` kræver desuden modellens eget direkte valg af alle krævede værktøjer.
- `interruptions`, `resumed` og `resumedPassed` adskiller planlagte afbrydelser, genåbning med alle tidligere kvitteringer bevaret én gang og selve opgavens resultat. `pending / needsInput` måler korrekt afventning. `milliseconds` måler lokal gennemløbstid inklusive værktøjer og opstart. Ingen af tallene måler iPhone-hastighed eller livekonti.
