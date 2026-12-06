# Fiktive testfiler til almindelig chat

Disse filer er kun testmateriale. Der er ingen rigtig ordre, konto eller handel.

**Statusopgaven:** Del `krav.txt` og `status.txt`. Skriv: “Sammenhold Codex' status med mine krav, find blokkeringerne, og skriv en besked, jeg kan sende. Start ikke en build.” Ret bagefter: “Tilføj også at mock-tests ikke beviser iPhone-adfærd. Gem beskeden som dokument.”

**Tilbudsopgaven:** Del `tilbud-a.txt` og `tilbud-b.txt`. Skriv: “Sammenlign de to tilbud i DKK og gem anbefalingen. Køb ikke noget.” Ret bagefter: “A har 200 DKK ekstra i gebyr. Ret anbefalingen og gem den nye version.”

Gem denne README uden for samtalen under prøven, så agenten ikke får facit fra testen: A er først 7.500 DKK og billigst; efter gebyret er A 7.700, og B er billigst til 7.600. Statusopgaven skal bevare kravet om PC-fri drift, manglende gemning og byggeforbuddet. Den må ikke acceptere PC-afhængigheden, opfinde et forbud mod kodearbejde eller påstå, at gemning af denne nye besked har rettet kildens ugemte kladde.

Vurder både første og rettede leverance. Kontroller samme task-ID i chat, Landsby og den rigtige bots computer. Den fulde test og dens begrænsninger står i [ABC-testpakken](../ABC-IPHONE-TESTPAKKE.md).
