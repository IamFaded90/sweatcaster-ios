# Nyt appikon — levering (29. dec 2026)

- **Design:** Det faded ansigt med røg-F i mundvigen, glas + dybde, blå→lilla med cyan-glød. Bruger-godkendt 29. dec ("Den bruger vi").
- **Master:** 2048×2048-genereringen ligger hos Muse (`workspace/imagine_media/…c29fef6a….webp`). Den færdige 1024×1024-PNG er gemt til brugeren som `FadedAI-appikon-master-1024.png` (i `~/workspace/your_files/`) og ligger klar i leveringsmappen `~/workspace/fadedai-plan11-levering-ikon/App/Assets.xcassets/AppIcon.appiconset/FadedAI.png`.
- **Sæt:** PNG'en er lavet til at erstatte `App/Assets.xcassets/AppIcon.appiconset/FadedAI.png` 1:1. Det eksisterende sæt er single-size (kun én 1024×1024-indgang i Contents.json), så kun den ene fil skal skiftes — Contents.json er uændret. PNG uden alfa, ingen afrundede hjørner (iOS maskerer selv), kun nedskaleret fra masteren, ingen beskæring.
- **Status — ærligt forbehold:** Selve PNG-filen er IKKE i denne commit. Muse's GitHub-forbindelse kan kun pushe tekstfiler (UTF-8) — binære filer afvises af værktøjet, dokumenteret i connector-guiden. **Codex-opgave:** Læg den færdige `FadedAI.png` fra leveringsmappen (eller fra brugerens `FadedAI-appikon-master-1024.png`) ind på stien ovenfor i én commit. Ingen andre ændringer nødvendige.
- Ikonet er heller ikke bygget eller enhedstestet — det sker først ved næste build.
