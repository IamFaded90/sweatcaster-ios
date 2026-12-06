# iPhone music radio

Implemented locally, not yet shipped in an IPA.

Music → Dit mix · lokal AI and Spiller nu → Lav eller ændr mit mix open the same persistent draft. The user can describe music, choose a local model or Auto, set a favourites proportion, choose a seed song, revise with natural language, reorder/remove tracks, save a playlist, start playback, or replace only the upcoming queue. Closing the sheet keeps the draft and the running preparation. Stop cancels it without replacing the last completed mix.

Auto prefers Apple Foundation Models when available, then the selected ready phone model, then another ready local model. Planning and ordering use PhoneModels.reply and its existing memory/cancellation controls. The model only supplies a search plan and validated candidate indices. No model is downloaded automatically and no cloud or PC inference is used. Music ranking uses catalogue metadata; it does not measure BPM, vocal content or musical key from the audio.

Online discovery adapts Mixtape's public YouTube Music song search and RDAMVM seed-radio requests to URLSession and MusicTrack. Search falls back to the existing public MusicCatalog search. The integration uses no account cookies. Public catalogue behaviour may change. Playback continues through the existing MusicPlayer/YouTubeKit path. This adds no Mixtape app, login flow, player or UI dependency.

Kun hentet musik is a strict branch before all catalogue requests and checks that audio files actually exist. Without an internet connection, online-search failure also falls back to actual downloaded files. AI cannot invent a URL or track ID. Requests and metadata are bounded, output IDs are validated, duplicates removed, and long mixes filtered. Local AI failure is disclosed instead of reported as successful AI curation.

The host no longer pauses MusicPlayer (which previously cancelled the host itself). It starts separately once the selected track is ready, ducks only the music player's volume, and restores volume on stop, cancellation, completion or a track change. Preparation over eight seconds is skipped; announcements have a 25-second upper limit. Late synthesis results are cancelled before playback. All other speech keeps the previous pause-music default.

## Source and licence

- https://github.com/alexcding/Mixtape
- Revision: 05753687640ef7cf8af931af4815dd106b63dcaa
- Adapted YTMusicClient, RadioQueueParser and SearchResponseParser.
- Original MIT notice and both copyright holders are included in App/Mixtape-LICENSE.txt, bundled in the app and accessible from the mix screen.

## Validation

- `tools/check_music_radio.sh`: 9 Foundation-only tests passed in Swift 6.2.1 / Swift 5 language mode, without networking. Includes the hard offline boundary, unavailable-file filtering, network fallback, real renderer shapes, invalid AI indices, duplicates, ranking, favourites blending, draft persistence and preservation of current/history queue entries.
- `tools/check_music_snapshot.sh`: 10 playback-state regression tests passed.
- Direct unauthenticated catalogue requests returned HTTP 200. The production Swift parser decoded 20 unique search songs and 37 seed-radio songs from these responses. Raw responses remain untracked under .build.
- Swift syntax check passed for changed UI, voice, playback and radio files. verify_project.py passed, including source, test and licence-resource wiring. git diff --check passed.
- Windows cannot run SwiftUI, AVAudioSession or an actual iPhone local model. No iOS runtime validation or new build is claimed.

## iPhone checks before release

1. PC off, internet on: generate a house mix with Auto, a downloaded model and a favourite seed; start and confirm that the next song plays.
2. Airplane mode: select Kun hentet musik, generate/revise using downloaded songs, and play them. No internet/PC error should appear.
3. During a song, request more energy or less vocals, review the proposal, then use Brug som de næste sange. Current playback position must continue unchanged. Repeat while paused; it must stay paused.
4. Remove/reorder songs, save a playlist, close/reopen the sheet, and relaunch the app. The draft must survive without autoplay.
5. Cancel during planning, discovery and ordering, then retry. An old operation must not overwrite the new result.
6. Enable a downloaded host voice. Music must start without waiting, briefly duck during speech and recover afterward. Stop, skip or switch to spoken chat during synthesis; no stale host audio may play later. A missing/slow voice must not prevent the next track.

MusicCatalogTests includes iOS-host integration cases for uninterrupted queue replacement, speech that does not pause music, cancelled late speech, and automatic progression through two downloaded audio files. These tests are added but have not been executed on Windows.
