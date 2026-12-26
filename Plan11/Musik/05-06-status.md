# 05/06 — Status: små rettelser lagt på GitHub-branchen `muse/musik`

Plan 11 beder om (05) ændrede og nye kildefiler og (06) en samlet kode-diff.

**Opdateret status:** Gennemgangen blev først lavet læs-kun, fordi arbejdskopien fejlede et execution-risk-tjek (se oprindelig note nederst). Brugeren besluttede derefter, at arbejdet fremover går direkte gennem GitHub. Derfor er de små, selvstændige og statisk verificerbare rettelser nu lagt direkte på branchen **`muse/musik`** i `IamFaded90/sweatcaster-ios` (udgangspunkt `07fbee5`), sammen med denne gennemgangs dokumenter under `Plan11/Musik/`. Den samlede diff er commit-historikken på `muse/musik` mod `07fbee5`.

## Rettelser lagt på branchen (05)

| Fil | Fund | Rettelse |
|---|---|---|
| `App/MusicView.swift` | Slet-dialogen (fund i 03, dialog ved `deletingTrack`) | Dialogteksten for hentede sange sagde, at sangen »bliver i favoritter og playlister« — men `MusicLibrary.deleteDownload` fjerner den netop fra kø, seneste, favoritter og playlister. Teksten siger nu sandheden. |
| `App/MusicView.swift` | M13 | Genvejen »Min radio«/»Radio og mix« og underteksten »din egen radio« omdøbt til »Dit mix«/»dit eget mix« — sidens egen titel i `MusicMixView`. Der findes ingen radiostationer i appen. |
| `App/MusicPlayer.swift` | L4 | `previous()` respekterer nu `repeatAll`: ved køstart går den til sidste nummer, symmetrisk med `next()`. Én tilføjet linje. |
| `App/MusicPlayingView.swift` | L7 (kommentardelen) | Forældet kommentar over `songWords` rettet: koden bruger først `timedLyrics` (rullende tekst), kommentaren sagde det modsatte. Kun kommentar ændret. |

Alle øvrige fund i 03 (bl.a. K1–K5, M1–M12, M14, L1–L3, L5–L6 og resten af L7) er **bevidst ikke** rettet her — de ligger som præcise integrationsopgaver til Codex i **08-integration-codex.md** (filnavn, symbol, forventet adfærd, acceptkriterier).

**Intet er bygget, og intet er testet på en fysisk iPhone.** Rettelserne er verificeret ved statisk gennemlæsning og diff mod `07fbee5` — ikke ved kompilering.

## Oprindelig note (læs-kun-runden)

Arbejdskopien i `~/workspace/fadedai-plan11/` fejlede et execution-risk-tjek. Derfor blev kopien i første runde kun LÆST som tekst: ingen redigering af kopiens filer, ingen git-kommandoer i kopien, ingen builds/tests/scripts kørt fra kopien. De rettede filer på branchen er udarbejdet som nye filer uden for kopien, med kopiets indhold ved `07fbee5` som læsereference, og verificeret linje for linje mod originalen før push.
