# Animal translation (beta)

| | |
|---|---|
| **What it does** | Learns the sounds of one animal, yours, from your own recordings (a phone's voice memos, a camera's clip), each tagged with two or three words of context ("before food", "at the door", "wants a cuddle", "litter box"). Once it has learned enough, a new recording gets the likeliest of those contexts, with how sure the code is, said as a guess. A sound has no universal meaning: this learns your animal's own vocabulary with you, nothing more. **Beta.** |
| **What you need** | The hub for the Lineup app ([hub.md](hub.md)): `HUB_ENABLED=true` and `PUBLIC_URL`. To read anything but WAV files (M4A voice memos, MP3…), PyAV (the `voice` or `video` extra, in the Docker image with `EXTRAS=…,voice`) or `ffmpeg` on the server; the screen says which formats the server reads. |
| **Settings** | `ANIMAL_TRANSLATION_ENABLED=true`, `ANIMAL_TRANSLATION_DIR`. All of them: [settings.md](settings.md#animal-translation-beta). |
| **Check it works** | In Lineup, open Animal translation (Perso): it says it is not trained yet and how many recordings it needs. Add three recordings of one context and three of another; the screen then offers "Interpret a recording". |
| **Verified** | The test suite only, on synthetic sounds and a simulated app; never run on a real animal's recordings yet. PyAV and ffmpeg decoding are tested against stand-ins. |

Everything stays on the server: the recordings under `DATA_DIR/animal-translation` (or
`ANIMAL_TRANSLATION_DIR`), mode 600, and the learning is plain code, no model downloaded
and nothing sent out. Lineup shows it through the Hub API
([hub-api.md](hub-api.md#37-animal-translation-beta)). The assistant has no tool for it
in this version: the screen is the way in.

## Training

The screen starts in the "not trained yet" state and says what it needs: at least **3
recordings** of each of at least **2 contexts**. Each recording is a real audio file of the
animal's sound, with its context in a few words. The same words again (whatever the case)
are the same context. A context with fewer than three recordings is kept but takes no part
in the guesses until it has three.

Importing is one form: pick one or several files from the phone or the computer, type the
context, send. The browser converts what it can read to WAV first, so the server needs no
decoder for those files; a file it cannot read is sent as it is and the server decodes it
with PyAV or ffmpeg when it has one. A recording can be re-tagged or deleted later, and
played back from the screen.

## What a guess is

Each recording is described by its sound alone: the loudest stretch is found, its
log-mel spectrogram (24 bands between 150 and 7 500 Hz) summarised by each band's mean,
spread and movement over time, plus the length, 73 numbers in all; loudness is normalised
away. The contexts learned become the centres of those descriptions, and a new recording
goes to the nearest centre, with a probability per context from how far each is.

The answer is the likeliest context, its probability as the confidence, and a word for it:
`high` (at or above 0.75), `medium` (0.5) or `low`. A sound unlike anything learned is said
so (`familiar: false`) and is always `low`. The screen presents every answer as a
supposition, never as a translation, and offers to add the recording to the training with
the right context: that is how the model gets better.

## Not in this version

Context picked up by itself from the PetKit feeder or litter box (a meal coming, a visit
to the litter box right after), and recordings taken from a room camera's microphone.
Both are possible later on the same store.
