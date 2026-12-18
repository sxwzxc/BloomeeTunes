# BloomeeTunes

BloomeeTunes plays library tracks and can create alternative audio for a
supported local track without changing the song or its place in the library.

## Language

**Track**:
A song with one library identity, regardless of the audio used to play it.

**Playback mode**:
The original, vocals, or instrumental audio actually being played for a track.

**Preferred playback mode**:
The user's selection for subsequent tracks. A track with no ready stem plays
the original without changing that preference.

**Stem bundle**:
A matched pair of vocals and instrumental audio derived from the same revision
of the same track, with identical timing.

**Separation job**:
A request to obtain a verified stem bundle for a supported local track.

**Separation queue**:
The running and waiting separation jobs, independent of the playback queue.

**Playback preload**:
Audio prepared for the upcoming track without changing what is currently playing.
_Avoid_: AI lookahead

**AI lookahead**:
Low-priority separation for the upcoming track. The track does not have to wait
for it to finish before being played.
