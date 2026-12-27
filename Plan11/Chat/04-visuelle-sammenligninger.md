# Plan 11 · Chat — 04 Visuelle sammenligninger

## Skitser fra fase 1 (godkendt af brugeren 2026-12-27)

- `04-foer-efter/skitse-1-chat-composer.webp` (lokal leveringsmappe) — chatforside/composer i Dark: én slank glaskort-række over skrivefeltet (modelchip til venstre, ydeevne som reelt tal), segmenteret glas-pille iPhone/PC/Cloud låst øverst, så beskeder ruller under den.
- `04-foer-efter/skitse-2-status-lang-opgave.webp` — statuskort + Live Activity ved lang opgave.

Begge skitser er kontrolleret mod de faste regler: maskot KUN i Dynamic Island, ingen hjørne-badge, Hjem i midten af docken (Chat, Arbejde, Hjem, Skab, Mere). Tal på skitserne (fx 62 %, 42 tok/s) er illustrationer — appen viser kun ægte målinger.

## Hvad der blev bygget i forhold til skitserne

| Skitse-element | Bygget i fase 2 | Hvor |
|---|---|---|
| Slank composer + kildevælger som inset med scroll-under | Ja — nu i ALLE temaer (før kun faded) | ChatView `chatColumn` (Hold B) |
| Samme dybdestyring overalt | Ja — Øko/Auto/Dyb-knappen viser altid alle tre valg + aktuel værdi med rigtigt navn; 6-niveau-dubletterne uden for faded er fjernet som visning (brugerens gemte valg skrives aldrig af visningen) | ChatComposer + PCModelsView (Hold B) |
| Måler kun med ægte tal | Ja — faded-temaporten på ChatSampleMeters fjernet; måleren vises kun ved telefon-kilde + reel GGUF-prøve | ChatView (Hold B) |
| Statuskort ved lang opgave i tråden | Ja — plankort med tjekliste fra `workTimeline`, aktuel fase, "Stop og gem" | ChatComponents `ChatAgentPlanCard` (Hold F) |
| Godkendelse som kort i tråden i stedet for rå JSON | Ja — nøglefelter med danske navne; sideforslag (create_page/update_page) får "Se handling" til detaljen i stedet | ChatComponents `ChatAgentApprovalCard` (Hold F) |
| Fejlkort med sikker "Prøv igen" | Ja — kun ved `retryableRead` (replay-sikre læsninger); ellers ærlig tekst uden knap | ChatComponents `ChatAgentErrorCard` (Hold F) |
| Maskot kun i Dynamic Island | Ja — figuren fjernet fra statusboble og svar-portræt; portrættet er nu det neutrale `FadedArtwork(.mark)` | FadedVisualRound + ChatMessageRow (Hold E) |
| Sovende på Island ved PC-offline | **Nej** — tonen `.offline` er koblet på ægte signaler i appen (tekst + zzz-ikon), men ContentState har intet maskotfelt; Island-kobling er Codex-opgave (08) | BotComputerView + ChatView (Hold E) |

## Før/efter i ord (ingen enhedsskærmbilleder — intet er kompileret)

- **Historik:** før: kun "ryd alt". Efter: pr.-samtale-menu med Omdøb + Slet med bekræftelse og ærlig omfangstekst.
- **Beskedmenu:** før: "Redigér" lagde kun en kladde. Efter: "Redigér og send igen" (ægte), "Brug som kladde" (ærlig navngivning), "Regenerér svar" (ægte, samme model/kilde).
- **Hukommelse:** før: tre adskilte lagre i tre skærme + to tonesystemer, der kunne modsige hinanden. Efter: én flade "Hvad ved min bot om mig?", private noter aktive i almindelig chat, ét tonevalg skrevet igennem til begge systemer.
- **Medier:** før: miniplayer skjult i chat; revisioner forlod tråden via sheets. Efter: miniplayer synlig i chat (undtagen Noter), "Ret i chat" på sangkort, "Redigér i Klip" på video i tråden.
