# Samlet lokal omgang · 28. november 2026

Godkendt: landsby/mysterium samt Film-søgning, Filmvennen, chat/privat chat, fortsættende opgaver og de seneste resultat-/hukommelsesforbedringer. Ingen push eller IPA uden en ny besked.

Punkterne gennemføres i rækkefølge. "Kodet" betyder ikke afprøvet på iPhone.

1. Kodet og logiktestet: to forgrenede Ink-historier, gemte valg, personlige figurer/stemmer, Tiled-kortdata og valgfri Rhubarb-analyse på PC.
2. Kodet og logiktestet: Film søger på valgt bogmærke i den indbyggede browser. Cinejoy bruger /search/[query]-ruten; øvrige sider får udfyldt deres synlige søgefelt. Hovedchat, almindelig agentchat og Filmvennen genkender eksplicitte afspilningsønsker. Forløbet spørger om iPhone/Chromecast, viser fundne film/årstal, åbner det valgte resultat og bruger den eksisterende afspiller/castfunktion. Ved manglende kort eller automatisk Play vises en manuel vej i samme browser. Ingen TMDB-viderestilling. iPhone bekræftes først ved bevægelse i afspilningstiden; Chromecast først ved PLAYING for et nyt, matchende castforsøg. Afvist Play, flere afspillere, gamle castkvitteringer og annulleret genoptagelse giver ikke falsk succes.
3. Kodet og gennemgået: Filmvennen nulstiller film, rolleliste og igangværende opslag ved filmskift. Eksisterende Wikipedia-opslag og kildehenvisninger bevares. Tilbagespoling fjerner svar baseret på senere uddrag. TMDB bruges ikke som ny datakilde uden en konfigureret nøgle.
4. Kodet: foto og spørgsmål sendes samlet i hovedchatten med den samme billedanalyse som agentchat og privat chat. Fejl/stop genskaber vedhæftning og kladde. Foto-preview er sessionsdata, som i den eksisterende agentchat; det arkiveres ikke som et nyt galleri. Privat chat har fortsat sin eksisterende lokale analyse og sessionsafgrænsning.
5. Kodet og lagringstestet: kreative projekter gemmer tidligere tekst, idé og billedvalg ved ændringer. Versioner kan læses og gendannes; nuværende version bevares. Lyd/PDF regenereres efter gendannelse. Billeder i hovedchat, almindelig agentchat og privat chat har nu “Ret i chat”: næste besked bruger det valgte billede som reference og opretter en separat version. Normal chat bruger FLUX.2 Klein på iPhone eller FLUX.2-reference-endpointet på PC; privat chat bevarer sin valgte rute og sessionslagring. Genforsøg genindlæser forældrebilledet; et manglende billede bliver ikke til tekstgenerering. Kladde og valg bevares ved fejl; valget ryddes ved samtale-/botskift og privat nulstilling.

   Sange har en fokuseret redigeringschat fra det færdige resultat. Originalens faktiske lydfil hentes/genbruges; nyt ID og separat versionsrelation bevarer originalen. Andre ændringer bruger ACE-remix med lyd, sangtekst og længde som reference. En remix kan ændre melodien; UI lover ikke identisk omkvæd. De afgrænsede ønsker “mere bas”/“mindre bas” justerer i stedet den eksisterende optagelse på iPhone med stereo/længde bevaret, streaming i små blokke og headroom-kontrol. Det virker også uden ACE, hvis lyden allerede er hentet. Begge versioner kan afspilles, og den nye kan vælges til næste ændring.
