# Valgfri delingsudvidelse til Test

Den normale AltStore-pakke beholder sit ene mål og sit eksisterende app-ID. Arbejdsgangen i engine-lab.yml afviser fortsat PlugIns. Brug den normale pakke, hvis der ikke må bruges et ekstra ID.

## Separat signeret Xcode-udgave

1. Generér projektet på Mac med `LAB_SHARE_EXTENSION=1 python3 EngineLab/project.py` og den sædvanlige Google-konfiguration.
2. Vælg samme signeringsteam til FadedEngine og TestShare. Kontrollér profilerne for `com.kellyvv.phoneclaw` og `com.kellyvv.phoneclaw.TestShare` samt gruppen `group.com.kellyvv.phoneclaw.testshare` på begge. Stop ved forkert team eller risiko for at erstatte en anden installation.
3. Arkivér FadedEngine med Xcode. Kontrollér at PlugIns/TestShare.appex og begge signerede gruppetilladelser er med.
4. Generér igen uden miljøflaget for at vende tilbage til standardprojektet.

## Telefonprøve

Del en webadresse fra Safari til FadedAI Test. Kontrollér adressen og annullér. Der må ikke være en ny kladde. Gentag og gem. En ny deling må ikke overskrive den ventende tekst. Åbn Test, kontrollér botnavn og tekst, og vælg Slet delt tekst. Gentag med en eksisterende kladde og vælg Føj til kladde. Begge tekster skal være synlige, og ingen besked må være sendt. Prøv også tekst over 64.000 UTF-8-byte.

`python3 LabChecks/check_share_extension.py` tester projektgenerering og den lokale filplads med en midlertidig mappe. Signering, iOS-filbeskyttelse, Safari og brugerfladen kræver en separat telefonprøve.
