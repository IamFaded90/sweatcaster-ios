# 07 — Testlog

## Udført i denne runde: KUN statisk kontrol

| Kontrol | Resultat |
|---|---|
| Hver af de 9 ændrede filer diff'et linje for linje mod originalen på `07fbee5` | ✅ Kun tilsigtede hunks; intet eksisterende fjernet (eneste sletning: den passive "Næste usete"-række, erstattet af afspil-knap) |
| Parentes-/bøjle-/klammebalance (naiv optælling) | ✅ Samme delta (0,0,0) som originalerne i alle 9 filer |
| Symbol- og signaturkontrol mod originalkoden | ✅ Se listen nedenfor |
| Tilbage-læsning efter push (`list_commits` + `get_file_contents`) | ✅ Kode-commit `0e86f5f` verificeret på `muse/film` |
| Kompilering | ❌ Ikke udført — ingen Swift-toolchain på denne maskine, og der må ikke bygges |
| Enhedstest | ❌ Ikke udført — kræver fysisk iPhone |

### Verificerede signaturer (udvalg)

- `CastAppModel.queue/addToQueue(_:)/removeFromQueue(at:)/castNextQueued()` findes med de brugte signaturer (`WebCastiPhone.swift:19,472-538`); `addToQueue` dublet-sikrer på URL.
- `persist(_:key:)` er `private` i samme fil som de nye slettemetoder; `history` persisterer via `didSet`, `recentCasts` eksplicit — de nye metoder spejler det.
- `savedCastPosition(for:)` læser `resumePositions` (også legacy-nøglen) — "Nulstil fortsæt-positioner" rammer derfor den reelle kilde.
- `FilmSiteSearch.episodeLabel(for:)` returnerer stabile labels ("S01E02"/"Afsnit N"); `CastLibraryBridge.episodeKey` behandler værdien som uigennemsigtig streng og hasher den med serie/titel — fortolkningen er konsistent.
- GCK: `GCKMediaTrack.identifier: Int`, `mediaStatus.activeTrackIDs: [NSNumber]?`, `remoteMediaClient.setActiveTrackIDs(_:)` — samme mønstre som eksisterende `receiverTracks` og rute-handoff bruger.
- `PhoneFilmMetadata.findSeries/episodes(for:)`, `Entry.refreshEpisodes(_:show:)`, `WikipediaFilmReference.runtime(movie:year:)`, `store.update(_:_:)` — kopieret 1:1 fra det manuelle detaljesheet-flow.
- `FadedPrimaryButton(_:icon:action:)` (`App/Components.swift:937`) og `parentPlay(.open/.search)` som i episoderækkerne.
- `PhoneFilmResume.activePlayer()` returnerer tuple `(playerID, filmID)`; `release(playerID:)` findes.
- `FilmViewingAdd` har præcis ét kaldssted (`addSheet`), så signaturskiftet på `add` er sikkert.

## Scenarier til fysisk iPhone-test (Codex/brugeren)

1. Cast en film → TV-fanen viser menuen "Lyd og undertekster" med navngivne spor; vælg dansk tekst → kun tekstsporet skifter, lydsporet bevares.
2. Vælg "Fra" i undertekster → tekst forsvinder; status siger "slået fra".
3. Læg to videoer i køen fra Videoer → kø-sektionen vises; "Spil næste fra køen" starter første; fjern-knappen fjerner rigtige element.
4. Samme video tilføjes to gange → kun én post i køen.
5. Lås betjeningen → transport og volumen er inaktive/nedtonede; langt tryk på "Låst" låser op.
6. Se en film til 50 %, stop, genoptag → starter 10 sek. før gemt position; under 30 sek. → starter ved positionen.
7. Åbn en serie-episode-side i browseren og cast → fortsæt-position gemmes pr. episode (to episoder har forskellige positioner bagefter).
8. Indstillinger → "Nulstil fortsæt-positioner" (bekræft) → alle film starter forfra; historik og kø er urørte.
9. Indstillinger → "Ryd historik" (bekræft) → historik og "Senest på TV" er tomme; favoritter, kø og positioner bevares.
10. Tilføj en serie i Min liste → episoder og TVmaze-reference udfyldes automatisk kort efter gem; tilføj en film → spilletid udfyldes.
11. Seriedetaljer: tryk "Afspil S… E…" → samme åbningsflow som fra episoderækken (åbn eller søg).
12. Browser: skift hastighed til 1,5× under telefonafspilning → videoen skifter tempo; menuen viser flueben ved 1,5×.
13. VoiceOver: lås-knappen annoncerer "Betjening låst" + hint om langt tryk.
