# Stemmecenter og samtaler · dansk og engelsk

15. december 2026. Lokal kode oven på build 154. Ændringerne er ikke installeret. Valgte stemmer og PC-parring bevares. Skift mellem dansk og engelsk gælder udtale og turstyring. Det oversætter ikke teksten.

## Hvad de 22 punkter dækker

| Punkt | Ændring i koden | Afgrænsning |
|---|---|---|
| 1–2 | Windows genbruger en Røst-proces, kan forberede en valgt stemme uden tekst og frigiver normalt efter 40 sekunders inaktivitet. | En kold start kan stadig kræve et nyt tryk. |
| 3–5 | Gaming Buddy kan stille Qwen3-TTS, Chatterbox Turbo og Nano til rådighed på engelsk og Chatterbox på dansk. PC-vælgeren og den parrede telefon kender de samme fire ID’er. | Valgfri lokal PC-integration. Kræver eksisterende modeller og godkendte lydprøver. |
| 6–8 | Windows bruger lokal Silero, når den findes, og Smart Turn, når den er installeret. En lydmåler kan træde til. iPhone har tilpassede pauser og en valgfri stemmeafbrydelse i headset. | iPhone bruger ikke disse to Windows-modeller. Headset kræver håndfri offline-samtale med hentet stemme. Manuel afbrydelse bevares. |
| 9–10 | Korte indledninger, klargøring af næste tekststykke og stop ved for lang ventetid. Forældede svar må ikke afspilles. | Windows venter op til 15 sekunder på første del og 10 på de følgende. iPhone har en startfrist på 12 eller 25 sekunder afhængigt af stemme. |
| 11–13 | Sprogvalg fra svaret, oprydning af bl.a. links til oplæsning, prøve før valg og særskilt valg pr. profil. | Ved tvivl bruges det valgte sprog. En fast stemme til ét sprog kan kræve et andet valg. |
| 14–15 | Frigivelse af inaktive motorer, hensyn til andet lokalt arbejde og måling af første lyd. Den nye iPhone-motor frigives normalt efter 20 sekunder uden arbejde. | RAM-grænser er foreløbige. Første lyd i afspilleren er ikke det samme som tidspunktet, hvor et Bluetooth-headset høres. |
| 16 | Supertonic 3 i Core ML med int6 og Neural Engine, hvor understøttet. 10 valg på dansk og engelsk, ca. 220 MB. | Den tidligere Supertonic-pakke bevares separat. |
| 17 | Plapre Pico, 5 danske valg, ca. 575 MB. | Eksperimentel. CPU, lokal kompilering af modellerne og ekstra midlertidig plads. |
| 18 | Pocket TTS 18M, 27 engelske valg, ca. 164 MB. | Lyd kan leveres i små bidder. |
| 19 | Phonon 31M, 12 amerikanske valg, ca. 147 MB. | Stemmevalg i kataloget er ikke en kvalitetsvurdering af hver stemme. |
| 20 | Auto vælger lokalt ud fra sprog, installerede pakker og fri hukommelse. Hurtigst og Mest naturlig ændrer prioriteringen. Valget fastholdes gennem samme svar. | Ingen automatisk overgang til PC, cloud eller personlige optagelser. Prioriteringen skal måles på telefonen. |
| 21–22 | Stemmecenter med hentning, stop, fortsættelse, bekræftet sletning, kildelinks og A/B-prøve med tid til første lyd. | Fortsættelse genbruger hele validerede filer. Den afbrudte fil hentes forfra. |

## Kontroller og forbehold

