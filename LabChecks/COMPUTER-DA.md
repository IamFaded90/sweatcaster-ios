# Bottens computer og udvidelser i FadedAI Test

## Det kræver én gang en opdateret PC og en opdateret testapp

Denne gennemgang ændrer kildekoden lokalt. Den installerer ingen tjenester. Windows-appens Modelcenter og PC’ens sædvanlige backend skal begge have de nye moduler. Brug backend-miljøets eksisterende Python og afhængighederne i `backend/requirements-lab-computer.txt`. Uden `cryptography` afvises parring. Uden `qrcode` kan den private engangskode indtastes manuelt med samme kryptering. PC’ens normale parringstoken skal have mindst 20 tegn.

### Genbrug en computer fra FadedAI

1. Lad den oprindelige FadedAI være installeret. Start den opdaterede PC-tjeneste og Docker Desktop. Test bruger samme PC-parring og port 8765. Den almindelige QR-kode giver adgang til hele PC-tjenesten og vælger intet skrivebord. Test har sin egen engangskode.
2. Åbn botprofil → Computer i FadedAI Test, og find testbottens otte tegn øverst. På Windows åbner du Modelcenter → FadedAI Test → **Find eksisterende computer**. Kontrollér PC’ens foreslåede adresse, vælg mellem lokalt net og Tailscale eller indtast adressen selv. Skriv testbottens otte tegn.
3. Vælg den oprindelige bots skrivebord ud fra dets ID og antal filer og opgaver. Hvis du er i tvivl, kan du fra en anden bots fil i den gamle app åbne **Del med en anden bot** og sammenligne navnet og de første seks tegn. Luk igen uden at dele. Vælg kun et entydigt match.
4. Vælg **Brug dette skrivebord**, bekræft på PC’en og scan den nye kode på iPhone inden fem minutter. Alternativt kan du indtaste engangskoden. Kontrollér skrivebordets ID på begge enheder. En anden testbot skal afvises.
5. Se status, og sammenlign en kendt fil med den gamle app. Start kun skrivebordet, hvis du ønsker det. Det er samme computer med de samme åbne logins. Interaktion på skrivebordet påvirker begge apps. Test sætter ikke den gamle computer i dvale.
6. Opret et fiktivt notat i Test, kør en opgave på det og genåbn profilen. Kontrollér resultatet. Slet kun testresultatet og notatet. Den gamle bots filer skal stadig være der. Ved **Fjern kun testparring** bevares alle filer, opgaver og hele Docker-miljøet. Ved fjernelse fra Windows skal du også vælge **Glem PC på iPhone**.

### Separat testcomputer med PC tændt

