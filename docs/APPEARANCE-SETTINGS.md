# Udseende · rettelser 29. november 2026

Lokale ændringer efter afprøvning af build 108. Ingen push eller IPA startet.
Brugerens billede viser baggrundsbevægelse slået fra; det beviser ikke en fejl
i selve shaderen. Gennemgangen fandt dog skjulte pauser, manglende nedarvning
og indstillinger, der kunne modarbejde hinanden.

## Ændringer

- Baggrundens blå røg har tydeligere bevægelse og kontrast. Opløsningen er
  fortsat begrænset til 240 pixels i bredden og højst 12 opdateringer/sekund.
- Ekstra rolig bevægelse gør røgen langsommere (35 % hastighed, 8 opdateringer/
  sekund), frem for at stoppe den. Andre eksisterende pynteanimationer dæmpes
  fortsat af denne indstilling.
- Samme bevægelsesregel bruges af shaderen og status i Indstillinger. Status
  forklarer stop ved iOS Formindsk bevægelse/gennemsigtighed, energibesparelse
  eller varme. Baggrundstid tælles ikke med, og pause/hastighedsskift nulstiller
  ikke animationsbilledet. Brugeren skal stadig selv slå bevægelse til.
- Valgte baggrundsmønstre skjuler ikke længere røgen i appen og Musik.
  OLED-baggrunden forbliver sort. Film følger også OLED, når Film er sat til
  Følg appen; Films særskilt valgte lyse/mørke udseende bevares.
- Skrifttypevalg ligger uden for præsentationerne, så indstillingsark og
  andre ark arver det. Almindelig brødtekst og musiktitler overstyrer ikke
  længere valget; kode og tal kan stadig bruge monospace.
- Tekststørrelsen får synlig etiket og værdi samt et eksempel på siden.
  Ugyldige gemte værdier falder tilbage til iPhones tekststørrelse.
- Følg system følger nu systemet også med OLED valgt. Det gamle Dag-tema
  migreres til Faded + Altid lys, med respekt for et eksplicit mørkt valg.
- Hold skærmen vågen styres ved appens rod og nulstilles ikke af, at en
  visning dækkes af et fuldskærmsark. Brugerindstillingen gælder kun, mens
  appen er aktiv; igangværende opgavers eksisterende låse bevares.
- Genaktivering af Husk seneste fane gemmer den aktuelle fane. Deaktivering
  nulstiller den gemte startfane til Hjem.
- Chat-svar, landsbyens afslutninger og QR-parring respekterer nu haptikvalget.
  Selve ændringen af haptikvalget udløser ikke længere navigationsvibration.

## Gennemgået uden ændring af funktionen

Kompakte klipkort og Vis kliplængde bruges i Video Studios klipvælger.
Vis jobdetaljer styrer detaljer i jobs. Siden forklarer nu denne afgrænsning.
Vis værktøjsstatus og Læs chatsvar op anvendes i den almindelige chat;
agenternes egne stemmevalg bevares. Personlig stemme kræver fortsat iOS-adgang
og en færdig personlig stemme på enheden.

## Kontrol og næste enhedstest

Fem portable test af bevægelsesregler og tidsforløb bestod med Swift 6.2.1.
Swift-syntaks, Xcode-projektreferencer og diff-kontrol bestod lokalt.
Der er suppleret Apple-tests for tema, migration og tekststørrelse, men de er
ikke kørt på Windows. Ingen Metal-kompilering eller visuel iPhone-test er udført.

Ved næste autoriserede IPA: slå bevægelse til/fra, prøv rolig bevægelse og iOS
bevægelses-/strømvalg, skift tema og skrift med Indstillinger åben, prøv den
største tekst, og kontroller skærmlås hen over et fuldskærmsark. Tjek genstart
med/uden husket fane, vibrationer med haptik slået fra samt Video Studios tre
valg med faktiske klip og jobs. Films eget udseende skal også kontrolleres.
