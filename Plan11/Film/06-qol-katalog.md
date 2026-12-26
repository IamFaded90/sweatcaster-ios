# 06 — Quality of Life-katalog (34 punkter)

Status: ✅ implementeret i denne runde · ➡️ Codex-opgave (08) · 💡 forslag, ikke bygget.

## Færre tryk og hurtigere vej

1. ✅ "Afspil næste usete episode" som primær knap på seriedetaljer (før: passiv tekst).
2. ✅ "Tilføj til kø" direkte på videokortets contextMenu.
3. ✅ "Spil næste fra køen" som én stor knap i Videoer.
4. ✅ Automatisk berigelse ved tilføjelse — sparer det manuelle detaljesheet-besøg.
5. 💡 "Fortsæt" øverst på Overblik med ét-tryks genoptag inkl. rutevalg husket pr. titel.
6. 💡 Langt tryk på et filmkort = føj til Min liste (i dag: flere trin via sheet).
7. 💡 Seneste søgninger som chips under søgefeltet på Overblik.

## Afspilning og fjernbetjening

8. ✅ Spor-menu med navngivne sprog i stedet for første-spor-toggle.
9. ✅ Resttid og "Slutter kl. HH:mm" på fjernbetjeningen.
10. ✅ Betjeningslås mod lommetryk (langt tryk låser op).
11. ✅ −10 sek. ved genoptag, så man ikke mister konteksten.
12. ✅ Hastighedsmenu på telefonen (0,5–2×).
13. ➡️ Auto-næste episode med nedtælling på TV (kræver serie-model, K1).
14. ➡️ Skip intro, hvor en markørkilde findes (M3) — loves ikke uden data.
15. 💡 Dobbelttryk på fjernbetjeningens kanter = ±30 sek. (i dag kun ±10-knapper).
16. 💡 Lydstyrke-trin på fjernbetjeningen viser numerisk niveau ved ændring.

## Fremdrift og hukommelse

17. ✅ Episode-adskilt fortsæt via `episodeID` ved LOAD (K3).
18. ✅ Aktiv-afspiller-markering ryddes ved stop (M7-del).
19. ➡️ Én fremdriftskilde på tværs af se-liste, resume og pakke (M2).
20. ➡️ Auto-"set" ved ≥90 % set på en episode (kræver M2).
21. 💡 "Start forfra" pr. titel i fortsæt-rækken (i dag kun globalt i Indstillinger).

## Data og oprydning

22. ✅ "Ryd historik" og "Nulstil fortsæt-positioner" med scope-tekst (M8).
23. 💡 Slet enkelt historik-element med swipe (i dag: alt eller intet; historiklisten er `allowsDelete: false`).
24. 💡 Lageroversigt i Indstillinger: antal historikposter og gemte positioner før sletning.
25. ➡️ Slet/omdøb `DemoMovie.swift` og død `latest(filmID:)`-overload (M7-rest).

## Søgning og opdagelse

26. 💡 "Vis flere" i `FilmLaunchPanel` (i dag maks. 6 kandidater uden vej videre).
27. 💡 Vis resultatantal ved søgning i stedet for tavs trunkering ved 20.
28. 💡 Genre-chips på Overblik, der genbruger sitesøgnings-skabelonerne.
29. 💡 Plakat-forhåndsvisning på søgeresultater via det eksisterende `FavoritePreviews`-mønster.

## Fejlbeskeder og ærlighed

30. ✅ Uærlig status i sporvalg rettet: ukendt spor-id melder nu "findes ikke længere" i stedet for "valgt" (selvkritik-fund, 10).
31. 💡 Fejl ved mistet Cast-forbindelse skal tilbyde "Fortsæt på telefonen" direkte i beskeden (i dag: kun status-tekst).
32. 💡 `FilmAppSpeech`s 450-tegns loft skal vises, ikke kappe tavst.

## Tilgængelighed og ro (brugerens hovedpine)

33. ✅ Serif-titel fjernet i Dark (M1) — roligere og i designsproget.
34. ✅ Lås-knappen har VoiceOver-label + hint i begge tilstande; alle nye trykflader er ≥44 pt.
35. 💡 Reduceret bevægelse: Overbliks hero-animation bør respektere `accessibilityReduceMotion` eksplicit.
