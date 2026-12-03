The portrait speech fixture is synthetic Danish speech generated for the tests.
It contains no personal recording.

Generated with eSpeak-ng using Danish at 170 words per minute, then converted
to mono, signed 16-bit PCM at 16 kHz.

The text is "Hej. Jeg læser en lille tekst, mens figuren taler og blinker.
Nu prøver vi igen. Tak for i dag."

The Cubism integration test plays the clip through ChristelPlayer, including
its actual AVAudioPlayer metering, and checks blink, mouth and breath pixels.
Live synthesis and voice quality remain separate device checks.

`reference-stereo.m4a` supplies one second of synthetic stereo AAC at
44.1 kHz (440 Hz left, 900 Hz right). The song-reference import test also
reads a copy with an incorrect MP3 extension. Regenerate it with
`ffmpeg -f lavfi -i "aevalsrc=0.2*sin(2*PI*440*t)|0.3*sin(2*PI*900*t):s=44100:d=1" -c:a aac -b:a 64k -movflags +faststart reference-stereo.m4a`.
