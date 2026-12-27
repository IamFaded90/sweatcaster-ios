# 07 · Testlog — Fase 2

## Kørt i denne runde: 0 tests

| Tjek | Resultat |
|---|---|
| Swift-kompilering | **Ikke kørt** — der er ingen `swiftc`/Xcode på maskinen |
| Enhedstest (iPhone) | **Ikke kørt** — intet er startet på en enhed |
| Eksisterende test-suiter (`Tests/ArcadeContinueTests.swift`, `tools/arcade_storage_checks.swift`) | **Ikke kørt** i denne runde (kun læst i fase 1) |
| Statisk kontrol: parentes-/klammebalance | **Bestået** pr. hold: Catalog `{ }` 90/90, `( )` 142/142, `[ ]` 29/29 · Library `{ }` 200/200, `( )` 383/383, `[ ]` 56/56 · Player `{ }` 229/229, `( )` 435/435, `[ ]` 49/49 · View (efter streng-stripping) `{ }` 533/533, `( )` 1112/1112, `[ ]` 66/66 |
| Statisk kontrol: diff-gennemlæsning | **Gennemført** på tværs af de tre hold + koordinator; push-filerne er verificeret identiske med holdenes staging-kopier (`diff`, ingen forskel) |
| DeltaCore-API-verifikation | Signaturer (`rate`, `activate`/`deactivate`, `Cheat(code:type:)`, `CheatType`) og snydekodetyper verificeret mod DeltaCore- og kerne-repoernes kilder på GitHub 2026-12-27. **Den pinnede revision @ `8d768919` er IKKE bekræftet** — sker først ved build |

Det er ærligt sagt alt. Resten af denne fil er den test, der **skal**
køres på en iPhone ved første build.

## iPhone-scenarier til første enhedstest (16)

Forudsætning: build af grenen `muse/arkade` med Delta hentet via
`tools/prepare_arcade.py`. Hvert scenarie har et forventet, kontrollérbart
udfald; notér faktisk udfald ved siden af, før noget markeres bestået.

1. **DS-start (BIOS-spørgsmålet).** Importér et `.nds`-spil og start det.
   Forventet: spillet starter — **eller** den generiske "Spillet kunne
   ikke starte." Hvis det sidste: det er M2-fundet, der afgøres her.
   Notér udfaldet til Codex (`08`), uanset hvad det er.
2. **Gammel `library.json` uden `playedSeconds`.** Installér over en
   build/bibliotek fra før runden (eller håndredigér feltet væk i en
   kopi). Forventet: biblioteket åbner med alle spil intakte, spilletid
   vises som "Måles fra næste spil", og intet spil forsvinder.
3. **Låst plads afvises i menuen.** Lås en plads i detaljen, start spillet,
   vælg "Gem i en plads …" → den låste plads. Forventet: ingen
   overskrivning; beskeden "Pladsen er låst. Lås den op under spillets
   oplysninger i biblioteket."
4. **Gendan backup — og fortryd den igen.** Gem på en plads to gange
   (så der findes en backup), gendan backup 1 fra detaljen. Forventet:
   pladsen indeholder backup'ens position, og den position, der blev
   overskrevet, ligger nu som ny backup 1. Gendan derefter dén og
   bekræft, at den oprindelige position er tilbage.
5. **Promote plads → Fortsæt.** Vælg "Brug som fortsæt-position" på en
   plads med gemt position. Forventet: forsidens "Fortsæt spil" og
   Arbejde-sidens fortsæt åbner pladsens position, med pladsens
   miniature på heroen; pladsen selv findes stadig uændret i detaljen.
6. **Snydekode — gyldig.** Tilføj en kendt gyldig kode med korrekt type
   til et spil (fx GameShark på GB), slå den til i detaljen, start
   spillet. Forventet: ingen fejl ved start, koden er aktiv; slå den
   fra og til igen live i spilmenuen uden fejl.
7. **Snydekode — ugyldig.** Tilføj en bevidst forkert kode (forkert
   format/type til kernen) og slå den til i spilmenuen. Forventet:
   "Kernen afviste snydekoden. Tjek at kode og type passer til spillet.",
   og koden står fortsat som **slået fra** i detaljen bagefter
   (intet persisteret ved afvisning). Gentag for mindst to kerner
   (fx NES GameGenie6 og GBA ActionReplay).
8. **Hastighed 2× + tilbage til 1×.** Sæt hastigheden til 2× i menuen.
   Forventet: spillet kører dobbelt så hurtigt, lyden stiger i tonehøjde
   (som noten lover). Sæt tilbage til 1×: normal hastighed og tonehøjde.
   Luk og genåbn spillet: hastigheden er den sidst valgte.
9. **Skærmbillede — med Fotos-tilladelse.** Vælg "Gem skærmbillede i
   Fotos", giv addOnly-tilladelse. Forventet: først bagefter kommer
   "Skærmbillede gemt i Fotos", og billedet findes i Fotos.
10. **Skærmbillede — uden Fotos-tilladelse.** Nægt tilladelsen (eller
    slå den fra i iOS-Indstillinger) og prøv igen. Forventet: ærlig
    fejlbesked, ingen succes-tekst, spillet kan fortsættes.
11. **Spilletid efter en session.** Spil et spil aktivt i godt et minut
    (uden at åbne menuen), luk det via "Gem og luk spillet". Forventet:
    kortet viser "Spillet 1 min" (eller mere), detaljen viser samme tid,
    indstillingssidens samlede tid er steget tilsvarende.
12. **Spilletid efter baggrundsskift.** Spil et minut, send appen i
    baggrunden et minut, kom tilbage og spil videre et minut, luk.
    Forventet: tiden tæller kun de aktive perioder (menutid/baggrund
    tæller ikke). **Kendte begrænsning:** uret genstarter ikke
    automatisk efter forgrund — hvis tiden efter baggrundsskiftet ikke
    tæller, er det den dokumenterede begrænsning i `11` (c), ikke en ny
    fejl. Notér det faktiske udfald.
13. **Assistent uden klar lokal model.** Åbn assistentarket på en enhed,
    hvor den lokale model ikke er klar/downloadet. Forventet: ærlig
    besked i arket; "Vis mine favoritter" virker alligevel
    (deterministisk, uden model) og viser kun egne favoritter.
14. **Spørg Young YN — med vision-model.** Pausér et spil og vælg
    "Spørg Young YN". Forventet: stillbilledet fra pausen vises,
    headeren siger, at Young YN kun ser billedet fra pausen, og et hint
    (niveau 1) svarer konkret ud fra billedet uden spoilers.
15. **Spørg Young YN — uden vision-model.** Samme vej på en enhed/tilstand
    uden klar vision-model. Forventet: tekstvejen bruges, og svaret
    indrømmer ærligt, at skærmen ikke kan ses, hvis spørgsmålet kræver
    det. Spillet genoptages upåvirket ved Luk.
16. **Slet plads fjerner kun dens egne filer.** Opret to pladser på samme
    spil med gemte positioner + backups, slet den ene. Forventet: dialogen
    navngiver præcis omfanget; efter sletning findes den anden plads,
    resume og checkpoint uændrede, og spillet starter stadig.

## Efter testen

Udfald (bestået/fejlet + enhed + build-nummer) føres ind her ved første
kørsel. Først da må punkter i `05` opgraderes fra "statisk kontrolleret"
til "funktionstestet". DS-scenariet (nr. 1) og API-bekræftelsen ved den
pinnede revision meldes til Codex uanset udfald — se `08`.