1. Åbn Modelcenter → FadedAI Test på Windows. Indtast PC’ens lokale IPv4- eller Tailscale-adresse. Vælg **Ny testcomputer** for at få et særskilt, tomt miljø. Behold koden privat.
2. Gå til botprofil → Computer → Bottens computer på PC i testappen. Scan QR-koden eller indtast adressen og de otte grupper med fire tegn. Tillad lokalnetværk. Koden gælder i fem minutter og bruges én gang. Opdatér status i Modelcenter og sammenlign parringens første otte tegn med telefonen.
3. Tilføj en offentlig HTTPS-adresse til MCP eller OpenAPI i Modelcenter. Kontrollér formatet og udgiv lokalt. Vælg **Vis forbindelsespakke fra PC** på iPhone, gennemgå adresserne og importér forslagene. Kontrollér adgangen under Forbindelser. Udgiv en ny version, gendan den forrige og prøv at fjerne en enkelt version. En gendannelse på PC’en ændrer ikke allerede importerede oplysninger på iPhone.
4. Prøv den lokale ordtæller i Modelcenter. Vælg **Test og aktivér**. Opdatér status på iPhone, skriv tre ord i opgavefeltet, og tæl dem. Tjek antal kald og svartid i Modelcenter. Fjern værktøjet. Et nyt kald gennem den gamle liste skal afvises.
5. Hvis du vil bruge en allerede gemt NVIDIA- eller OpenRouter-nøgle, godkender du den på PC’en for præcis den parrede bot. Vælg **Hent nøgle** i dens profil inden to minutter. Gentag uden ny godkendelse og kontrollér afvisningen. Kontrollér nøglen under Cloud, hent modeller og gem et aktivt valg. Andre bots skal være uændrede.
6. Docker-funktionerne kræver Docker Desktop og det eksisterende AIO-image. Start computeren og vælg **Overtag skrivebordet**. Afprøv tryk, tekst, Enter, rulning og pause. Vis CPU og RAM. Ved **Åbn lokal browser** skal du selv se vinduet. Det kræver Playwright og Chromium med fungerende sandkasse i AIO-imaget. Containeren har ingen internetadgang. Forbindelsen bruger det eksisterende skærm- og input-API.
7. Gem en fiktiv tekst og bed PC-modellen opsummere den. Luk visningen og åbn den igen. Det seneste færdige resultat bliver automatisk sammenlignet med filen i det kørende miljø. Prøv også manuel kontrol, stop og genoptagelse. Efter 20 minutters inaktivitet uden livevisning eller opgaver skal miljøet stoppe inden næste minut.
8. Par en anden bot med en ny kode. Før deling må den ikke se første bots filer. Del kun det valgte resultat. Start en ny opgave hos modtageren på kopien. Gentagen deling af samme fil må ikke give dubletter.
9. Gem og gendan en tekstkopi. Tjek at eksisterende filer bevares. Windows kan eksportere de gemte tekster og resultater til en privat JSON-fil. Den er **ukrypteret**. Importér kun en kendt kopi i det valgte miljø. Browserlogin, kørende processer og hele Docker-volumener følger ikke med.
10. Prøv **Glem PC på iPhone** og derefter **Forny parring** ved samme bot på PC’en. Kontrollér, at den nye parring viser de samme filer. En kode til fornyelse må kun virke for den oprindelige bot. Den gamle parring og ventende nøgleoverførsel skal være ugyldige bagefter.
11. Brug kun en særskilt testbot til sletning. **Slet denne bots computer** fjerner dens Docker-miljø, filer, historik, kopier og parring. **Glem PC på iPhone** fjerner kun parringen lokalt. I Windows kan en forældet parring tilbagekaldes og dens data slettes særskilt. Fjern kopierede nøgler på iPhone under Cloud og egne eksporter i Filer eller Stifinder.

### Med PC slukket

- Åbn en allerede godkendt internetforbindelse direkte på telefonen. Brug Wi-Fi eller mobildata. En tjeneste der selv ligger på PC’en kan ikke nås.
- Afprøv en godkendt cloudmodel og kontrollér hvilken udbyder der svarer. PC’ens Docker, lokale MCP-værktøjer, nye nøgleoverførsler og synkronisering kræver PC’en.
- Kontrollér at en utilgængelig PC giver en fejl og at den lokale model stadig kan anvendes. Ingen opgave må automatisk flyttes til en anden udbyder.

## Afgrænsning

Lokale værktøjer er to afgrænsede funktioner med MCP-kald i samme proces. Der er ingen vilkårlig installation af programmer eller publicering af Docker-porte. Automatisk kontrol sammenligner filens bytes. Den vurderer ikke faglig korrekthed. Fildeling er en udtrykkeligt valgt kopi. Der er ingen automatisk koordinering mellem botcomputere.

De automatiserede prøver i `backend/test_lab_computer.py` bruger en lokal FastAPI-testklient, opdigtede nøgler og den eksisterende simulerede Docker-runtime. `LabComputerChecks.swift` tjekker adresseformat, kode og udløb. Fysisk iPhone, Keychain, eksisterende konti, fremvisning af QR-koden i Windows og rigtig Docker-afvikling kræver særskilt afprøvning.
