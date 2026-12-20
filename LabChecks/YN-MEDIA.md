# Figurpakker til FadedAI Test

## Kilder

Figurerne kommer fra brugerens mappe Mascot. De to Young YN-varianter har hver
fem gennemsigtige VP9-optagelser og et blik til siden fra deres eget mørke
samtaleklip. JB bruger otte optagelser fra standardkarakter-ekstra og syv
ekstra positurer. Alle optagelser er lokale. Der foretages ingen netværkskald
for at vise en figur.

Værktøjet [prepare-yn.ps1](../tools/prepare-yn.ps1) anvender den lokale
[FFmpeg](https://github.com/FFmpeg/FFmpeg) med
[libvpx](https://github.com/webmproject/libvpx) til VP9 med alfa og
[libwebp](https://github.com/webmproject/libwebp) til billedark. Disse programmer
kører ved forberedelse af filer på PC’en. Telefonen åbner kun de færdige ark
med ImageIO. Listen over stillinger er afgrænset i YNMotion.swift.

De fem danse fra 04-standardkarakter-danse er også med. Vælg JB i
Karakterstudie og tryk på **Se JB danse**. De lokale klip afspilles med
AVKit og har ingen lydspor. Ved Reducer bevægelse skal du også trykke
på afspilningsknappen. Originalerne med lyd ligger stadig i Mascot.

## Import og sletning

I Karakterstudie kan man vælge et enkelt portræt eller en mappe i Filer.
En mappe indeholder som minimum et billede med navnet idle. Filendelsen kan
være png, jpg, heic eller webp. Vælg et almindeligt enkeltbillede til hver
positur. Størrelsesgrænserne er 8 MB pr. billede, 24 MB pr. figur og højst
16 megapixel og 8192 pixel på den længste led.

| Filnavn uden filtype | Brug |
| --- | --- |
| idle | Standardportræt og reserve |
| full | Helfigur |
| waking | Vågner |
| working | Arbejder |
| making_something | Skaber |
| taking_notes | Svarer |
| milestone_level_up | Fejrer |
| listening, speaking | Lytter, taler |
| waiting, paused, failed | Afventer, holder pause, fejl |

For en animeret working-positur kan mappen desuden indeholde working-0.webp
til working-9.webp. Hvert ark har seks kvadratiske felter i tre kolonner og to
rækker, læst fra venstre mod højre og derefter nedad. Hvert felt er højst
480 pixel på hver led. Både stillbillede og hele serien er nødvendige.
Det samme format gælder idle, waking, making_something, taking_notes og
milestone_level_up. Til waiting bruges otte ark.

Appen kopierer kun genkendte filer til et privat identifikationsnummer under
Application Support. Importen er fælles for bots på denne installation.
Varianter kan vælges og gemmes individuelt. Papirkurven sletter den lokale
kopi for alle bots med det samme. De viser derefter Young YN. Originalerne i
Filer samt andre karakterpakker bevares.

## Kontrol

Kør i projektroden med Pillow og Swift tilgængelige.

~~~sh
python LabChecks/check_yn_assets.py
python LabChecks/check_yn_library.py
python LabChecks/check_appearance.py
python LabChecks/check_character_work.py
cat EngineLab/LabHumanStyle.swift EngineLab/LabHumanPose.swift EngineLab/YNMotion.swift LabChecks/check_yn.swift | swift -
~~~

På telefonen skal man også kontrollere udseende, gengivelse af gennemsigtighed,
afbrudt import, import af en fejlbehæftet pakke, sletning og genimport. Kontrollér
to åbne bots med samme importerede figur. Ved Reducer bevægelse og energibesparelse
vises stillbilleder. Young YNs mund følger lydstyrken fra den eksisterende måler.
Hverken kamera eller modelopkald er nødvendige for bevægelsen.

## Gennemgang på iPhone

1. På **Hjem** åbner figuren botprofilen, og skrivefeltet åbner chatten. Tjek den
   buede himmel både med og uden lokal sol. Kystbilledet er et medfølgende
   eksempel. Billedstudiet skal låses op før brug.
2. Skriv et spørgsmål om nye mails i **Chat**. En ny forbindelse kræver
   login, og opslaget kræver separat samtykke. Prøv også at annullere.
3. Åbn **Stemmesamtale**. Kontrollér mikrofon, niveau, oplæsning,
   afbrydelse og lukning. Afprøv også med Reducer bevægelse.
4. I **Arbejde** skal fremdrift følge bekræftede trin. Et tryk på
   Gennemgå åbner opgaven, så du kan tage stilling.
5. Åbn **Botprofil** og vælg **Rediger profil**. Skift figur og bevægelse
   i **Karakterstudie**, gem, og tjek at de andre bots er uændrede.
6. Gå til **Indstillinger · udseende og modeller**. Prøv **Grafit**, **Sort**
   og **Vælg fra Fotos**. Kontrollér dæmpning og genåbning. Slet appens
   kopi, kontrollér at originalen i Fotos findes, og importér den igen.

UITests/HomeAppearanceTests.swift indeholder en separat simulatorgennemgang
af de seks visninger plus genåbning efter skift af baggrund og farve.
De lokale Swift-prøver dækker logikken. Faktisk gengivelse, login og
lydkvalitet skal kontrolleres på enheden.