6. Kodet og gennemgået: sangstudiets kladde, aktive Task, fremdrift, referencer, redigeringschat og sidste PC-status ejes af en fælles session. Sideskift afbryder ikke sangarbejdet. En aktivitetsbjælke over navigationen og sangkort i Fortsæt åbner den samme session. PC-statusopslag samles, så samtidige skærme ikke overskriver nyere status med et ældre svar; statusopslag genbestiller aldrig sangen. iPhone-arbejde afbrydes stadig ved appens baggrundsfase; PC-job kan fortsætte på serveren. Almindelige chatsvar/private sessioner beholder deres eksisterende stopregler. Intet løfte om ubegrænset iOS-baggrundskørsel.
7. Kodet og logiktestet: Wax søger før den simple ordfiltrering får lov at udelukke et resultat. Aktuel godkendt hukommelse kontrolleres igen efter opslag. Gentagelseskontrol bruger fulde seneste agentsvar, og identiske lange svar gentages ikke i modelkonteksten. Lokal hovedchat og privat chat prøver højst én gang igen ved gentagelse.
8. Lokal kontrol gennemført: 40 portable Swift/XCTest består, 4 backendtests består, begge Ink-historier med genoptagelse består, og DOM-tests for filmsøgning, filmkort og faktisk afspilningsfremdrift består. Swift-syntaks kontrolleret for alle 77 ændrede Swift-filer; 975 Xcode-objekter/referencer kontrolleret. En Apple SDK-kompilering og visuel iPhone-test er ikke kørt. Den tilføjede AVAudioFile-integrationstest skal køres på Apple-platformen; den er ikke medregnet i de 40 beståede tests.

Open source: InkJS 2.3.2 (MIT) er bundlet med licens, Tileds JSON-format driver kortdata, Rhubarb 1.14.0 er installeret lokalt som valgfri PC-hjælper, og eksisterende Wax bruges videre. Ingen Blender-rigs eller Godot-engine er indført. Readability/SwiftSoup er vurderet, men løser ikke Cinejoys JavaScript-søgning bedre end sidens egen rute og WKWebView. GRDB tilføjes ikke oven på fungerende eksisterende lagring.

## Kontrol på iPhone ved et senere godkendt build

- Vælg hver historie, hør beboerne, gør et valg, luk og genåbn. Prøv også en gammel mysteriesag.
- Søg en film på Cinejoy, skift bogmærke og søg igen. Kontrollér det faktiske webflow i WKWebView.
- Skriv “Sæt Interstellar på” fra chat. Vælg film/årstal og iPhone eller Chromecast. Prøv både afvist Play, valg af TV, genoptagelse/annullering og en film, der allerede spiller. “Spiller” må først vises efter den nye afspilning er bekræftet.
- Skift film og spol tilbage under Filmvennen; gammel rolleliste/uddrag må ikke hænge ved.
- Send foto + spørgsmål i hovedchat, agentchat og privat chat. Stop og prøv igen.
- Ret et kreativt projekt to gange, åbn versionerne og gendan den første.
- Vælg “Ret i chat” på et billede, bed om en ændring, og kontrollér både versioner. Prøv stop/fejl/genforsøg og slet originalen før et genforsøg. Prøv iPhone, PC og privat session; private billeder skal stadig forsvinde ved sessionsslut.
- Vælg “Ret i chat” på en færdig sang. Prøv “behold omkvædet og giv den mere bas”, sammenlign lyd, varighed og stereo; prøv derefter et ACE-remix med en anden ændring på iPhone og PC. Originalen skal stadig kunne afspilles. Afprøv også en PC-sang, hvis lyd endnu ikke er hentet, med PC slået fra.
- Start en sang, skift til chat og tilbage. Kladden og fremdriften skal bevares. Prøv også PC-job.
- Kontrollér danske stemmer og animation med og uden PC. Rhubarb giver timing til eksisterende sprites; nye ansigtsrigs er ikke lavet.

Ingen push, CI eller IPA er startet i denne omgang. PC-serveren er ikke genstartet/deployeret fra denne arbejdsmappe.

Den efterfølgende godkendte omgang med YouTube/Demucs/AudioKit, chatkomponenter, egne figurbevægelser og Inferno er beskrevet med særskilt teststatus i [EXPERIENCE-UPGRADE.md](EXPERIENCE-UPGRADE.md). Den ændrer ikke ovenstående grænse mellem lokal logiktest og faktisk iPhone-verifikation.
