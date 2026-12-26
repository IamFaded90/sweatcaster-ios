# 02 — Designanalyse side for side mod det godkendte board

Facit: Dark-boardet (blå→lilla gradient, glas, cyan accent), især skærm 11 MUSIK: spiller-nu-kort øverst med fuld transport (shuffle, forrige, spil, næste, gentag, hjerte), fire illustrerede genveje (Bibliotek, Radio, Generér sang, Remix), Stems-række, kompakt Senest spillet-liste og mini-afspiller med bølgeform nederst. Normal og Light skal bevares; vurderingen her er mod Dark, med mindre andet er nævnt.

Brugerhensyn (kronisk hovedpine): korte tekster, rolige bevægelser, ingen kasser på kasser, illustrationer frem for generiske ikoner.

## 1. Musikkens hovedside — tæt på boardet, to huller
- **Godt:** Spiller-nu-kortet (`MusicOverviewPlayer`) svarer til boardets: stort cover, sløret cover-baggrund, positionskontrol, Dark-transport. Genvejene bruger rigtige illustrationer (`MuseTool`-artwork via `MusicPictureButton`), og Stems-rækken findes som på boardet.
- **Hul 1 — gentag mangler i transporten:** Boardet viser gentag-ikon i hovedtransporten. `MusicDarkTransport` har kun forrige/spil/næste + shuffle + favorit. Gentag findes kun som tekst-knappen "Gentag kø" inde i den store afspiller.
- **Hul 2 — Senest spillet er for kort:** I Dark vises kun 2 illustrerede kort (`recentTracks`, limit = 2), hvor boardet viser en kompakt liste med ca. 6 sange. Overblikket forsvinder.
- **Genrefliser bryder stilen:** "Gå på opdagelse" (`exploreShelf`/`genre`) bruger SF-symboler (sparkles, mic.fill, bolt.fill, waveform) på farvevaske, mens resten af siden bruger illustrationer. Det er præcis det generiske ikon-udtryk, designet skal undgå.
- Tom tilstand er god: "Din lyd. Din stemning." med musik-illustration og søgeindgang.

## 2. Stor musikafspiller — funktionelt stærk, visuelt længst fra boardet
- Siden er én lang rulleside: cover → bølgeform → skyder → transport → options-kort → sovetimer → sangtekst-panel → beskeder → kø-liste, hvor **hver kø-række er sin egen glaskasse** (`queueList`: `fadedGlassSurface` pr. række) oven på options-kort og paneler. Det er kasser på kasser og meget at rulle for en bruger med hovedpine.
- "Kø"-overskriften er sat i **serif** på tværs af temaer (`queueList`), og i Normal/Light er også sangtitlen serif — Dark-boardet bruger den afrundede sans hele vejen.
- **Godt:** Bølgeformen er ægte (beregnet fra nummerets egen lokale fil, `LocalAudioPeaks`); streams får ærligt kun en skyder i stedet for en opfundet kurve. Coveret skrumper roligt ved pause (0,94) med Reduce Motion-respekt. Sovetimeren er forbilledlig: synlig nedtælling + "stop efter nummeret".
- AirPlay sidder i options-rækken sammen med gentag — boardet har ingen dedikeret afspiller-skærm, men transporten på hovedsiden har alle fem handlinger samlet; den store afspiller bør følge samme princip (se skitse 04).

## 3. Mini-afspiller — god, men den findes to gange
- Dock-versionen (`MusicMiniPlayer`) er rolig: ét glaskort, cover, titel, play/næste, en spol-skyder på den delte position og swipe-ned-luk med tilgængelig alternativ handling.
- Musik-sidens egen bjælke (`MusicPlaybackBar`) er en **anden implementation** af samme idé med progresslinje i stedet for skyder. To udtryk for samme funktion strider mod "genbrug først" og giver uens adfærd (kun den ene kan spole).
- Boardets mini-afspiller viser bølgeform; ingen af de to viser bølgeform (kun skyder/linje). Skitsen i 04 viser den samlede version.

## 4. Søgning — ren, men søger kun udad
- Søgefeltet er roligt og glasagtigt med tydelig ryd-knap. Resultater er ens rækker med cover.
- Funktionen søger kun i YouTube-kataloget (`MusicCatalog.search`). Brugerens egne favoritter, downloads og playlister kan ikke søges — man skal bladre panelerne i biblioteket.

## 5. Mit bibliotek — komplet, men tungt
- Alt virker: favoritter, downloads, playlister med opret/slet og forklarende slettedialoger (sletteomfang står i dialogen, jf. projektets sletteregel i AGENTS.md).
- Visuelt er det tre stablede panel-kasser (`MusePanel` + egen `fadedGlassSurface` — dobbelt indpakning) med DisclosureGroup-lister indeni. Det er det mest kasse-tunge område i musikken og det mindst billedbårne: ingen covers i panel-overskrifterne, ingen album/kunstner-struktur at gå på opdagelse i.

## 6. Dit mix ("Min radio") — stærk side, forkert navn
- Siden er billedbåret (radio-illustration øverst, genre-billedknapper), har ærlige statusser og en forbilledlig slettedialog for mixforslaget.
- Men "Radio" på boardet og i genvejen lover stationer. Der findes ingen stationer: `MusicRadioCatalog` er genre→søgeord, og mixet bygges af brugerens egne sange via lokal AI (Mixtape, MIT — licensen vises i appen, godt). Navngivningen bør følge indholdet ("Dit mix" er allerede sidens titel; det er genvejen "Min radio", der lover for meget).

## 7. Adskil lyd (Stems) — pæn genvej, delt værktøj
- Genvejen på hovedsiden svarer til boardets Stems-række. Selve værktøjet (`MusicWorkbenchView`) viser sange med varighed og filstørrelse og kører reel adskillelse (`MusicWorkbenchRuntime`, MIT).
- Færdige stems kan ikke slettes i selve værktøjet — kun via den generelle lageradministration (`PhoneStorageView`). Projektets sletteregel siger sletning ved elementet eller i navngiven administrationsvisning; den sidste del er opfyldt, men afstanden er unødig.

## 8. Låseskærm og Dynamic Island — det største visuelle hul
- Låseskærmen får kun tekst (titel/kunstner) uden cover (`MusicPlayer.updateNowPlaying` sætter 5 nøgler, ingen `MPMediaItemPropertyArtwork` i hele App/). Boardets udtryk er billedbåret; på låseskærmen er FadedAI-musik anonym.
- Dynamic Island/Live Activity findes slet ikke for musik. Maskottens musiktilstand (hovedtelefoner) findes kun inde i appen via statusboblen — og kun mens der faktisk spilles (`playing == true`); pauseret musik giver ingen musiktilstand.

## 9. Temaer Normal og Light
- Musikken respekterer paletten konsekvent (`MusicEdition.accent/surface`, `MusicBackdrop` → `FadedBackground`), og Normal bruger `MuseScene`-musikillustration i tom tilstand. Serif-titlerne i Normal/Light er et bevidst andet udtryk, men "Kø"-seriffen lækker også ind i Dark (se pkt. 2).
