# Sangstudie · lokal status

## Remix og stilforslag · 29. november 2026

Kodet lokalt til næste godkendte IPA og PC-opdatering:

- Stilfeltet viser forslag i grupperne Genre, Melodi, Stemning og Instrumenter. De vælges lokalt uden modelkald. Et delvist genrenavn fuldføres; øvrige valg føjes til brugerens tekst. Grænsen på 1.500 tegn bevares uden at skære brugerens tekst af.
- Den eksisterende promptuddybning genkender nu også bl.a. R&B, afrobeats, drum and bass, country og reggaeton samt flere melodibeskrivelser. Kombinationer kan indeholde flere genrer. Angivet tempo, ingen trommer, ingen bas og ingen omkvæd respekteres som før.
- Remix har valgene Behold teksten og Ny sangtekst. Et tomt felt med Behold teksten stopper med en forklaring, i stedet for at skrive en ny tekst. Gemte FadedAI-sanges tekst kan genbruges gennem favoritvalget. Den kan stadig rettes manuelt.
- En importeret originals tekst kan forsøges genkendt med en allerede hentet Whisper-talemodel på iPhone. Lyden læses i stykker på højst 30 sekunder, med annullering og en RAM-kø før ACE indlæses. Resultatet skal gennemgås; sanggenkendelse kan være upræcis. Der hentes ingen talemodel automatisk.
- Remixets lighed med originalen styres nu fra appen. PC modtager `audio_cover_strength`; den lokale pipeline bruger den tilsvarende overgang fra kildebetingning til fri generering. Standard er 0,8. Det er en modelindstilling, ikke en målt procentvis lydlighed.
- Sang B kan vælges som separat, højst 30 sekunders stilreference. Sang A sendes som `src_audio` og B som `reference_audio`. Begge ruter bruger private filkopier og bevarer originalerne. B deler motorens klangindgang med egen stemme, så disse to valg kan ikke anvendes samtidigt.
- Backend gemmer og validerer B, inkluderer den i jobbets identitet og sletter jobkopien sammen med sangjobbet. Gamle job uden de nye felter kan stadig læses. PC-kataloget annoncerer understøttelse, så appen ikke sender de nye remixvalg til en gammel server uden forklaring.

Kontroller: 18 portable Swift-tests for sangmodeller/prompt/lagring og 37 backendtests (inklusive API-ruten) bestået. Referenceplanen bestod 120 sammenligninger mod eksisterende testdata fra PC-handleren. De ændrede Swift-filer er syntakskontrolleret. Native AVFAudio-/SwiftUI-/MLX-typekontrol og de tilføjede Apple-lydtests kræver Apple SDK.

Der er ikke udført en ny hørbar prøve med to referencer eller tekstgenkendelse på iPhone. Et cover genfortolker vokalen; genbrug af den præcise originale vokal over et nyt arrangement er et særskilt Demucs-/mixforløb og er ikke implementeret af denne ændring. Ingen push, IPA-build eller opdatering af den kørende PC-server er udført i denne omgang.

## Lokale rettelser efter build 108 · 29. november 2026

### PC-sangmotor

ACE-Step-processen svarede på health, men modelindlæsningen var fejlet med
CUDA out-of-memory på 8 GB GPU. Startscriptet sætter nu både
`ACESTEP_OFFLOAD_TO_CPU=true` og `ACESTEP_OFFLOAD_DIT_TO_CPU=true`;
modeldele flyttes til GPU i de relevante generationstrin. Rettelsen er også
lagt i den installerede PC-genvej, og kun den tomme ACE-Step-kø blev genstartet.

Efter genstart og indlæsning blev én 30-sekunders instrumental bestilt gennem
FadedAIs parrede sang-API. Jobbet gik fra queued til rendering til completed,
og den færdige WAV kunne hentes gennem appens audio-endpoint. Første forsøg
efter indlæsning tog cirka 92 sekunder. Det er en faktisk PC-generation;
den dokumenterer ikke kvaliteten af vokal, remix eller iPhone-inference.

