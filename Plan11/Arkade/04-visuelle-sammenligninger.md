# 04 · Visuelle sammenligninger — skitser (fase 1) vs. bygget (fase 2)

**Skitserne** ligger i leveringsmappen under `04-foer-efter/`:
`efter-arkade-forside.webp`, `efter-spilbibliotek.webp`,
`efter-spildetalje.webp`. De er fase 1's designretning.

**Det byggede** er kode i `stage2/push/App/` — **ikke screenshots**.
Intet er kompileret eller set på en enhed, så der findes ingen ægte
"efter"-billeder at lægge ved siden af skitserne. Denne fil markerer
derfor pr. skitse, hvad der er bygget som tegnet, og hvad der afviger,
ud fra koden alene. En reel visuel sammenligning kræver enhedsbilleder
fra første build (se `07-testlog.md`).

## 1. `efter-arkade-forside.webp` — Arkadens forside

| Bygget som tegnet | Afviger / ikke på skitsen |
|---|---|
| Forsidens struktur bevaret: hero/fortsæt øverst, konsolhylde, søgning + favoritter, spilgitter, konsol-profilkort, seneste klip | Gearknap (indstillinger) og sparkles-knap (assistent) er nye indgange i værktøjs-/søgerækken — de fandtes ikke som selvstændige sider i fase 1 og er placeret, så de ikke flytter heroen |
| Konsolkortene har fået egne identiteter — i koden som konsol-accentfarver på ikke-valgte kort i Dark | Accentløftet gælder **kun Dark og kun ikke-valgte kort**; valgt-tilstand og Normal/Light er som før. Om farverne rammer skitsens udtryk, kan først bedømmes på enhed |
| Fortsæt-heroen med resume-miniature er bevaret | Heroen er ikke redesignet; en promoveret navngiven plads viser sig her som almindelig fortsæt-position (samme miniaturevej) |

## 2. `efter-spilbibliotek.webp` — spilbiblioteket

| Bygget som tegnet | Afviger / ikke på skitsen |
|---|---|
| Gitter med omslag, titel, konsol, "Sidst spillet" og favoritstjerne — uændret opbygning | **Spilletid på kortene fandtes ikke på skitsen** (fase 1 havde ingen spilletid overhovedet). Nu vises "Spillet …" på kortet ved ≥ 60 sekunders målt tid — en bevidst tilføjelse ud over skitsen, i samme typografi som "Sidst spillet"-linjen |
| Søgning og favoritfilter som på skitsen | Assistentarket er en ekstra vej til samme bibliotek (dansk filter-søgning), ikke en erstatning for søgefeltet |

## 3. `efter-spildetalje.webp` — spildetaljen

| Bygget som tegnet | Afviger / ikke på skitsen |
|---|---|
| Omslag, konsol, header-info og "Gemte positioner" samlet i ét ark; eget omslag fra Fotos kan vælges/fjernes som før | Detaljen er blevet **rigere end tegnet**: statistik (spilletid/importeret/sidst spillet), "Mine pladser" med lås/omdøb/slet/promote, sikkerhedskopier for pladser **og** checkpoint med gendan, samt en hel "Snydekoder"-sektion. Skitsen viste kun de faste pladser |
| "Fortsæt spil"/"Åbn spil" som primær handling | Uændret — men fortsæt-positionen kan nu skiftes herfra ("Brug som fortsæt-position"), hvor skitsens/fase 1's detalje kun kunne starte resume-pladsen |

## 4. Hvad skitserne ikke dækkede — og som derfor ingen skitse-sammenligning har

- **Indstillingssiden fandtes ikke på skitserne.** `ArcadeSettingsView`
  er bygget i appens eksisterende Form-mønster (`museRowSurface`/
  `musePageSurface`), ikke efter en tegning. Dens udseende er et
  kodevalg, der bør skitses/bedømmes ved første enhedskørsel.
- **Spilmenuen** (action sheet) er system-UI, ikke tegnet: hastighed,
  pladser, snydekoder, skærmbillede og Spørg Young YN er menupunkter i
  Deltas eksisterende menuform.
- **Assistentarket og ArcadeAskView** følger FilmAdvisor-/klipchat-
  mønstrene fra appen i stedet for en Arkade-skitse.

## Konklusion

Tre skitser, tre sider bygget i skitsernes retning — med to dokumenterede
afvigelser ud over tegningerne (spilletid på kort; en langt rigere
detaljeside) og én hel side uden skitse (indstillinger). **Ingen visuel
lighed er bekræftet**, fordi intet er set på en enhed; denne fil er en
kodebaseret afstemning, ikke et billedbevis.
