# Lokal oplevelsesopgradering · 28. november 2026

Godkendt: kun YouTube-links; Demucs + AudioKit; Exyte/Textual-chat; egne figuranimationer; Inferno. Rive er fravalgt efter visning af den faktiske eksport med logo. Ingen push eller IPA-build.

Rækkefølge og status:

1. Kodet: YouTube-import med faktisk bytefremdrift, lokalt referenceklip, Demucs-spor og AudioKit-mix. Originaler bevares. 3 portable URL/mix-tests bestået; Apple-lydtests er skrevet, men kræver Apple SDK. Syntaks og projektregistrering er kontrolleret. Ingen påstand om telefonafprøvning.
2. Kodet: Textual 0.5.0 i den fælles chatrenderer; privat visning bevarer linkbegrænsning. Ingen automatiske billedhentninger fra modeltekst. Exytes MIT-zoomkomponent er genbrugt lokalt (pinch/dobbelttryk), uden at erstatte beskedmodeller eller værktøjer. Apple-tests for formatering/links er skrevet.
3. Kodet: egne SwiftUI-animationer til hvile, lytning, tænkning og tale. Brugeren fravalgte Rive efter at have set den faktiske eksport: logo ved opstart, Adam synlig ved fem sekunder. Den markerede fil, Rive-runtime og Xcode-referencerne er fjernet fra appen. Figurenes originale billeder bevares. Lokale prøvefiler er arkiveret i den ignorerede build-mappe. Ingen betalt plan er valgt.
4. Kodet: blå røgglas-shader tilpasset fra Inferno (MIT) i den fælles Film/app-baggrund. 12 billeder/sekund, begrænset renderstørrelse, følger bevægelsesindstillingen, Reducer bevægelse, energisparetilstand, temperatur og synlighed. Reducer gennemsigtighed og OLED bevarer deres simplere baggrund.
5. Lokal gennemgang gennemført: 45 portable Swift/XCTest bestået (heraf 3 nye YouTube/mix-tests og 2 figurtests), Swift-syntaks for 101 ændrede filer og 1003 Xcode-objekter/referencer kontrolleret. Korrigeret bl.a. annullering før filåbning, zoom der kunne nulstilles under knib, referencevalg under en aktiv sang og håndtering af ugyldig fremdrift. Apple SDK-kompilering, Metal-rendering, YouTube-hentning og rigtig Demucs/AudioKit-lyd på iPhone er endnu ikke verificeret. De 4 nye Apple-specifikke tests er skrevet, men ikke medregnet i de 45.

Demucs 0.1.0 leverer ARM64 iPhone/Apple Silicon-simulator, ikke Intel-simulator. Intel-testjobbet skal kunne køre de øvrige tests med en eksplicit utilgængelig Demucs-backend. Telefonbuildet skal altid linke den rigtige motor.

## Afprøvning på iPhone efter et senere godkendt build

- Musik → Sangstudie → YouTube, vokal og lydmix: indsæt ét YouTube-link, hent, vælg 30 sekunder, afspil uddraget. Download kræver internet, ingen PC. Lyd hentes som M4A og behandles som WAV; ingen unødvendig MP3-konvertering.
- Hent Demucs, lav fire spor, lyt til dem enkeltvis, slå vokalen fra og lav et mix. Originalen skal stadig kunne afspilles. Gem mixet i Mit bibliotek.
- Vælg Brug som inspiration/Brug til remix. Prøv iPhone og PC som sangmotor; kontrollér at den valgte lyd faktisk følger med. PC-remix kræver en aktiv PC-forbindelse.
- Stop under hentning og sporopdeling, og prøv igen. Skift faner under arbejdet; fremdriften skal fortsat kunne åbnes. Baggrundsfasen afbryder lokal behandling og bevarer den allerede valgte lyd.
- Chat: lange kodeblokke, tabeller, lister og streaming; åbn et vedhæftet/genereret foto, knib, dobbelttryk og nulstil zoom.
- Figurer: egne udseender, lytte-/tænke-/talestatus, gå- og soveanimationer. Der er ingen Rive-fil eller Rive-runtime i appen.
- Slå Bevægelse i baggrunden til/fra. Kontrollér Film, Musik og chat i lyst/mørkt tema samt Reducer bevægelse, Reducer gennemsigtighed og energisparetilstand.

