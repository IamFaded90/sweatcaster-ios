# 11 · Privatlivsgennemgang — privat studie og rundens ændringer

## Udgangspunktet (kortlægningens §5-materiale — stærkt)
- **Kun i hukommelsen:** Private billeder lever udelukkende i hukommelsen under `fadedai-private://`-URL'er; intet skrives til disk i en privat session.
- **Face ID:** Adgang er låst med biometri (kun biometri-policy — se R3).
- **Auto-ryd:** Privat session ryddes automatisk, default **5 minutter**; udklipshåndtering er `localOnly` med 120 s levetid.
- **Ingen lækageflader i sessionen:** Ingen auto-gem til Fotos, ingen deling og ingen Live Activity for private jobs.

## Risici (uændrede af runden — Codex-opgaver i 08)
- **R1 — PC-ruten:** Vælger brugeren PC-vejen fra en privat session, sendes private referencer til PC'en; oprydningen på backend'en er kun best-effort. Runden har **ikke** lukket R1 (08, pkt. 9).
- **R2 — Resume-arkiv:** Slås auto-ryd fra, kan `PrivateStudioResume`-arkivet ligge **ukrypteret på disk**. Ikke lukket (08, pkt. 10).
- **R3 — Ingen passcode-fallback:** Biometri-policyen har ingen fallback; ved gentagne Face ID-fejl er der ingen anden vej ind. Ikke lukket (08, pkt. 11).
- **Ubekræftet:** Skærmbillede-beskyttelse i privat studie og ComfyUI-tempfiler på PC'en kunne ikke bekræftes i kortlægningen og er ikke påstået undersøgt i runden.

## Hvad runden ændrede — og de guards, der holder det privat
1. **Færdig-notifikation KUN ikke-privat** (`App/OfflineStudioImageProcessing.swift`): Kaldet er dobbelt-guardet med `!request.isPrivate && !privateSession`, og titlen er den faste tekst "Billedet er klar" — ingen prompt, intet billedindhold, intet filnavn fra brugeren (id'et er det genererede filnavn). Et privat job kan ikke notificere.
2. **Fjern baggrund i galleriet — deaktiveret i privat session** (`OfflineStudioGallery.removeGalleryBackground`): Funktionen har `guard !privateSession` både ved kald og efter det asynkrone Vision-kald, og menuen deaktiverer handlingen i privat session med en forklaringstekst. Årsagen er strukturel: galleri-resultatet gemmes på disk, og private billeder må kun leve i hukommelsen.
3. **Fjern baggrund fra forsiden — privat vej kun til hukommelsen** (`OfflineStudioImages.removeImageBackground`): I privat session læses input fra `privateImages`, resultatet gemmes med `storePrivateImage` (samme ikke-disk-vej som generering, inkl. sessions-tjek `isCurrentPrivateSession`), og metadata går til den transiente hukommelses-cache via `storeImageDetails` — ikke til en sidecar på disk.
4. **Reference fra Filer i privat session:** Originalen bevares som `StudioEditingPhoto` på telefonen med samme sessions-tjek som foto-vælgeren; intet skrives til disk.
5. **Fremviseren:** Private billeder får **ingen** Del/Favorit/Info-række (`selectedIsLibraryFile` kræver en rigtig fil i StudioImages-biblioteket), så der ikke opstår en delevej ud af den private session.
6. **Lumi → galleri er et bevidst, ikke-privat flow:** Lumi er ikke det private studie; "Gem i galleri" er en eksplicit brugerhandling med forklarende tekst, ikke en automatisk lækage.
7. **Egne stile** gemmes lokalt i AppStorage på enheden (kun navn + prompt-tilføjelse) og forlader ikke telefonen.
