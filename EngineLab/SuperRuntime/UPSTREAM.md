# Supertonic 3 i FadedAI Test

Kilderne er hentet fra FadedAIs lokale kopi af
[FluidAudio](https://github.com/FluidInference/FluidAudio/tree/e2ea498dafd6db9b3f18f0f644bc35312b3a7679/Sources/FluidAudio/TTS/Supertonic3).
Licensen Apache 2.0 følger med under `Sources/LabSuperRuntime/FluidAudio-LICENSE.txt`.
Ændringer er markeret øverst i de berørte Swift-filer.

Pakken omfatter kun den lokale syntese med Supertonic 3. Appen leverer den validerede mappe med Core ML-filer.
Model, stemmer og tilhørende modellicens hentes separat ved brugerens valg.
Filstørrelser, Git-objekt-id'er og LFS-hashværdier kommer fra den oprindelige
FadedAI-pakkes `Dependencies/SpeakerRuntime/Sources/FadedAISpeakerRuntime/VoicePacks.json`,
afsnittet `supertonic`, til
[denne modelversion](https://huggingface.co/FluidInference/supertonic-3-coreml/tree/2b5b939dfa1bca362c5212dcafeb8aadde90b1bc).
Efter hentning behøver motoren kun de lokale filer.
