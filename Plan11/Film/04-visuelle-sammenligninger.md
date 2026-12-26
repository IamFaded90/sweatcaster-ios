# 04 — Visuelle sammenligninger

## Billeder (ligger lokalt, pushes ikke til GitHub)

Mappe: `~/workspace/fadedai-plan11-levering-film/04-foer-efter/`

| Fil | Viser |
|---|---|
| `efter-filmforside.webp` | Forsiden i godkendt Dark-design: stor fremhævelse, hylder med plakater, glas |
| `efter-filmdetalje.webp` | Detaljeside: baggrundsbillede der flyder ind i baggrunden, plakat, handlinger uden kasser-på-kasser |
| `efter-serieside.webp` | Serieside: sæsonvælger, episoder med miniaturer, næste-episode-knap |
| `efter-tv-fjernbetjening.webp` | TV-fjernbetjening: glaskontroller, spor-menu, resttid |
| `media-generation-…-b33831ad-….webp` | **Cinejoy-forsiden (brugerens godkendte designreference):** hero med "#2 på Cinejoy i dag", provider-chips, Fortsæt med at se, Top 10, Trending — det er denne forside, Cinejoy-profilen i 11 er bygget efter |
| `media-generation-…-ba45e558-….webp` | **Browser-fanen (designreference):** glas-adressepille med cinejoy.pk, flydende værktøjslinje med PiP, hastighed (1×) og afspil på telefon |
| `media-generation-…-386e038a-….webp` | **Videoer-fanen (designreference):** Køen øverst med "Spil næste fra køen", Mine videoer med "+ Kø" og fremdriftslinjer |
| `media-generation-…-f1dc6123-….webp` | **TV-fanen (designreference):** "Stue TV · Forbundet", stort artwork-kort, "Slutter kl. · min tilbage", ±10 sek., lydstyrke, "Lyd og undertekster", lås |

**Ærlighed om billederne:** De er designillustrationer genereret i boardets stil
med eksempel-plakater. De er ikke screenshots og ikke appens data. De viser
retningen, koden skal ramme — ikke et målt resultat.

## "Før" — beskrevet fra koden (ingen screenshots findes)

- **Forside før:** Pakkens Overblik er en funktionsdygtig, men flad hylde-liste
  i pakkens eget `Style`/`FilmTone`-system, som ikke følger værtens palet (M5).
- **Detalje før:** Detaljesheet i App'ens se-liste med sektionslister;
  baggrundsbillede fylder ikke fladen, og data (episoder/spilletid) mangler ofte,
  fordi berigelse krævede et manuelt tryk (M6 — rettet ved tilføjelse).
- **Serie før:** Næste episode var en passiv `LabeledContent`-række
  ("Næste usete: S… E… · titel") uden handling. Nu en primær afspil-knap.
- **Fjernbetjening før:** Transport + volumen + én toggle-knap
  "Slå undertekster til / fra", som altid valgte første spor (K4).
  Nu: spor-menu med navngivne sprog, betjeningslås, resttid og sluttidspunkt.

## Hvad der mangler til ægte sammenligning

Før/efter-screenshots fra en kørende app på iPhone. Det kræver build +
enhedstest hos Codex og er den eneste måde at dokumentere glas, animationer
og proportioner reelt.