Open source: AudioKit 5.7.2 (MIT), demucs-swift 0.1.0 (Apache 2.0), Textual 0.5.0 (MIT), Exytes zoomkomponent fra commit a1191692b180dc6d374c21061358ca6a1852650a (MIT), Infernos AnimatedGradientFill fra a40c7a0bdec03aae1bd0b96c41d6a75451bafd2c (MIT), tilpasset til blåt røgglas. Licenser følger de respektive pakker.

Ingen push, CI, IPA, betaling eller genstart af PC-serveren i denne omgang.

## Opfølgning: figurkvalitet og Synfig

Brugeren påpegede utilstrækkelig billedkvalitet. Den første Adam-prøve brugte kun
48×102 kildepixels og 128×128 animationsbilleder. De prøveeksporter er flyttet ud af
appens ressourcer til en lokal build-mappe. En ny illustreret original på 1024×1536
med Adams hår, briller og påklædning er lavet med billedværktøjet og eksporteret gennem
Synfig til fem animationer med 512×512 billeder. Samlet PNG-størrelse: 4.63 MB.

Den fælles native afspiller og den nye Adam er koblet til chatfigur og frontal,
stående figur. De øvrige personer beholder deres eget udseende; deres egne HD-originaler
og tilpassede led er ikke lavet i denne prøve. Gåanimationer og andre retninger er
heller ikke erstattet. Kilde, rig, instruktioner og billedprompter ligger under
`tools/village-synfig`. Synfig selv følger ikke med i appen.

48 portable tests bestået, heraf tre nye om framegrænser, engangsvink, ugyldige/for store
eksporter og fald tilbage til egen figur. Swift-syntaks for 104 ændrede filer og 1009
Xcode-objekter/referencer kontrolleret. Det er ikke en Apple SDK-kompilering eller
iPhone-afprøvning. Ingen push eller IPA er startet.

## Godkendt udvidelse til de øvrige figurer

Alle ti øvrige landsbyidentiteter har nu egne 1024×1536 originaler og tilpassede
Synfig-led: Eva, Luna, Iris, Nova, Saga, Lumi, Atlas, Milo, Noah og Theo. Sammen med
Adam er der 55 klip, 1.760 animationsbilleder og 11 statiske HD-figurer. Hår, tøj og
tilbehør tager udgangspunkt i de eksisterende figurer. Lumi beholder lilla landsbytøj;
de eksisterende Lumi/Harper-portrætter ændres ikke. Figurvælger, profilernes figurkort,
smagstest og rumkompositioner bruger nu HD-billederne.

De stående figurer og reaktioner er gennemset. Rettet bl.a. dublerede hvilende hænder
og stofstykker, der fulgte med et vink. Gåanimationer, soveposer og andre retninger
beholder deres tidligere billeder; der er ikke produceret et nyt HD-gåsæt.

Animationerne er fordelt på 8 MiB-sider. Sidecache begrænses til 96 MiB og selvstændige
frames/posters til 12 MiB. Stillestående visning bruger poster uden animationsside.
Aktiver, kildeidentitet, alpha-grænser og sidernes tidspunkter er verificeret for
alle 1.760 billeder. 50 portable Swift-tests består; 109 ændrede Swift-filers syntaks
og 1009 Xcode-objekter/referencer er kontrolleret. Browserprøven er gennemset og kan
vælge mellem alle figurer, reaktioner og pause. Native iPhone-målinger mangler stadig.

