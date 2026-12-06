# Samlet A/B/C-integration – lokal status

Den aktuelle samling ligger lokalt på `codex/fadedai-abc-local-20261205`. I den lokale tilbudsprøve blev en rettet fil genlæst på samme opgave hos samme bot. En anden bot blev afvist ved direkte opslag. Ved genåbning af en arkiveret chat bruges den gemte botidentitet. En tvetydig ældre chat kræver, at brugeren vælger ejer. Den fysiske prøve af navigationen fra chat gennem kort eller kontor til filen står i [testlisten med slukket PC](TEST-PERSONLIG-IPHONE-AGENT.md).

Det ældre Del A-notat nedenfor bevares som historik. Tabellen skelner mellem lokale kontroller og de prøver, der kræver iOS.

- Det eksisterende kort, figurer, rum, profiler, Kontor, Research Lab, Video Studio, Café, Sovekrog, torv og dag/nat genbruges. Ingen ny spilmotor eller grafikpakke.
- Min landsby og Demo er eksplicitte valg. Demo nulstiller kun sceneinstansen og sit lokale demo-ur; den skriver ikke founder-profiler eller behov til den gemte Landsby.
- Alle gemte profiler indgår efter UUID, også over ti bots og ved navnesammenfald. Kontoret og den eksisterende beboerliste giver adgang, selv når figurer overlapper på kortet.
- Rum har en direkte Åbn computer-handling. Ukendt computer-ejerskab giver en forklaring og åbner ikke en anden profil.
- BotComputerView viser en brugbar iPhone-opgaveindgang og egne filer/samtale. Windows-værktøjerne bevares som særskilt PC-afhængig del.
- GRDB-opgaver projiceres efter owner-ID og samme task-ID. Kø er ikke arbejde; afvist/usikkert trin er ikke færdigt. Opgavepanelet åbner resultat eller godkendelse direkte. Ukendt ejer står som FadedAI, uden en gættet figur.
- Livet er lokalt simuleret. Opgavepanelet er registreret rigtigt arbejde med seneste tidsstempel. Ingen nye modelkald til at animere verdenen, ingen modelkald for café-replikker og ingen læsning af privat hukommelse i caféen.
- SimulationEngine ejer de gemte behov. Den synlige life-simulator beregner scenedrift og afleverer den til samme lager; tidligere delta-tilføjelser og den parallelle 60-sekunders drift er fjernet fra den automatiske løkke. Skjult Landsby og baggrund stopper drift. Skjult kort stopper sine sprite-timelines.
- Den sekundvise synlige drift gemmes højst hver 15. sekund og straks ved udgang/baggrund. Skjulte eller manuelt pausede scener stopper også timerløkken. Rigtige opgavers GRDB-hændelser gemmes fortsat straks. Native urtesten for gemmefrekvens, udgang og genåbning er tilføjet, men afventer Xcode/CI; kun syntaks er kontrolleret her.
- Humør afledes igen af de faktisk gemte behov, så profil og scene ikke bruger en forældet humørværdi. Sletning af et resultat i bot-computerens filbibliotek opdaterer også samme GRDB-opgave/AG-UI-status; en slettet fil kan ikke fortsat give mærket for kontrollerede udførte trin. Historik og andre bots bevares.
- UUID bruges i PC-projektionen; navnebaseret sammenkobling og omdøbning fra remote status er fjernet. PC-tab ændrer ikke en lokal opgave til en fejl.
- En naturlig rettelse til en telefonopgave bruger samme task-ID og ejer, også efter genåbning. Kort, opgavedetalje og bot-computer læser den aktuelle revision; de gamle chatsvar og filudgaver bevares. I gang vises før nyere kø-elementer, så et job i kø ikke overtager en arbejdende figur.
- Filer åbnes direkte i den pågældende bots filsektion. Den samme bots computer kan også åbnes fra opgavedetaljen. En slettet profil afløses ikke af en anden bot med samme navn.
- Simulationen pauser bag bot-computer, profil og andre dækkende skærme; kort/rum/Kontor aktiverer kun synligt liv. Hver af de tre flader registrerer sin egen synlighed, så rækkefølgen af appear/disappear ved navigation ikke slukker en anden flade. Livsløkken tilhører den fælles NavigationStack og afbrydes derfor ikke alene af et skift fra kort til rum. Der er fortsat ingen modelkald til landsbyanimation. Den konkrete SwiftUI-livscyklus og ydeevne afventer fysisk test.
- Lumis eksisterende private chat og stemme ændres ikke. En udtrykkelig arbejdsopgave i hendes computer har sit eget gemte opgaveforløb, ligesom andre bots; privat chat bliver ikke automatisk til en varig arbejdsopgave.

