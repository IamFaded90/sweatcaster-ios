# Testtelefon og browser

Android kræver en separat LocalAI-parring. På den parrede PC viser
`python bridge.py phone-links` bot og link-id. Tillad kun en dedikeret
testtelefon med godkendt USB-fejlfinding. Sæt LAB_ANDROID_LINK til link-id
og LAB_ANDROID_SERIALS til en kommasepareret liste af godkendte serienumre
fra `adb devices` i broens procesmiljø. Genstart broen med android_monitor.py
i samme mappe. Fjern variablerne og genstart for at tilbagekalde adgang.

Broen kræver Pillow og lokal Tesseract OCR med engelsk sprogpakke og tesseract i PATH. Vælg Testenhed → Fjern · Android. Vælg de rækker, der skal skjules. PC’en erstatter pixels i disse områder med sort før overførsel. Hvert billede kontrolleres lokalt med Tesseract via stdin. Broen sorterer ikke efter indhold, men dækker alle genkendte tekstlinjer med sorte bånd i hele bredden. Ved manglende OCR, timeout, ugyldige koordinater eller nul ord stopper sessionen uden at sende billedet. En ældre bro uden rows16-ocr-v1 afvises. Tekstgenkendelse kan overse hele linjer, ikoner og QR-koder. Der er ingen garanti for fuldstændig anonymisering. Start henter maskerede billeder også mens visningen er skjult. Stop afbryder polling. Ekstra lokale masker gælder kun visningen på iPhone. Maskerne følger ikke tekst ved rotation eller rulning. Brug kun testdata.

## Valgfri PC-protokol

PC-tjenesten på port 8765 skal selv implementere handoff-v1. Klienten
forventer browserProtocol = handoff-v1, browserSession (UUID) og controller
(agent eller manual) på hvert screen-svar. browserControl modtager
browserSession og ønsket controller. PC’en skal atomisk skifte kontrol,
håndhæve ejerskab på alle input og returnere samme session og ny controller.
Klik og Enter med actionID (UUID) kan returnere de samme sessionsfelter,
actionID og serverReceipt med id (UUID) og status (accepted eller rejected).
PC’en skal verificere den faktiske tjenestes svar før den sender disse data.
Klienten kontrollerer kun sammenhængen med PC-svaret. Der er ingen
uafhængig bekræftelse fra webtjenesten eller liveprøve i offline-testen.
