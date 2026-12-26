# 03 — Før- og eftervurdering: Film og TV

Score 0–100 pr. side. Vurderingen samler Plan 11's 10 kriterier (designlighed,
billedkvalitet, proportioner, brugervenlighed, funktionalitet, navigation,
animation, tilgængelighed, hastighed, sammenhæng) i ét tal pr. side med begrundelse.

**Metode-forbehold:** Alt er statisk kodevurdering mod det godkendte board.
Kriterierne *animation* og *hastighed* kan ikke måles uden en kørende app;
de er vurderet ud fra kodens struktur og markeret som foreløbige.
Ingen side får en endelig karakter før fysisk iPhone-test.

| Side | Før | Efter | Begrundelse (kort) |
|---|---:|---:|---|
| Overblik / filmforside | 72 | 84 | Først: velfungerende hylder på ægte data, men designø i pakken (M5). Med Cinejoy-fasen (11): levende Cinejoy-hero og sektionsrækker, provider/genre-chips og nye bibliotekskort i stedet for site-screenshots. Ikke enhedstestet. |
| Browser | 66 | 74 | Før: ingen hastighed, kun sidens egen afspiller. Efter: hastighedsmenu 0,5–2× ved PiP-knappen. Seek på telefonen mangler stadig (K5-rest). |
| Videoer | 62 | 79 | Før: køen var død kode (K2) — en solgt funktion uden knap. Efter: kø forbundet med tilføj/fjern/"Spil næste". |
| TV-fjernbetjening | 64 | 82 | Før: kun første-spor-toggle, ingen lås, ingen resttid (K4). Efter: fuld spor-menu med sprogvalg, betjeningslås, resttid + "Slutter kl. HH:mm". |
| Filmdetaljer | 72 | 75 | Uændret UI, men datagrundlaget løftes: berigelse sker nu ved tilføjelse (M6), så flere detaljer er reelt udfyldt. |
| Seriedetaljer | 68 | 80 | Før: næste episode var passiv tekst. Efter: primær `FadedPrimaryButton` "Afspil S… E… · titel" med eksisterende åbningslogik; episoder hentes automatisk ved tilføjelse. |
| Min liste | 74 | 74 | Solid hylde med ægte data; ikke rørt i denne runde. |
| Tilføj titel | 60 | 78 | Før: titel skulle beriges manuelt bagefter i et andet sheet (M6). Efter: automatisk TVmaze/Wikipedia-berigelse efter gem, uden at blokere posten. |
| Filmven | 69 | 72 | Død `release(playerID:)` nu forbundet (M7) — aktiv-markering ryddes korrekt ved stop. |
| Indstillinger | 58 | 81 | Før: filmdata kunne slet ikke slettes — brud på repoets sletteregel (M8). Efter: to slettehandlinger med præcis scope-tekst og bekræftelse. |
| Fortsæt | 66 | 74 | Før: `episodeID` var altid `nil` ved egen afspilning (K3), så fortsæt ikke kunne skelne episoder. Efter: episodeID skrives ved LOAD. |
| **Gennemsnit** | **67** | **78** | Afrundet. De to nye flader fra Cinejoy-fasen (biblioteksprofil 80, Cinejoy-detalje 78) er vurderet i 11 og ikke regnet med her. |

## Hvad tallene ikke dækker

- Ingen af siderne er set på en enhed. Glas, blur, animationer og trykfølelse
  kan først bedømmes der.
- De strukturelle loft skyldes K1 (serie-model), M2 (fremdriftskilder) og
  M5 (designø) — alle Codex-opgaver i 08. Uden dem kan området ikke nå 95,
  uanset UI-polering.
- Forsiden (Overblik) blev løftet i Cinejoy-fasen sidst i runden (11);
  dens score hviler på et webview-udtræk, der først kan bekræftes på en enhed.