Appkoden starter nu et nyt jobnummer ved et brugerinitieret forsøg efter en
bekræftet fejl. Verserende jobs og mistede svar genbruger deres jobnummer, så
en netværksafbrydelse ikke i sig selv dublerer en sang. Sletning af det aktuelle
forsøg frigør kladden til et nyt job. Fejlen vises ved startknappen, som skifter
til “Start et nyt forsøg på PC”. Den portable suite består 14 tests, inklusive
gentagne forsøg og manglende kvittering; Swift-syntaks og projektstruktur er
kontrolleret. Disse UI-rettelser afventer næste autoriserede IPA. I build 108
kan en ændret sangtitel bruges til at sende et nyt forsøg efter en gammel fejl.

### Reference og inspiration på PC

To yderligere forsøg via den kørende, parrede PC-API brugte den genererede
testsang som faktisk WAV-reference: inspiration (`reference_audio`) og remix
(`src_audio`). Begge gik til completed og leverede 20 sekunders ikke-tom
48 kHz stereolyd, forskellig fra kilden. De gemte referencer var byteidentiske
med originalen. Med modellen indlæst tog forsøgene cirka 20 og 15 sekunder.
Det er en teknisk lyd-/rutetest, ikke en vurdering af kunstnerisk kvalitet.

Kodegennemgangen fandt en særskilt klientfejl: referencevalg var splittet i
en iPhone-fil og en PC-payload. Skift af udførelsessted kunne derfor miste den
valgte reference eller genbruge en ældre. Begge ruter bruger nu samme lokale
kopi. PC-payloaden klargøres fra kopien før afsendelse; udskiftning og sletning
rydder også payloaden. Manglende lyd stopper forsøget med en synlig fejl før
afsendelse. Den samme varighedskontrol bruges for begge ruter.

Apple-tests er tilføjet for referenceskift, bevaret original, cache/sletning
og utilgængelig lyd. Syntaks er kontrolleret lokalt, men AVFAudio-testene og
den konkrete fejl på brugerens iPhone er ikke reproduceret på Apple-hardware.
I build 108 kan brugeren vælge PC først og derefter vælge lydfilen på ny.
Klientrettelsen afventer en autoriseret IPA; ingen push eller build er startet.

Brugeren præciserede, at startknappen var deaktiveret. Den blev tidligere låst
af både formularfejl, manglende model og manglende PC-status. Nu er knappen kun
låst, mens skærmens eget arbejde kører. Manglende titel/beskrivelse åbner det
relevante felt; manglende remixlyd åbner filvælgeren. Modelklargøring og PC-status
har forklarende knaptekst og en faktisk handling. Andre hindringer vises ved
knappen. Der startes stadig ikke en sang med ugyldige oplysninger, og en
statuskontrol sender ikke automatisk et sangjob.

### iPhone og lydreference

Tekst-til-sang er brugertestet på iPhone, men remix og inspiration stopper
kort efter start. Beskeden om et muligt startet job var en generisk
chat-fallback; den fastslår hverken årsagen eller at et sangjob findes.
Den konkrete stopårsag er ikke reproduceret på Apple-hardware endnu.

- Sangfejl har nu særskilt visning for RAM, optaget motor, utilgængelig fil
  og ukendte lydfejl med fejlkode. Genereringsfejl logges uden lydindhold.
  Status og fejl vises ved startknappen, og Stop ligger uden for de låste input.
- Lydreferencer fra filvælgeren klargøres til en afgrænset lokal kopi ved
  valg. Den tidligere reference bevares ved mislykket import. Remixets
  varighed kontrolleres mod den læste lyd, før generation starter.