| Kontrol | Status |
| --- | --- |
| GRDB/MCP, rettelser/genoptagelse, kildebeviser, privat ejerskab og pakke-regression | Bestået lokalt; se ABC-testpakken og faktiske modelprøver |
| Swift-syntaks og Xcode-projektreferencer | Bestået lokalt |
| Nye XCTest-scenarier for 14 profiler, samme navn, demo/gemt og virkelig opgavestatus | Afventer CI eller simulator |
| Animation inden 10 sek., korrekt computer fra kort/rum og Kontor, zoom/tilbage, Reduce Motion, VoiceOver | Afventer fysisk iPhone |
| CPU/RAM, koldstart og native notifikationer | Afventer fysisk iPhone |
| Manglende Xcode/iOS SDK på Windows | Blokerer fuld typekontrol her; omgås ikke med et build |

Se [den samlede danske testliste](ABC-IPHONE-TESTPAKKE.md). Lumi, valgt stemme, eksisterende videoarbejde og PC-parring er bevaret. TikTok indgår ikke.

---

# Del A status (Cursor)

Implementeret imod `docs/UNIVERSIM-SPLIT.md` og Del B `docs/UNIVERSIM-LIFE-DESIGN.md`.

**IPA-klar samling** på `cursor/village-office-pixel-assets-6c4b` — start ikke IPA/merge før eksplicit ja (build tager lang tid; alt skal med i én runde).

## Live nu
- PNG-landsby i `AgentHub` (bygninger, props, Adam/Eva, dag/nat-vinduer)
- `VillageLifeSimulator` følger Del B: beslutning 8 s, gang 4 s, min. ophold 24 s, café 16 s, behovsrater, eventkatalog, demo-ur (1 s = 2 virtuelle minutter fra 09:00)
- Adam/Eva-seed: Research Lab 0,80/0,52/0,48 · Video Studio 0,76/0,38/0,55
- Første beslutning: Eva mod café (social), Adam bliver / øver lokalt indtil min. ophold
- Offline: lokal livscyklus + banner; hub-fejl rydder live-mærker
- Online: bekræftede hub-jobs som live-mærker (`working`/`queued`); søvn beholder ventetekst
- Gemte bots bevares via `mergeLocalProfiles` (Adam/Eva fjernes ikke)
- Zoom: 1× centreret uden pan; zoomet pan clampet til rammen; nulstil-knap
- Kontoret er egen skærm (`navigationDestination`)
- Tryk på bot → hub-agent / lokal profil / life-inspector efter stabilt id
- Filmtilstand default
- Automatiske tests for seed, prioritet, pause, offline, clamp, første Eva-café-beslutning

## Stub / senere (ikke blokerende for denne IPA)
- Spritesheet-poses (idle + activity-label)
- Fuld quest-joblog dedup på tværs af Integration Runde 6-motor (når gren samles)
- Asset Catalog imagesets (nu folder-resource `App/Assets/Village`)

## iPhone-testrunde (én IPA)
1. Demo uden PC: Adam Research, Eva Video → Eva går snart mod café; aktivitet ≤10 s
2. Café-samtale 16 s + demo-fildeling-hint
3. Zoom 1× fast / zoom ind pan / ud igen centreret
4. Kontor-knap → egen skærm; tryk bot → rigtig profil
5. Pause landsbyen; Reduce Motion
6. Med PC: working-job → live-mærke; afbryd → offline-banner, lokal rytme
7. Lad demo køre ~7 min → natlys + aftenhint

## Filer
- `App/VillageModels.swift`
- `App/VillageLifeSimulator.swift`
- `App/VillageAssets.swift`
- `App/VillageMapView.swift`
- `App/VillageOfficeView.swift`
- `App/SweatCasterApp.swift` (`AgentHub` integration)
- `docs/UNIVERSIM-LIFE-DESIGN.md` · `docs/UNIVERSIM-LIFE-SCHEMA.json`
