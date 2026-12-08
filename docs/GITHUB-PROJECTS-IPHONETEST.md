# FadedAI · de 11 GitHub-punkter og én samlet iPhone-test

Lokal gren: `codex/fadedai-abc-local-20261205`. Kun relevante dele er brugt.
Landsbyen, Linux-motoren (v86/Buildroot), Lumi og CI-workflowet er uændrede i denne omgang.
Ingen ny iPhone-build, IPA, push, workflow-dispatch eller genstart af #139.

| # | Projekt | Hvad brugeren får | Hvad er genbrugt |
|---|---|---|---|
| 1 | AgentRunKit | Ved for langt input prøver agenten én gang med mindre baggrund uden at gentage handlingen. | Afgrænset port, som dokumenteret i CHAT-REPLY-REGRESSION.md. |
| 2 | PocketPal AI | Et trin uden kvittering vises ikke som en bekræftet succes. | Tilpasset visning af fejl og ukendt udfald. |
| 3 | PhoneClaw | Agenten kan forklare et tidligere resultat uden at oprette en ny opgave eller ændre filen. | Tilpasset skel mellem forklaring og handling. |
| 4 | Pi | En ny rettelse bruges ved næste sikre trin; agenten starter ikke et nyt trin på det gamle krav. | Tilpasset styringskø. |
| 5 | mobileLLM | Lange, flersprogede kilder bruger kontekstbudgettet mere forudsigeligt. | UTF-8-estimat, ikke erstatning for telefonmodellens tokenizer. |
| 6 | OpenMinis | Terminalvisningen skjuler kontrolmetadata uden at fjerne den synlige tekst. | Idé genimplementeret; det native motorskifte og prøvepanelet er opgivet. |
| 7 | OpenIntelligence | Et afsluttet pristjek viser den præcise kilde for hvert tilbud og markerer brugerens ændring separat, også efter genåbning. | Afgrænset port fra [CitationLinker](https://github.com/Gunnarguy/OpenIntelligence/blob/0078645328416f6f60dcdfa67ea2d8bf2ac90b29/OpenIntelligence/Services/RAG/Citations/CitationLinker.swift); ingen alternativ kildemotor. Otte versioner, op til 12 tilbud pr. version. |
| 8 | Neon Vision Editor | Efter en rettelse vises tilføjet/fjernet tekst i det forrige og nuværende svar, ikke en ny vurdering af indholdets sandhed. | Afgrænset port fra [DocumentDiff](https://github.com/h3pdesign/Neon-Vision-Editor/blob/093696c868eaa8400a9de1a80b8c485ff0575229/Project/Sources/Neon%20Vision%20Editor/Core/DocumentDiff.swift). Tidlige størrelsesgrænser, byteeksakt og afbrydeligt. |
| 9 | RisuAI | Irrelevante præferencer fylder ikke for det aktuelle spørgsmål. Taskens tydelige valutavalg kan tilsidesætte brugerens normalvalg. | Forsigtig genimplementering af idéen om relevans. Ingen GPL-kode, ny model eller ekstern indeksering. |
| 10 | Provenance | Klipimport viser kontrol/kopiering. En tom, symbolsk eller ufuldstændig kopi bliver ikke optaget som et klip. | Uafhængig tilpasning af idéen om importtilstande fra FileCopyProgressTracker. Ingen emulator, kerne eller branding. |
| 11 | Cronica | Montage viser procent under eksport, men ikke som falsk færdigmarkering før lagring. | Afgrænset tilpasning af WatchProgressRing-procent. Ingen watchlist-, net- eller medieserverafhængighed. |

Punkt 6, 9 og 10 genbruger en idé, ikke upstream-kode. De øvrige punkter er afgrænsede uddrag/porte, ikke komplette apps. Ingen ny runtimeafhængighed. Licenstekster for de nye porte er med i appens ressource FadedAI-GitHub-Notices.txt.

## Lokalt før godkendelse

Lokal Swift-kontainer bruger kun fiktive filer og ingen konto, eksterne værktøjer eller internet.
`verify_project.py` kontrollerer projektforbindelser; `swiftc -frontend -parse` er kun syntaks, ikke SwiftUI- eller AVFoundation-typekontrol.
8. december 2026: 159 PhoneAgentCore-/MCP-kontroller og 26 separate chatkontroller bestod. Projektkontrollen godkendte 1313 Xcode-objekter. Den tidligere isolerede terminalprøve bestod 7/7. Den fysiske iPhone skal stadig bekræfte visning, native filkilder, AVFoundation, faktisk ydelse og uafhængighed af PC.

## Samlet iPhone-test (efter udtrykkeligt ja til én build)

1. Sluk PC’en. Brug lokal model på iPhone, og test kernechat uden net. Med Wi-Fi/mobildata tilkoblet, prøv et godkendt opslag fra samme chat.
2. Vedhæft Aster og Ceder som teksttilbud: 830 og 900 DKK, fragt oplyses senere. Sig først, at begge fragter er 25 kr., og ret derefter kun Asters fragt til 240 kr. Kontrollér totalskiftet, åbn begge versioners kilder, og bekræft at «din fragtbesked» ikke præsenteres som tilbudsdokumentet. Luk/genåbn. Prøv i en anden AI, og kontrollér at den ikke ser opgaven.
3. Åbn “Se hvad rettelsen ændrede”. Prøv en kort rettelse af ét klokkeslæt, stor tekst og VoiceOver. Ændringer beskrives med ord, ikke kun farve. Åbn/luk eller ret på ny mens en større sammenligning er i gang; gammel sammenligning må ikke vises som ny. Slet evt. et resultat via opgavevisningen, og kontrollér kildevisning.
4. Gem “Vis altid priser i DKK”. Stil et prisspørgsmål, og ret til “Denne gang i EUR”. Bed samtidig om at bevare de øvrige krav. Prøv også et spørgsmål uden pris for at se, om valuta holdes ude.
5. Importér et lokalt, fiktivt klip fra Fotos og Filer. Prøv en ugyldig eller ufuldstændig fil og se, at biblioteket ikke opretter et klip. Saml to gyldige klip; kontrollér statusforløbet og afspil den gemte montage. Stop også en montage, mens den eksporterer. Originalerne skal være uændrede.
6. Kør de eksisterende korte regressionsprøver for lokale værktøjer, stop, genoptagelse og præcis godkendelse. Notér iPhone-hastighed, filvælger, kamera og godkendte forbindelser adskilt fra lokale testresultater.

Klargøring til test er ikke dokumentation for fuld iPhone-paritet. Først efter denne testseddel og et direkte nyt ja må den samlede iPhone-build køres.
