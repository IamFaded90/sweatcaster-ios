# 03 — Fejl og mangler: fase 1's fund med status

Statusord: **Rettet i denne runde** · **Codex-opgave** (se `08`) ·
**Ikke understøttet** (motoren/platformen kan ikke — loves ikke i UI).

## To korrektioner til fase 1 (efterprøvet i kode)

1. **Vokal går IKKE tabt ved regenerering med UÆNDRET tekst.** Fase 1 påstod,
   at enhver ikke-bas-instruktion kostede den indspillede vokal. Det er
   forkert: revisionskladden beholder `lyricsChoice = .original` og
   `preserveRecordedVocal = true`, så telefonruten isolerer vokalen og mikser
   den tilbage, og PC-backend'en gør det samme (og afviser ærligt, hvis
   vokaladskillelsen mangler). **Først ved ÆNDRET tekst** mistes den
   indspillede vokal — det siges nu eksplicit i UI før afsendelse.
2. **Klonede stemmers originaloptagelse findes ikke på disk for eksisterende
   stemmer.** Den blev aldrig gemt. Fremadrettet gemning (`reference.wav` for
   nye stemmer) er den ærlige vej; gamle stemmer returnerer ærligt `nil`
   ved `songReferenceData(for:)` og kan ikke bruges som sangstemme.

## Kritiske fund

| Fund | Status |
|---|---|
| "Opret"-knappen havde 5 betydninger; generering var ikke entydig. | **Rettet:** 9 entydige knapper; generering har præcis én knap ("Generér sang"). |
| Avancerede valg (BPM/toneart/taktart/versioner/vokalstil) nåede ikke motoren. | **Rettet:** serialiseres via `SongDraft.promptWithMetadata()` til både PC-API (`LiveAPI.createSong`) og telefon-planneren (`PhoneSongStudio` linje 12 + 336). BPM valideres 40–240. |
| Versioner (1–4) virkede ikke. | **Rettet på PC:** `submitPCSongVersions` (sekventiel, id 1 bevaret, " · version N", ærlig delvis-besked). **Begrænsning på telefon:** telefonruten opretter én sang pr. kald — versionsløkke er Codex-opgave; begrænsningen oplyses nu i UI med caption ved versions-stepperen (`028fe68`, vises på telefonruten ved versionCount > 1). |
| Revisions-UI lovede uklart, hvad der ville ske; tekst kunne ikke reelt ændres. | **Rettet:** label + konsekvens-tekst før afsendelse; ændret tekst sætter `preserveRecordedVocal=false` og synges af ny stemme. |
| Klonet stemme kunne ikke bruges som sangstemme. | **Rettet for nye stemmer:** `reference.wav` gemmes (`SongReferenceAudio.prepare`), `songReferenceData(for:)` validerer strengt (RIFF, 45–12.000.000 bytes). **Gamle stemmer:** ærlig `nil`-besked (se korrektion 2). Ægte klon af brugerens egen sangstemme kræver RVC — forslag i `08`/`10`, ikke bygget. |
| Teksthistorik forsvandt ved genstart/navigation. | **Rettet:** `SongLyricDrafts` er `Codable`, persisteres i UserDefaults (`fadedai.song-studio.lyric-drafts.v1`); `startEditing` nulstiller ikke længere historikken; eksplicit sletning via `clearLyricDrafts()` med scope-tekst i UI. |
| Død kode: `SongComparison` uden kaldere. | **Rettet:** fjernet efter grep over hele repoet (0 produktionskaldere). **Konsekvens:** testen i `Tests/SongStudioTests.swift:147-152` skal slettes af test-ejeren, ellers kompilerer testmålet ikke. |

## Mellem fund