Den efterfølgende gennemgang af de øvrige punkter rettede to konkrete mangler:

- Et færdigt AudioKit-mix kan nu vælges direkte til sangstudiets inspiration/remix.
  Det bruger mixets lydfil fra sekund nul; originalens uddragsstart anvendes ikke igen.
- Et fejlsvar fra en gammel PC-statusforespørgsel kan ikke overskrive status efter
  forbindelsesskift eller en nyere sangoperation.

Ingen push, CI eller IPA. De ændrede Apple-specifikke lyd- og visningsforløb kræver
stadig en rigtig iPhone ved et senere, særskilt godkendt build.

## Nyt valg: Arkade med Delta

Brugeren har valgt Arkade baseret på Delta og lokal redigering af gamingklip.
Integrationskoden er nu skrevet; native iPhone-afprøvning mangler. Ingen push eller
build er godkendt. LocalSR (forslag 3) er fravalgt: brugeren har ikke behov for
billedforstørrelse, fordi billederne kun skal bruges på telefonen.

- [x] Arkade som destination fra det eksisterende navigationshjul.
- [x] Undersøg indbygning gennem Deltas modulære DeltaCore og konsolkerner.
  Målet er spil på selve iPhonen uden PC; en genvej til en separat app er ikke
  det samme som en færdig indbygget integration.
- [x] Kode til import af spilfiler, bibliotek, fortsæt/gem og skærmbetjening.
- [x] Integrér https://www.romsgames.net/ som brugerens valgte kilde under "Find spil"
  i Arkade, inden for FadedAIs eget blå røgglas-design. Ønsket flow: find et spil
  i indbygget browser, hent/importér en understøttet spilfil, og åbn fra Mit
  bibliotek. Hentning kræver net; den importerede fil skal kunne spilles lokalt.
  Afklar og afprøv faktisk navigation, download, eventuel udpakning og kompatibilitet
  før flowet meldes færdigt. Webværktøjet kunne ikke åbne domænet ved opslaget;
  der er ikke verificeret et API, en downloadrute eller drift på iPhone. Erstat
  ikke stiltiende kilden med et andet domæne med lignende navn.
- [x] Kontrollér versionslåste afhængigheder og indbyg licensmeddelelser.
- [ ] Afprøv RAM, native spil og lyd/session på iPhone ved sideskift.
- [x] Dokumentér hvad der faktisk er implementeret og lokalt testet. Native
  kompilering og iPhone-afprøvning afventer et senere godkendt build.

Primære kilder gennemset: https://github.com/rileytestut/Delta og
https://github.com/rileytestut/DeltaCore. Delta er en eksisterende iOS-app og har
separate emulatorkerner; dette er ikke dokumentation for, at den allerede virker
inde i FadedAI.

Gamingklip-editoren er indbygget fra VideoEditorKit med dansk tekst, blå glasfarver,
Fotos/Filer-import, egne projektmapper og deling. AVFoundation-montage samler 2–12
klip i valgt rækkefølge. Originaler og indtalt lyd bevares, og montagen bliver et
nyt projekt. Begge genveje findes i bundhjulet. Se `ARKADE-AND-CLIPS.md` for detaljer,
afgrænsninger og de konkrete iPhone-tests, der stadig mangler. Der er ikke startet
noget build, og ROMsGames' faktiske downloadforløb er endnu ikke afprøvet på iPhone.

### Godkendt samlet build · 28. november

Brugeren har nu godkendt push og ét samlet build, efter fire afsluttende tilføjelser:
Highlights med ReplayKit, lokal musik/speak til montage, konkrete klipperedskaber
via lokal chat og Arkade/Klip på Fortsæt-siden. Alle fire er kodet. Teststatus og
iPhone-tjek findes i `ARKADE-AND-CLIPS.md`. De tidligere beskeder om ingen push/build
ovenfor beskriver status før denne godkendelse. Brugeren følger selv GitHub-kørslen.