- Lokalt på Windows og i isoleret Linux med Swift 6.2.1 er projektets filtilknytning, Swift-syntaks, pakkemanifest, 20 valgscenarier, 3 WAV-prøver, 2 tokenizer-sammenligninger og 10 samtaletests kontrolleret. Supplerende typekontrol af motorkoden bruger erstatninger for Apple- og modelbiblioteker.
- Alle 125 katalogposter blev sammenholdt med filstier, størrelser, Git- eller LFS-hash og revision i hentede modelmetadata. Kontrol af filernes faktiske indhold sker ved download. Ingen modelvægte indgår i kataloget.
- Windows har kørt Røst Mic med to forskellige korte sætninger. Tiden til færdig WAV var ca. 59,4 sekunder kold og 3,6 sekunder varm i samme proces. Det er ikke målinger af Lumi, Qwen eller iPhone. Silero er afprøvet med syntetisk lyd.
- Afventer Xcode og fysisk iPhone for SwiftUI, Core ML, sprogskift, hentning, RAM, hastighed, lydkvalitet og mikrofon. Afventer reel samtale og kørsel af de fire valgfrie Windows-stemmer. Ingen eksisterende stemme er erstattet.

## Test efter godkendt installation

1. Sluk PC’en. Under **Indstillinger** søg efter **Stemmecenter**. Åbn stemmer og derefter **Stemmecenter · hent og sammenlign**. Hent kun Supertonic 3 Core ML først. Stop og fortsæt en hentning. Test sletning af en delvis pakke.
2. Hent Phonon for at afprøve amerikansk engelsk. Slå flytilstand til efter hentning. Vælg Dansk, hør A og B med samme tekst, og gentag på **Engelsk (USA)** med Zoey og Easton. Automatisk engelsk fra hentede pakker bruger Zoey eller beder om Phonon. Apples automatiske engelske stemme skal være en-US. Pocket og Supertonic kan stadig prøves manuelt uden garanti for accenten. Sammenlign første og anden afspilning. Afbryd under klargøring og vent 30 sekunder. Ingen sen oplæsning må starte.
3. Vælg en stemme til én agent, genåbn og kontrollér agenten og Lumi hver for sig. Prøv Auto med et dansk svar og et engelsk svar. Åbn Musik og kontrollér de danske værtsstemmer.
4. Afprøv de andre pakker én ad gangen efter hentning med net. Sammenlign Plapre på dansk, Pocket og Phonon på engelsk. Prøv kort tale, tal og stednavne. Slet en ubrugt pakke og kontrollér, at egne optagelser og andre pakker er bevaret.
5. Med headset og lokal diktering aktiveres **Afbryd med tale i headset · offline**. Tal hen over et svar, hold en tænkepause og afbryd forbindelsen til headsettet. Kontrollér mikrofonindikatoren og at en besked kun sendes én gang.
6. Tænd PC’en med opdateret Windows-kode. Prøv Røst, stop under kold start og prøv igen, når den er klar. Kontrollér at den gamle besked aldrig afspilles. Test valgfri Gaming Buddy med lokalt konfigureret FADEDAI_BUDDY_ROOT pegende på Spilmakker-mappen. Der kopieres ingen referencer ind i FadedAI. Den lokale Windows-proces læser lydprøven ved brug.

## Kilder

- [FluidAudio](https://github.com/FluidInference/FluidAudio/tree/e2ea498dafd6db9b3f18f0f644bc35312b3a7679) er genbrugt fra SpeakerRuntime med TTS aktiveret.
- [Supertonic 3 Core ML](https://huggingface.co/FluidInference/supertonic-3-coreml) fra FluidInference og Supertone. Modelkortet angiver Open RAIL-M.
- [Plapre Pico Core ML](https://huggingface.co/42futures/plapre-pico-coreml) fra 42futures, baseret på Syvs Plapre Pico. Swift-forløbet er tilpasset med lokal tokenizer, annullering og levetidsstyring. [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- [Pocket TTS og Phonon](https://huggingface.co/FluidInference/pocket-tts-coreml) fra FluidInference med bl.a. Kyutais Pocket TTS. Modelkortet angiver CC BY 4.0. Se også den respektive variants medfølgende vilkår.
- Præcise revisioner og filhash findes i [VoicePacks.json](../Dependencies/SpeakerRuntime/Sources/FadedAISpeakerRuntime/VoicePacks.json).
