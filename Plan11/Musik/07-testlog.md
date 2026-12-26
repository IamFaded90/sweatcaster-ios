# 07 — Testlog og reproducerbare testscenarier

## Hvad der FAKTISK er udført: statisk kodekontrol

Alt nedenfor er læsning og tekstsøgning i kopien (gren `codex/fadedai-dark-chat-review`, baseline `07fbee5`). Ingen kode er kørt.

**Læst i fuld længde:** `MusicView.swift` (1.177 linjer), `MusicPlayingView.swift` (381), `MusicMiniPlayer.swift` (92), `MusicMixView.swift` (230), `MusicLibrary.swift` (194).

**Læst og analyseret (motor/data):** `MusicPlayer.swift` (634), `MusicHost.swift` (46), `MusicPlaybackSnapshot.swift` (80), `MusicTrack.swift` (14), `MusicCatalog.swift` (91), `MusicRadioCatalog.swift` (109), `MusicRadioPlan.swift` (106), `MusicRadioSession.swift` (138), `MusicMix.swift` (40), `MusicWorkbench.swift` (409), `MusicWorkbenchFiles.swift` (41), `GamingSoundtrackView.swift` (169), `GamingAudioMix.swift` (57), `YouTubeSongDownload.swift` (155), `YouTubeSongLink.swift` (57), `Dependencies/Spotube/NOTICE.md` + `LICENSE`, `Dependencies/MusicWorkbenchRuntime/Package.swift`.

**Tværgående søgninger (hele App/, medmindre andet er nævnt):**

| Søgning | Resultat |
|---|---|
| `MPMediaItemPropertyArtwork` | 0 træf → intet låseskærm-cover (K3) |
| `MPVolumeView` | 0 træf → ingen volumenkontrol (L2) |
| `AVAudioUnitEQ\|equalizer\|crossfade` | 0 træf → ingen lydindstillinger (M4) |
| `Album\|Artist\|Kunstner` i `Music*.swift` | 0 visninger (K1) |
| `onMove\|move(fromOffsets` i afspiller-visninger | 0 træf → ingen kø-omrokering (M8) |
| `fileImporter\|MPMediaPicker` til lyd i musikområdet | 0 → ingen import (M5) |
| `ShareLink` i musikfiler | 0 → ingen eksport/deling (M6) |
| `music\|musik` i `RenderActivity.swift` + `RenderActivityAttributes.swift` | 0 træf → ingen musik-Live Activity (K4) |
| `GamingSoundtrackView(` kaldere | `GamingClipsView.swift:688`, `GamingClipChat.swift:76` → nåbar, naboområde |
| Kaldere til `MusicView`/`MusicPlayingView`/`MusicMiniPlayer`/`MusicMixView` | Alle har reelle kaldere (se 01) |

## Hvad der IKKE er udført: enhedstest

Ingen builds, ingen simulator, ingen fysisk iPhone. Det skyldes kopiets fejlede execution-risk-tjek; enhedstest kræver brugerens særskilte ja og et sikkert arbejdsmiljø. **Ingen karakter i 09 er endelig for adfærd, der kun kan ses på en enhed** (animationers ro, hastighed, batteri, ægte AirPlay/Bluetooth-skift, låseskærmens faktiske udseende).

## Reproducerbare scenarier til enhedstesten (når den godkendes)

1. **Kold start med snapshot:** Spil en kø på 5 sange, luk appen tvangsmæssigt, genåbn. Forvent: kø, position og gentag-tilstand gendannet (`MusicPlaybackSnapshot`).
2. **Kø over 200:** Byg en kø på 210 sange (via en stor playliste), genstart appen. Dokumentér den tavse trunkering (M11) før/efter rettelse.
3. **Shuffle-rundtur:** Spil en kendt rækkefølge, tryk Bland, og forsøg at vende tilbage til den oprindelige rækkefølge. Forvent i dag: umuligt (M1).
4. **Låseskærm:** Start en sang med cover, lås telefonen. Kontrollér: cover mangler (K3), kommandoer virker (play/pause/næste/forrige/spol), ingen skip-knapper (L3).
5. **Dynamic Island:** Mens musikken spiller, gå til Hjem. Forvent i dag: ingen musik på øen (K4). Maskot-musiktilstand ses kun inde i appen.
6. **AirPlay/Bluetooth:** Skift til AirPods og en Bluetooth-højttaler under afspilning; tag den ene øreprop ud (route change → pause). Kontrollér genoptagelse og at AirPlay-vælgeren kun findes i den store afspiller (L2).
7. **Interruption:** Modtag et opkald under afspilning; læg på. Forvent genoptagelse kun ved `.shouldResume`.
8. **Sovetimer:** Sæt 15 min og "Stop efter dette nummer"; bekræft nedtællingstekst i stor afspiller og måne-ikon i mini-afspilleren; bekræft stop til tiden.
9. **Downloads:** Hent en sang med flytilstand slået til bagefter; spil den offline; slet den og bekræft, at den forsvinder fra favoritter/playlister/seneste/kø, og at dialogen forklarede omfanget. Hent igen (fuld runde: hent → brug → slet → hent igen).
10. **Bølgeform-ærlighed:** Spil en stream (ingen lokal fil) — der må kun vises skyder, ingen kurve. Spil derefter downloadet kopi — ægte kurve vises.
11. **Sangtekst:** Åbn stor afspiller for (a) en studiosang med tekst og (b) en katalogsang. Forvent i dag: tekst kun i (a) (K2).
12. **Tilgængelighed:** VoiceOver + største tekststørrelse gennem hovedside, stor afspiller og bibliotek; bekræft 44 pt-trykmål, at transporten stakker i stedet for at klemme, og at Reduce Motion fjerner cover-puls og mini-afspiller-glid.
13. **Hovedpine-tjek (visuelt):** Åbn stor afspiller og bibliotek; tæl synlige "kasser i kasser" og rulafstand til køen. Sammenlign med skitserne i 04.
14. **Søgning i eget:** Søg på en titel, der kun findes i favoritter. Forvent i dag: ingen træffer (M12).