| Fund | Status |
|---|---|
| Ingen motorinformation på færdige sange; gamle og nye job kunne ikke skelnes. | **Rettet:** `SongJob.engineLabel` stemples ved oprettelse på begge ruter med kodens egne navne (`SongEngineLabel`); gamle job viser ærligt "Ukendt motor". Hentninger stemples bevidst ikke. |
| Duplikér mistede indstillinger / risikerede dobbelt prompt-udvidelse. | **Rettet:** `SongDraft.fromJob` (frisk id, `enhancePrompt=false`); selvkritik-rettelsen i `e525add` skiftede viewets håndlavede kopi til samme hjælper. Ærlige grænser: sprog falder tilbage til "da" (jobbet har intet sprogfelt); metadata parses ikke ud af promptteksten. |
| Afspilningsknap i revisionschatten forsvandt tavst, når sangen ikke var hentet. | **Rettet:** altid synlig, disabled med forklaring. |
| Stemmestudie: trim og kvalitetsmåling var ikke ægte. | **Rettet:** ægte trim (`WorkbenchAudio.excerpt`); kvalitetsmåling viser stilhed %/klip % med kodens egne tærskler; stemmebillede som `image.jpg`; slettedialog med fuldt scope. |
| 30-sek.-låsen ved stemmeprøve var uforklaret. | **Rettet:** forklaret 3 steder i UI. |
| BPM-interval i UI (30...300) matchede ikke valideringen (40–240). | **Rettet i `e525add`:** UI er nu 40...240. |
| Forsidens stemme-slettedialog nævnte ikke alt, der slettes. | **Rettet i `e525add`:** sangreference + stemmebillede nævnes nu. |
| Telefongenerering stopper, når appen lægges i baggrunden. | **Ærligt oplyst i UI; ikke rettet.** Baggrundssikker, genoptagelig generering er Codex-arkitektur (`08`). |
| Ingen notifikation, når en sang er færdig. | **Codex-opgave:** notifikationskategori "song" mangler i RuntimeSupport (`08`). |

## Lave fund / bevidste grænser

| Fund | Status |
|---|---|
| Rimforslag i sangteksteditoren. | **Ikke bygget — af ærlighedsgrunde, ikke brugerønske:** der findes intet dansk rimleksikon/fonetik i kodebasen (grep: 0 træffere på rhyme/rim), og den mindste lokale model kan ikke efterprøves for dansk rimkvalitet. UI må ikke love uverificerede "rim". |
| Seed, steps og kvalitet som valg. | **Ikke understøttet:** ingen af motorerne eksponerer dem (seed på telefonen er tilfældig og gemmes ikke; 8 trin er fast). Loves ikke i UI. |
| Tidsstemplet versionsliste til sangtekster. | **Findes ikke i datamodellen** — ikke faked i UI. Codex-opgave (`08`). |
| Reverb-feltet i Lydværkstedet er virkningsløst. | **Codex-opgave** (MusicWorkbench-filerne; forbind eller fjern — `08`). |
| PC-stems som efterbehandling i studiet. | **Codex-opgave** (MusicWorkbench/`08`). |
| `coverStrength` 0,25–1,0 misforstås let som mix-balance. | **Afklaret i `06`:** det er andelen af de 8 trin med cover-guide, ikke en mix-balance. |
| Titlen når aldrig motoren. | **Afklaret:** titel er kun job-metadata. |
| `SongStudioAPI` trunkerer prompt ved 1.500 tegn. | **Dokumenteret design fra Del B** — backendens egen grænse; metadatalinjen lægges før udvidelsens suffix, så kapslen rammer udvidelsestekst først. Bevidst ikke ændret (selvkritik, se `09`). |
| `createAction`-prioritet på Generér-stien. | **Bevidst ikke rettet** (designvalg; problemet vises stadig på Generér-stien). Se `09`. |
| `suggestFromIdea` kopierer kun idé til `draft.prompt` i instrumental-grenen. | **Bevidst ikke rettet:** tekst-grenen går via bekræftelsesarket — et bevidst mønster. Se `09`. |
