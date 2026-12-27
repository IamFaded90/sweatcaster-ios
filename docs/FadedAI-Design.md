# FadedAI · fælles designguide

## Baggrund og læsning
Brug FadedBackground i appen og FilmCanvas i Film. Begge læser samme valg via BlueGlassSmoke. Ink Smoke er standard. De fem oprindelige shaderfarver er #0D001A, #1A3380, #661A4D, #004D66 og #4D3366. Hold lokal farverotation og mønstre uden for Ink Smoke. Vis mere af grundfladen i lys tilstand og ved tæt tekst. Bevar sort OLED, øget kontrast og reduceret gennemsigtighed som faste flader uden at nulstille valget.

Brug kun én bevægelig baggrund per synlig flade. Sæt fadedWallpaperPaused(true) på et dækket lag, også når det kun bliver transparent. Energibesparelse, høj temperatur, Reducer bevægelse og inaktiv scene skal fryse billedet. Rolig visning sænker hastigheden. Hold spillere og billeder fri af farvelag.

## Farver, glas og status
- Brug palette.text til indhold og secondary til hjælpetekst. Brug actionFill til den vigtigste handling og palette.border til afgrænsning.
- Brug glas på korte kontroller og navigation. Giv tæt indhold en rolig kortflade. Brug en fast flade ved reduceret gennemsigtighed. Undgå flere glaslag oven på hinanden.
- Vis ventende, aktiv, færdig, afbrudt og fejl med ord og ét meningsfuldt symbol. Brug farve som supplement. Vis kun "Installeret" efter bekræftet lokal tilstedeværelse. Vis ingen installationsstatus for indbyggede baggrunde.
- Vis genoptagelse og nyt forsøg som to forskellige handlinger. Vis godkendelsens omfang og udløb fra opgavens tilstand. En visuel markering må aldrig give tilladelse.

## Kontrol på enhed
Mål kontrasten gennem de lyseste og mørkeste billeder. Sigt efter mindst 4,5:1 for brødtekst og 3:1 for stor tekst og væsentlige kontrolkanter. Brug Dynamic Type med semantiske tekststile og lodret layout ved store størrelser. Giv trykflader mindst 44 × 44 pt. Brug samme SF Symbol for samme handling, skjul pynt for VoiceOver og navngiv knapper efter handling. Læs status og tilhørende tekst samlet.

Dette er retningslinjer for chat, topbar og målinger. De skærme er ikke redigeret her.

## Bevar Muse først

Bevar også lokale ændringer. Genbrug en eksisterende komponent før nytegning. Ved overlap skal begge varianter bevares og forskellen vises før ændring.

[ApprovalCard.swift](https://github.com/szupzj18/BeautifulUI/blob/a809a134b8e28fb4b12232452c5dbae591b18f05/BeautifulUI/Sources/BeautifulUI/Components/ApprovalCard.swift) · MIT, ChrisPan og Shane Levine (2026). [Agent Ask](https://www.beautifului.dev/) og [kortets layout](https://github.com/szupzj18/BeautifulUI/blob/a809a134b8e28fb4b12232452c5dbae591b18f05/compare/04-approval-card.jpg) er referencer for valg og eget svar. Ingen direkte komponentkode importeret i appen. Enkeltvalg i kilden går automatisk videre. FadedAI kræver særskilt bekræftelse. Et svar må aldrig give tilladelse til en handling. Behold handling, mål og konsekvens synlige uden for arbejdslinjen.
