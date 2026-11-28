# Fælles animation i landsbyen

Lokal ændring, 28. november 2026. Ingen push eller IPA er startet.

## I koden

- Landsbykortet bruger én beregning til stier, fart og figurernes gangretning. Figuren skifter retning ved pladsen; hastigheden ændres ikke blot fordi de to strækninger har forskellig længde.
- Figurerne er lidt større på kortet, og fodfæstet følger figurens størrelse. Cafépartnere vender sig mod hinanden.
- Find → Beboere → Følg i landsbyen følger den valgte beboer med kameraet. Stop-knappen bevarer udsnittet. Manuel flytning afslutter følgningen; kameraet holdes inden for kortet.
- Rummene har mere højde, navne ved figurerne og samme retningsstyring. De eksisterende personlige figurvalg og talevalg bevares.
- Kort og rum har et fælles lag med afdæmpede partikler. Regn følger kortets eksisterende regnindstilling. Effekten stopper ved pause, reduceret bevægelse og inaktiv app; den nedsætter opdateringsfrekvensen i strømsparetilstand.
- Mysteriet viser biografen, teknikrummet og caféen med de deltagende beboere. Undersøg åbner stedets spor; figurernes knapper åbner deres alibier. Oplæsning er slået til som standard, teksten og bevismappen kan foldes ud. Ingen mikrofon eller fri AI-dialog er tilføjet.
- Gemte sager beholder spor og alibier. Sidste rum gemmes uden automatisk at afsløre et spor. Afsluttede sager kan genåbnes, og en ny sag kræver et særskilt valg.
- Oplæsning anvender agentens valgte hentede stemme, iPhone-stemme eller PC-stemme. Manglende adgang giver en besked og synlig tekst. En valgt stemme erstattes ikke automatisk af en anden.
- Skift af rum afslutter den gamle lydscenes levetid. Tale stopper ved lukning eller baggrund.

## Afgrænsning

Dette bruger appens eksisterende spriteark, rumgrafik og taleafspiller. Bevægelse er spriteanimation og små native transformationer. Der er ikke indbygget nye Blender-rigs eller Godot.

Den efterfølgende del af samme lokale omgang tilføjer:

- InkJS 2.3.2 med to originale danske historier, Nattepremieren og Den forsvundne film. Valg, spor og konsekvenser gemmes efter hvert trin. Gamle mysteriesager kan stadig åbnes.
- Et bundlet Tiled-objektkort med døre, pladser og stier. Native Swift læser de relevante lag; koordinaterne ligger oven på den eksisterende isometriske grafik. Tiled-editoren er ikke indbygget i appen.
- Rhubarb 1.14.0 som valgfri PC-analyse af den syntetiserede tale. Tidsmærker følger afspillerens faktiske tid og styrer de eksisterende mund-/talebevægelser. Manglende hjælper eller timeout ændrer ikke selve lyden. På iPhone bruges fortsat eksisterende lokal taleanimation.

## Kontrolleret lokalt

- 17 landsbyrelaterede Swift/XCTest-tilfælde kørt i en netværksløs Linux-container: rutelængder, retning, uregelmæssige input, fodfæste, ældre saves, beviser, anklage, genåbning, Tiled-data og taletiming.
- Den faktiske bundlede Ink-runtime er testet i Node gennem begge historier og ved genoptagelse af hvert trin.
- Fire backendtests dækker taletiming, manglende hjælper, timeout og uændrede lyddata. En rigtig lokal Rhubarb-kørsel på en syntetisk 4,2-sekunders prøve gav 24 tidsmærker.
- Syntaksen i alle ændrede/nye Swift-filer kontrolleret.
- Xcode-projektets kildefiler og ressourcereferencer kontrolleret med verify_project.py.
- En fuld Apple SDK-kompilering, den faktiske SwiftUI-visning, lyd og billedhastighed på iPhone er ikke verificeret her.

## Prøve på iPhone efter et senere godkendt build

1. Følg en gående beboer, zoom, stop følgningen og flyt kortet. Undgå spring ud i tomme kanter.
2. Åbn caféen med flere beboere. Tjek personlige figurer, navne, størrelse og knapper.
3. Prøv pause, Reducer bevægelse, strømsparetilstand og baggrund. Bevægelse må ikke fortsætte skjult.
4. Åbn en tidligere gemt sag. Spor og alibier skal være bevaret.
5. Gå mellem rum, hør to beboere efter hinanden og stop midt i en replik. Den gamle lyd må ikke fortsætte.
6. Prøv en hentet telefonstemme uden PC og en valgt PC-stemme med og uden forbindelse. Ved manglende stemme skal teksten være tilgængelig.