- Referenceforbehandling og lydværksted bruger nu interleaved WAV på disk
  med separate floatkanaler under behandling. Tidligere blev bufferformatet
  også brugt som filformat. Apple skelner mellem de to i
  [AVAudioFile](https://developer.apple.com/documentation/avfaudio/avaudiofile/init(forwriting:settings:commonformat:interleaved:)).
- Sangstudie og Lydværksted bruger nu appens fælles Skjul tastatur-knap
  ([implementering og teststatus](KEYBOARD-DISMISS.md)) og interaktiv lukning
  ved rulning. En gammel fremdriftsopdatering kan ikke overskrive et nyt forsøg.

Den portable SongStudioTests-suite og syntaks-/projektkontrol køres lokalt.
Apple-tests er tilføjet for lydkopiering, stereoformat og fejlbeskeder;
de kan ikke køres på Windows. Hørbart remix, inspiration, file-provider-adgang
og tastaturbetjening skal stadig verificeres på iPhone. Ingen push eller IPA
er startet i denne omgang.

## Historiske statusnoter

25. november 2026. Nedenstående afsnit beskriver tidligere arbejde og er
ikke den aktuelle teststatus.

## Aktuel status efter GitHub-build 94

Build 94 fejlede under Apple-kompilering af sangmotoren: Float16-indlæsning
var ikke kompatibel med Intel-simulatoren, og planlæggerens sprogliste manglede.
Begge er rettet i den lokale kode. Den faktiske konverteringsfunktion er
typekontrolleret på x86 med en isoleret Core ML/MLX-testfacade, og prøverne
dækker både tæt lagring og udfyldning mellem rækker og ydre dimensioner.
Dette er ikke en Apple-kompilering eller test af MLX på iPhone.

Et gammelt resume til modelhentningen kan nu starte den berørte fil forfra én
gang ved en udløbet adresse eller et vellykket, men ufuldstændigt svar.
Midlertidige serverfejl bevarer resume-data. Politikken og downloadkodens
Swift-typer er prøvet lokalt; den rigtige iPhone-download afventer.

Nye modelfiler kontrolleres mod udgiverens SHA-256, inden de installeres.
De 30 kontrolsummer er sammenlignet med GitHubs officielle udgivelser, og en
lokal prøve afviser en beskadiget fil med den korrekte størrelse. Filer fra
ældre installationer bliver fortsat kun kontrolleret for størrelse.

Sangstudiets PC-kode er aktiv efter genstart med kontrolleret tomme jobkøer.
Den parrede rute svarede, og en reel ti sekunders instrumental blev lavet og
hentet gennem den kørende FadedAI-server. Testlyden blev fjernet igen. Det
viser, at PC-ruten og motoren fungerer, ikke at iPhone-generering virker.
Gmail-listen og læsning af én mail er også prøvet gennem PC-serveren uden at
vise indhold eller sende mail.

iPhone-koden for sang, lydreference og remix er koblet sammen, inklusive en
ekstra, separat modelhentning til reference. Xcode/IPA, reel lyd, kvalitet,
egen sangstemme og hukommelsesforbrug er ikke verificeret på iPhone.

ACE-Step 1.5 beholdes. Windows bruger den officielle API; iPhone-koden bruger
den åbne 2B-konvertering fra [WhisperKit](https://github.com/yu314-coder/WhisperKit).
Nativepakken er ikke Argmaxs talegenkendelsespakke.

## På telefonen

Musik → Skab en sang eller et remix → Skab på denne iPhone. Modellen hentes
én gang (cirka 10 GB), derefter er ny sang/instrumental
lokal uden PC og internet. Filer indlæses i adskilte stadier. Der er stop- og
sletknapper; ingen automatisk modelindlæsning efter hentning eller appstart.
En kort stil som “hiphop” udvides med synlige musikdetaljer. Udvidelsen kan
slås fra og respekterer f.eks. ingen trommer, intet omkvæd og angivet tempo.
En tom sangtekst får et originalt forslag fra den valgte telefonmodel.

Denne native vej er **kodet, men endnu ikke Apple-kompileret eller kørt på
brugerens iPhone**. MLX 0.31.4 er valgt for den aktuelle værktøjskæde, mens
upstream bruger 0.31.6. Første Core ML-klargøring, RAM-top, korrekt lyd og
afbrydelse skal prøves på rigtig enhed. Foreløbig kræver generation forgrund.

Favorittens navn kan give stilinspiration efter research. Navnet er ikke
adgang til musikken. En valgt lydfil kan bruges som musik- eller stemmereference
også på iPhone efter særskilt modelklargøring; denne vej er endnu ikke prøvet
på enheden. Ingen skjult netværksfallback fra iPhone-valget.
Apple Personlig stemme er til tale og er ikke dokumenteret som sangstemme.
Der er endnu ingen prøve, der beviser brugerens egen sangstemme.

## På PC

Isoleret runtime: `F:/FadedAI/song-studio`, officiel ACE-Step v0.1.8,
revision `dce621408bee8c31b4fcf4811682eb9359e1bc94`, eget Python-miljø,
Torch 2.7.1 CUDA 12.8 og egne model/cache/tmp-mapper. Ingen eksisterende
FadedAI-service er genstartet eller udskiftet. API bindes kun til 127.0.0.1:8001.
Testopsætningen kørte uden LM-planner (`thinking=false`); højere kvalitet med
planlægger og egen stemme skal stadig vurderes med lytteprøver.

Backendtilføjelsen giver parrede, idempotente job, vedvarende status,
genoptagelse af kendt job uden genafsendelse samt hentning/sletning af lyd.
Usikker afsendelse bliver ikke automatisk gentaget. Midlertidig afbrydelse ved
polling beholder det kendte job. Kilden ændres aldrig.

Reelle lokale prøver lykkedes:

- Ny 30,0 sek. instrumental: 48 kHz stereo PCM16, RMS 0,1279, peak 0,8912.
- Remix af samme originale prøve: færdig WAV, trimmet med kort fade til de
  valgte 20,0 sek. Ingen løkke eller stilhed bruges til at forlænge korte svar.
- ACEs float-WAV konverteres til PCM16. Den første rigtige prøve fandt denne
  inkompatibilitet; rettelsen er dækket af en regressionstest.
- 13 Python-prøver for kø, lyd, afbrydelser, idempotens og sletning bestod.
- HTTP-rutetest med det eksisterende backendgrundlag bestod: parring,
  cachebeskyttelse, fejlagtigt input, samme anmodning og sletning.
- Swift-kontroller køres særskilt fra den manglende fulde Apple-kompilering.
  Derudover kontrolleres det præcise modelmanifest mod GitHubs udgivelsesfiler.
  41 app-modelprøver og 3 særskilte manifestprøver bestod efter rettelserne.
  App, tests og native kernel passerer Swift-syntakskontrollen. Projektet har
  780 konsistente Xcode-objekter. Disse kontroller validerer ikke Apple-kernen
  eller MLX 0.31.4 numerisk på iPhone.

Lokale lydprøver og logfiler ligger under ignoreret `build/phone-song-research`.
Ingen personlige optagelser, mails eller nøgler bruges i prøverne.

## Mangler før frigivelse

Apple-kompilering og reel native generation; lytteprøver, inklusive vokal;
eksakt kvalitet ved referencesang og egen optagelse; konfliktfri, gentagelig
start af PC-runtime via den eksisterende genvej; integrationstjek i den samlede
app. Den native tekst-til-musik-vej gør ikke native lydremix/voice conversion
færdig. Ingen påstand om fuld funktionslighed mellem iPhone og PC.

## Opfølgning · 25. november

Genoptagelse af en afbrudt modelhentning prøver nu et nyt downloadlink én gang,
hvis det gemte link er ugyldigt eller ikke længere kan genoptages. Kun HTTP
200/206 og den forventede filstørrelse accepteres. Filstørrelseskontrollen er
ikke en kryptografisk kontrolsum. Downloadkoden er typekontrolleret med en
lokal shim for Apples genoptagelses-API; selve iPhone-netværksflowet mangler.

Den færdige sang kopieres på disk uden først at indlæse hele WAV-filen i RAM.
En ny prøve kontrollerer indhold, at originalen bevares, og at en eksisterende
sang ikke overskrives. Ved skift mellem iPhone og PC beholdes valgte musik- og
stemmereferencer til PC-forløbet, indtil brugeren selv fjerner dem. De bruges
ikke fejlagtigt som reference i den nuværende telefonmotor. 119 portable Swift-
prøver består; appens native Apple-kompilering og iPhone-prøve mangler stadig.

Det nuværende Swift-port mangler både VAE-encoder og audio-tokenisering til
lydreferencer. Den undersøgte MIT-kandidat xocialize/mlx-ace-step-swift har
referencefunktioner til macOS, men dens dokumenterede cover-forbrug ligger på
cirka 15–18 GB på en Mac. Det er ikke en iPhone-måling og kan ikke antages at
passe i telefonens målte RAM-råderum. En reel iPhone-implementering kræver
separat port/konvertering, numerisk sammenligning og fysisk RAM-/lydprøve.

PC'ens eksisterende FadedAI-genvej er nu koblet til `tools/Start-SongEngine.ps1`.
Motoren starter uden at indlæse selve modellen, før en sang bestilles. Ved
prøven tog kold start længere end 45 sekunder; scriptet opdager den allerede
startende proces og starter ikke en ekstra. ACE-Step-sundhedssvaret blev læst,
og to gentagne startforsøg fandt den samme proces. Den installerede scriptskopi
og genvejens kald er kontrolleret; en fuld genstart via hele genvejen og ny
lydgenerering er ikke prøvet i denne opfølgning. En backup af den tidligere
startfil ligger ved siden af scriptskopien. Første egentlige bestilling afslørede,
at en kold modelindlæsning kan tage mere end den tidligere 60-sekunders
HTTP-grænse; backendkoden venter nu op til seks minutter på at få job-ID'et,
mens andre forespørgsler fortsat har deres hidtidige grænse. Usikker afsendelse
bliver stadig ikke automatisk gentaget. Fjorten Python-prøver består.
En ny 10,0 sekunders instrumental blev genereret gennem den lokale motor og
downloadet som 48 kHz stereo WAV. Eksisterende jobprøver kontrollerer, at et
midlertidigt forbindelsesbrud ved polling genoptager det kendte job frem for
ny afsendelse. Sangrutens kode er nu også lagt i den installerede PC-server. Serverprocessen
er endnu ikke genstartet, så den kørende server har ikke indlæst opdateringen.

Native remix, stemmelighed og reel Apple-kompilering er fortsat åbne. Ingen
push eller build er startet i opfølgningen.


## Yderligere PC-integration · 25. november

Den installerede PC-kode er kontrolleret mod den eksisterende version, før
sangruterne blev tilføjet. Femten Python-prøver bestod med en isoleret kopi af
den installerede backend. En separat ende-til-ende-prøve sendte et job gennem
samme ruter til den rigtige lokale motor og kontrollerede den færdige 10 sekunders
WAV. Prøven brugte en midlertidig mappe; den installerede server er ikke blevet
genstartet og den nye rute er derfor endnu ikke aktiv for telefonen.

## Lokal rettelse · fortsættelse

En afbrudt download forsøges højst én gang forfra, hvis det gemte resume ikke
kan bruges. Fejl og afbrydelse bevarer tilgængelige resume-data. Lokalt færdige
sange kan gendannes i sanglisten ud fra de gemte joboplysninger. Manglende cover
forhindrer ikke længere, at en færdig sang registreres i musikbiblioteket.
120 portable Swift-prøver og 15 Python-prøver består. Downloadens faktiske
genoptagelse og sangafspilning mangler fortsat at blive prøvet på iPhone.

Et eksperimentelt første trin til lokal lydreference findes nu under
`research/ace-step-iphone`, uden for appens byggeproces. Encodervægtene er
konverteret fra PC'ens eksisterende model uden at ændre originalen; PC-prøver
sammenlignede resultatet med originalen. Det er ikke et færdigt remix: den
manglende lydtokenisering, sammenkobling, iPhone-kompilering, RAM-måling og
lytteprøve mangler. Se forskningsmappens README for målte afvigelser.

Et andet eksperimentelt trin til lydtokenisering ligger også uden for appens
byggeproces. En separat PC-prøve med de originale og de eksporterede vægte
gav samme koder; en uafhængig prøve af kvantiseringen sammenlignede 2.048
syntetiske vektorer. Swift-filerne passerer syntakskontrol, men er hverken
typekontrolleret mod Apple/MLX eller kørt på iPhone. Ingen funktion er slået
til på dette grundlag.

ACE-Step-serveren har ingen dokumenteret annullering af et enkelt aktivt
job i den installerede udgave. Den opdaterede sletterute rapporterer derfor,
om motoren kan fortsætte efter sletning, så appen kan fortælle det. Resultatet
betyder ikke, at motorens egen midlertidige outputfil er fjernet. Tyve
backendprøver består; den seneste kode er endnu ikke aktiveret i PC-processen.

Mens sangstudiets PC-visning er åben, opdateres aktive job nu automatisk,
og netværksfejl beholder seneste kendte status frem for at genstarte jobbet.
Den nye slettebesked og statusopdateringen er kodekontrolleret; selve
SwiftUI-visningen er endnu ikke afprøvet på iPhone. De seneste lokale
kontroller omfattede 121 portable Swift-prøver og 20 backendprøver.

Hvis Windows holder en fil fra et slettet sangjob åben, markerer serveren
oprydningen som afventende og prøver igen, også efter genstart. Oprydningen
rammer kun sangjobbets kendte lyd- og referencefiler samt den afgrænsede klippekopi. 23 lokale
backendprøver består, herunder en reel Windows-fillås. Denne udgave er lagt
på den installerede PC-server, men den kørende proces er ikke genstartet.


## Remixlængde · 25. november

ACE-Step bestemmer et remix' varighed ud fra kildelyden. En virkelig prøve med
en 10-sekunders kilde og et ønske om 20 sekunder gav kun 10 sekunder. Appen
forbereder nu op til tre minutter af en musikreference, mens stemmeprøven
fortsat er kort. Backend afviser et remix, som er længere end kilden, og
viser en konkret forklaring. Til kortere remix bruges en separat trimmet
kopi, så motoren ikke behøver behandle resten og originalen forbliver intakt.
En faktisk ACE-prøve lavede et 10 sekunders remix af en 20 sekunders kilde
og bekræftede byte-identisk original og oprydning af klippekopien. Prøven
beviser ikke musikalsk kvalitet eller iPhone-forløbet. 27 backendprøver og
121 portable Swift-prøver består. Den opdaterede PC-kode ligger på disk,
men den kørende server er ikke genstartet.

Til iPhone-remix er der nu et eksperimentelt manifest med fastlåst kilde og
integritetskontrol i `research/ace-step-iphone/official-range-manifest.json`.
Begge nødvendige udsnit blev streamet direkte fra den officielle kilde og
kontrolleret for byteantal og SHA-256 på PC’en; der blev ikke gemt modelkopier
under denne prøve. Den officielle tjeneste angiver hash for hele filer;
udsnittenes hashes er udledt lokalt fra filer, der matcher de officielle hashes.
En Swift-plan for valg af lydudsnit har bestået PC-fixtures. Modelhentning og
konvertering er endnu ikke indbygget i appen, og ingen iPhone-prøve er udført.

En separat Swift 5-prototype henter modeldata i kontrollerede blokke. En lokal
HTTP-prøve viste genoptagelse efter afbrydelse og afvisning af forkert status,
interval, ETag, blokstørrelse og fejlet slutkontrol. Den er ikke integreret:
betroet manifest, streaming-SHA-256, samtidig hentning, diskfejl og realistisk
iPhone-/servertest mangler før produktionsbrug. Lydimportens afbrydelse er
forbedret i appkoden, men selve AVFoundation-stien er ikke kørt på iPhone.

Foreløbigt afviser prototypehentningen en servers forkerte svar for sent:
en server, der ignorerer Range, kan nå at sende hele modelkilden først.
Dette er fundet ved kodegennemgang og skal rettes og prøves, før prototypen
kan bruges til andet end research. Den kører ikke i appen.

Efterfølgende blev prototypen ændret til at annullere anmodningen eksplicit
ved forkert HTTP-svar. I den lokale Linux-prøve stoppede forbindelsen efter
32.768 byte af et forkert svar på 67.108.864 byte; genoptagelsesprøverne
bestod igen. Dette er ikke en iPhone-test eller en test mod modelserveren,
så hentekoden forbliver uden for appens byggeproces.

En isoleret rekonstruktionsprøve har nu genskabt modeldele fra de originale
filheaders og de verificerede byteudsnit. Otte syntetiske tests bestod, og alle
183 encoder- og 32 tokenizer-tensorer blev sammenlignet med PC-originalerne.
Midlertidige testfiler blev fjernet. Resultatet er fortsat et forskningsstadie
i originalt BF16-layout; det er ikke konverteret eller kørt på iPhone.

En eksperimentel Swift 5-konverter har på en lille kunstig testfil givet
bit-identiske resultater med Python-konverteren og afvist bl.a. ugyldige
vægtpar og overskrivning. Det er ikke en test af den fulde model eller af
iPhonens RAM og MLX. Alt ligger fortsat uden for appens byggeproces.

En fuldmodelprøve af Swift-konverteren blev efterfølgende kørt isoleret på
PC: 183 indgangs- og 146 udgangstensorer, uden GPU eller netværk. Alle navne,
former og datatyper matchede Python-eksporten; 109.542 af 84.264.832 værdier
afvigede, højst 0,0001220703125 absolut. Containerens målte hukommelsestop
var cirka 645 MiB inklusive containerens øvrige hukommelse og cache; det er
ikke en iPhone-måling. Forskellens lydmæssige betydning er ikke afprøvet.

En isoleret Swift 5-rekonstruktion af den rigtige encoder blev sammenlignet
med Python-resultatet: alle 183 tensorer havde identiske BF16-bitmønstre.
Syntetiske prøver afviste korrupt header, korrupt data og overskrivning.
PC-testen bruger OpenSSL; Apples CryptoKit-sti og iPhone er ikke testet.

Den samme Swift-prøve blev også kørt på den rigtige tokenizer: alle 32
tensorer matchede Python-rekonstruktionens BF16-bitmønstre. Kun midlertidige
prøvefiler blev brugt og fjernet; iPhone-/CryptoKit-prøve mangler stadig.

Forsøgshenteren understøtter nu absolutte offsets inde i en større fil.
PC-fixtures viste korrekt genoptagelse og afvisning af forkerte intervaller.
En separat Swift-prøve hentede 64 KiB fra hver af de to officielle modeldele,
fulgte redirects og kontrollerede ETag, Content-Range og identisk indhold.
Task-annullering videresendes endnu ikke til URLSession; iPhone og store
gyldige overførsler er fortsat ikke afprøvet. Henteren er ikke i appen.

Den eksperimentelle modelhentning kan nu annullere en langsom overførsel og
genoptage fra sidste hele blok i en lokal Swift 5-prøve. Der er også skrevet
separat iPhone-lydforbehandling og remixrouting under research. Rene Swift-
prøver dækkede lydgrænser, padding, ugyldige værdier og annullering; 120
remix-fixtures matchede beregninger fra den installerede PC-motor. AVFAudio,
MLX, hukommelsesforbrug og faktisk lyd på Apple-hardware er stadig uafprøvet,
og funktionerne er ikke sat til i produktionsappen.

## Arbejde med sammenkobling

Efter forskningsprøverne er separate lydforberedelses- og runtimefiler nu
lagt i appens kildekode, sammen med valg af musik- og stemmefil på iPhone.
Tekst-til-sang bevarer den tidligere rute, når der ikke vælges reference.
Den særskilte modelklargører og den sidste sammenkobling er stadig under
udvikling. Disse nye runtimefiler er kun lokalt syntakskontrolleret; Apple-
typekontrol, iPhone-RAM, lydkvalitet og hele remixforløbet er ikke verificeret.
Ældre afsnit om, at samtlige runtimefiler kun ligger i research, beskriver
status før denne sammenkobling. Ingen IPA/build eller push er lavet.

Appkoden rydder nu også sine egne efterladte midlertidige reference-WAV'er
ved sangstudiestart og før en ny reference. En lokal Swift-prøve bekræftede,
at andre filer, mapper og symbolske links i testmappen blev bevaret.

Modelklargøreren er nu koblet på iPhone-koden med separat status, hentning,
annullering og sletning. En samlet Linux/Swift-prøve brugte faktiske,
verificerede modeludsnit over simuleret HTTPS og dækkede afbrydelse,
genoptagelse, integritet, genbrug og separat sletning; en kontrolfil for den
eksisterende sangmodel blev bevaret. Filerne er koblet til sangmotorens
referencevej. Dette beviser ikke Apple-kompilering, Filer-scope, MLX-inference,
iPhone-RAM eller hørbar kvalitet; det er åbent til den samlede iPhone-prøve.
