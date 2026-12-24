# Flere modeller på PC

I chatten vælges PC. Skriv en direkte anmodning om et billede, en video eller en sang. Brug Flere modeller på PC over skrivefeltet inden afsendelse. Det almindelige send-valg er bevaret. Dette valg sender ikke historik eller bilag. Wan 2.2 er en forsøgsprofil, mens FastWan 2.2 bruger tre trin.

I billedværkstedet vælges PC uden referencefoto. I videostudiet vælges PC fra tekst. I Sangstudiet vælges PC, ny sang og vokal. Tryk på Flere modeller på PC. Sang kræver egen tekst. Gem en kopi med Gem eller del inden lukning. Slet fjerner kun den midlertidige iPhone-fil.

## Opsætning hos den parrede PC-bro

Brug en permanent, lokal installation. Angiv disse miljøvariabler for broen, og genstart den efter opsætning. Ingen model hentes af appen. Slå kun profiler til, hvis de allerede er installeret og afprøvet. Stierne er eksempler.

    FADEDAI_WANGP=D:\FadedAI\WanGP
    FADEDAI_WANGP_PYTHON=D:\FadedAI\venv\Scripts\python.exe
    FADEDAI_AUDIOCPP=D:\FadedAI\audio
    FADEDAI_PC_PROFILES=flux2_klein_4b,flux3_klein,qwen_image_21_turbo_7B,t2v_1.3B,ti2v_2_2,ti2v_2_2_fastwan,ace_step_v1_5_turbo_lm_1_7b,ace_music_v1_flash

WanGP skal have wgp.py, lokal modelcache og profil 4 med sdpa. Flash bruger kun audio.cpp med audiocpp_cli.exe, CUDA 13.3-biblioteker og ace-q4.gguf i samme mappe. Fjern et navn fra listen for at slå profilen fra. Eksterne installationer og deres filer administreres uden for appen.

Tilsluttet betyder, at PC-ejeren har valgt profilen, og programmerne findes. Det beviser ikke, at alle vægte er klar eller kan være i grafikhukommelsen. Broen begrænser de nye profiler til ét kald ad gangen pr. proces og 300 sekunder pr. forsøg. Lad siden stå åben. Hvis forbindelsen ryger, kan beregningen fortsætte på PC uden at resultatet leveres. Der er ingen automatisk genafsendelse fra visningen.

## Kontrol på enhed

Kontrollér hver profil separat med den parrede PC. Kontrollér filtype, synligt resultat eller afspilning, gem en kopi og slet arbejdsfilen. Tjek at kopien er bevaret. Sluk PC og prøv de eksisterende iPhone-valg. Ingen af disse enhedsprøver er dækket af de simulerede test.

## Video til telefonen

Angiv FADEDAI_FFMPEG med den fulde sti til ffmpeg med libx264, eller læg det i PATH. Vælg 17 eller 33 billeder i studiet. Broen gemmer en lydløs H.264-film, flytter indekset foran billeddata og afkoder strømmen før levering. Antal billeder og synligt signal kontrolleres. PC-udgaven af sangstudiet bruger egen tekst og valgfri genre i beskrivelsen. De ekstra sangprofiler har fast længde på 30 sekunder.
