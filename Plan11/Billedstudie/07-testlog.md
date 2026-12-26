# 07 · Testlog

## Det ærlige tal: 0 tests kørt

- **0 enhedstests kørt. 0 builds. 0 enhedstests på fysisk iPhone.**
- Runden er skrevet og gennemlæst (se selvkritikken i 12 med signatur- og parenteskontrol), men **intet er kompileret**. Enhver påstand om, at koden bygger eller virker på enheden, ville være et gæt.
- Det gælder alle tre hold (A/B/C) og rettelsen `c335f95`.

## Konkrete iPhone-scenarier til første enhedstest (prioriteret)

1. **Forside:** Åbn Billeder-fanen → vises `studioHomeFront` med 8 fliser + Seneste (kun når `!idleAsleep`)? Virker hver flise: Skab (fokus til prompt), Redigér (seneste billede som reference), Reference fra Fotos, Variationer (4 stk.), Forstør til 4K, Fjern baggrund, Mine billeder, Favoritter?
2. **Stilvælger:** Alle 19 stile kan vælges/fravælges; "Foto:"-prompter fra før runden genkendes stadig (alias); egen stil kan gemmes, vælges og slettes — og sletning fjerner også præfikset fra en aktiv prompt.
3. **Beskrivelsesbygger:** Vælg motiv+lys+vinkel → "Byg beskrivelse" → teksten lander synligt i promptfeltet inkl. stilens engelske tilføjelse; >2.000 tegn afvises med statustekst.
4. **Reference fra Filer:** Importér et billede fra Filer i normal og i privat session; i privat session skal originalen bevares som `StudioEditingPhoto`, og intet må skrives til disk.
5. **Færdig-notifikation:** Generér et billede i normal session med appen i baggrunden → notifikation "Billedet er klar" uden prompttekst. Gentag i **privat** session → **ingen** notifikation må komme.
6. **Galleri-søgning:** Søg på et ord fra en prompt, et tag og et modelnavn; ryd via "Ryd filtre" i tom-tilstanden. Sortér Nyeste/Ældste/Model og kontrollér rækkefølgen.
7. **Fjern baggrund (galleri + forside):** Resultatet er et **nyt** billede med tagget "baggrund fjernet"; originalen er uændret. I privat session er galleri-handlingen deaktiveret med forklaring; forsidens private vej gemmer kun i hukommelsen.
8. **Fremviser:** Åbn et biblioteksbillede → Del/Favorit/Info virker; favorit afspejles i galleriet (samme sidecar). Åbn et privat billede → ingen Del/Favorit/Info-række.
9. **Lumi:** Lav et mode 1-billede → "Gem i galleri" → billedet findes i galleriet med prompt/model og tagget "Lumi"; knappen er deaktiveret bagefter; scratch-kopien slettes stadig ved Lumi-luk.
10. **Værksted:** Generér på telefon med negativ prompt → sidecar indeholder prompt/negativ/seed/model; generér via PC → ærlig tekst om negativ prompt, og metadata uden seed/model.
11. **Register:** Åbn "Alle billedmodeller" uden PC (status = ikke tjekket/ingen forbindelse), med PC (katalogstatus), og kontrollér RealVis-rækkens "bekræftes først ved generering" + FLUX-rækkernes negativ-advarsel. Ingen hastighedstal må stå nogen steder.
12. **Regression:** Eksisterende flows uændret — kø/stop under generering, maske-redigering, før/efter, privat auto-ryd efter 5 min, downloads af billedmodeller.
