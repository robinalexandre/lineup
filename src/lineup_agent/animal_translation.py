"""Animal translation, beta (docs/animal-translation.md): the sounds of one animal learned
from the user's own recordings, each tagged with a few words of context ("before food",
"at the door"), and the likeliest of those contexts proposed for a new recording, with how
sure the code is. A sound has no universal meaning: the code learns this one animal only,
and what it answers is a guess, said as one.

Everything runs on the server, standard library only: the audio is decoded (WAV natively;
anything else through PyAV when installed or ffmpeg when on the path), described by a
log-mel spectrogram's statistics (``describe``), and a nearest-centroid classifier over
those descriptions (``fit``, ``guess``) tells the contexts apart. No model is downloaded,
nothing leaves the machine.
"""

from __future__ import annotations

import base64
import cmath
import importlib.util
import io
import json
import logging
import math
import os
import re
import shutil
import subprocess
import uuid
import wave
from array import array
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

# What the training needs before a guess is proposed: this many recordings of each of at
# least this many contexts. A context with fewer takes no part in the guesses yet.
MIN_PER_CONTEXT = 3
MIN_CONTEXTS = 2
MAX_RECORDINGS = 500
CONTEXT_LIMIT = 40
ANIMAL_LIMIT = 40
NAME_LIMIT = 80
# One recording as sent, before decoding (a minute of WAV at 44.1 kHz stereo is 10 MB).
AUDIO_LIMIT = 12 * 1024 * 1024
ID = re.compile(r"^a[0-9a-f]{12}$")

SAMPLE_RATE = 16_000
FRAME = 512
HOP = 256
MEL_BANDS = 24
MEL_LOW_HZ = 150.0
MEL_HIGH_HZ = 7_500.0
# Of the sound found, this much is described at most; a meow lasts a second or two.
MAX_SECONDS = 8.0
MIN_SECONDS = 0.15
# At most this long is decoded, whatever was sent.
DECODE_SECONDS = 60
# A frame quieter than this share of the loudest is silence around the sound.
QUIET = 0.1
# The sureness words: the best context's probability at or above these.
HIGH = 0.75
MEDIUM = 0.5
# A sound this many spreads from its nearest centroid is unlike anything learned.
FAR = 3.0

# The kinds kept and served: a data URL's media type, or a file's extension, to the
# extension and the media type the file is served with.
KINDS: dict[str, tuple[str, str]] = {
    "audio/wav": ("wav", "audio/wav"),
    "audio/x-wav": ("wav", "audio/wav"),
    "audio/wave": ("wav", "audio/wav"),
    "audio/vnd.wave": ("wav", "audio/wav"),
    "audio/mp4": ("m4a", "audio/mp4"),
    "audio/x-m4a": ("m4a", "audio/mp4"),
    "audio/m4a": ("m4a", "audio/mp4"),
    "audio/aac": ("aac", "audio/aac"),
    "audio/mpeg": ("mp3", "audio/mpeg"),
    "audio/mp3": ("mp3", "audio/mpeg"),
    "audio/ogg": ("ogg", "audio/ogg"),
    "audio/opus": ("ogg", "audio/ogg"),
    "audio/webm": ("webm", "audio/webm"),
    "audio/flac": ("flac", "audio/flac"),
    "audio/x-flac": ("flac", "audio/flac"),
    "audio/x-caf": ("caf", "audio/x-caf"),
    "audio/amr": ("amr", "audio/amr"),
    "audio/3gpp": ("3gp", "audio/3gpp"),
}
BY_EXTENSION: dict[str, tuple[str, str]] = {ext: (ext, media) for ext, media in KINDS.values()}
UNKNOWN_KIND = ("bin", "application/octet-stream")
_DATA_URL = re.compile(r"^data:([a-z0-9.+/-]+)?(;[a-z0-9=-]+)*;base64,", re.IGNORECASE)


class AnimalError(ValueError):
    def __init__(self, field_name: str, detail: str) -> None:
        super().__init__(detail)
        self.field = field_name


class AudioError(AnimalError):
    def __init__(self, detail: str) -> None:
        super().__init__("audio", detail)


class NotTrained(Exception):
    pass


# --- Decoding ------------------------------------------------------------------------------------


def decoders() -> list[str]:
    """How this server reads what is not WAV: ``pyav``, ``ffmpeg``, or nothing."""
    found = []
    if importlib.util.find_spec("av") is not None:
        found.append("pyav")
    if shutil.which("ffmpeg"):
        found.append("ffmpeg")
    return found


def decode(data: bytes) -> list[float]:
    """The recording as mono samples at 16 kHz, in -1..1."""
    if not data:
        raise AudioError("The recording is empty.")
    if data[:4] == b"RIFF" and data[8:12] == b"WAVE":
        return _decode_wav(data)
    for decoder in decoders():
        samples = _decode_av(data) if decoder == "pyav" else _decode_ffmpeg(data)
        if samples:
            return samples
        raise AudioError("The recording could not be decoded: is it an audio file?")
    raise AudioError(
        "Only WAV files are read on this server: send a WAV, or install the voice or video "
        "extra (PyAV) or ffmpeg to read M4A, MP3 and the other formats."
    )


def _decode_wav(data: bytes) -> list[float]:
    try:
        with wave.open(io.BytesIO(data)) as reader:
            channels, width = reader.getnchannels(), reader.getsampwidth()
            rate = reader.getframerate()
            frames = reader.readframes(min(reader.getnframes(), DECODE_SECONDS * rate))
    except (wave.Error, EOFError, ValueError) as exc:
        raise AudioError(f"The WAV file could not be read: {exc}") from exc
    if channels < 1 or rate < 1000:
        raise AudioError("The WAV file has no channel or an unusable rate.")
    if width == 1:
        values = [(b - 128) / 128.0 for b in frames]
    elif width == 2:
        shorts = array("h")
        shorts.frombytes(frames[: len(frames) - len(frames) % 2])
        values = [s / 32768.0 for s in shorts]
    elif width == 3:
        values = [
            int.from_bytes(frames[i : i + 3], "little", signed=True) / 8_388_608.0
            for i in range(0, len(frames) - 2, 3)
        ]
    elif width == 4:
        ints = array("i")
        ints.frombytes(frames[: len(frames) - len(frames) % 4])
        values = [s / 2_147_483_648.0 for s in ints]
    else:
        raise AudioError(f"WAV samples of {width} bytes are not supported.")
    if channels > 1:
        values = [
            sum(values[i : i + channels]) / channels
            for i in range(0, len(values) - channels + 1, channels)
        ]
    return _resample(values, rate)


def _decode_av(data: bytes) -> list[float]:
    import av  # the voice or video extra

    limit = DECODE_SECONDS * SAMPLE_RATE
    shorts = array("h")
    try:
        with av.open(io.BytesIO(data)) as container:
            stream = next((s for s in container.streams if s.type == "audio"), None)
            if stream is None:
                raise AudioError("The file holds no audio.")
            resampler = av.AudioResampler(format="s16", layout="mono", rate=SAMPLE_RATE)
            for frame in container.decode(stream):
                for out in resampler.resample(frame):
                    shorts.frombytes(bytes(out.planes[0])[: out.samples * 2])
                if len(shorts) >= limit:
                    break
            if len(shorts) < limit:
                for out in resampler.resample(None):
                    shorts.frombytes(bytes(out.planes[0])[: out.samples * 2])
    except AudioError:
        raise
    except Exception as exc:  # PyAV raises its own hierarchy and OSError alike
        raise AudioError(f"The recording could not be decoded: {exc}") from exc
    return [s / 32768.0 for s in shorts[:limit]]


def _decode_ffmpeg(data: bytes) -> list[float]:
    command = [
        "ffmpeg",
        "-nostdin",
        "-loglevel",
        "error",
        "-i",
        "pipe:0",
        "-t",
        str(DECODE_SECONDS),
        "-f",
        "s16le",
        "-ac",
        "1",
        "-ar",
        str(SAMPLE_RATE),
        "pipe:1",
    ]
    try:
        run = subprocess.run(command, input=data, capture_output=True, timeout=120, check=False)  # noqa: S603
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise AudioError(f"ffmpeg could not decode the recording: {exc}") from exc
    if run.returncode != 0:
        detail = run.stderr.decode(errors="replace").strip().splitlines()
        why = detail[-1] if detail else "unknown"
        raise AudioError(f"ffmpeg could not decode the recording: {why}")
    shorts = array("h")
    shorts.frombytes(run.stdout[: len(run.stdout) - len(run.stdout) % 2])
    return [s / 32768.0 for s in shorts]


def _resample(samples: list[float], rate: int) -> list[float]:
    """Linear interpolation to 16 kHz: enough for the bands the description reads."""
    if rate == SAMPLE_RATE or not samples:
        return samples
    count = int(len(samples) * SAMPLE_RATE / rate)
    step = rate / SAMPLE_RATE
    last = len(samples) - 1
    out = []
    for i in range(count):
        position = i * step
        j = min(int(position), last)
        fraction = position - j
        a = samples[j]
        b = samples[j + 1] if j < last else a
        out.append(a + (b - a) * fraction)
    return out


# --- The description -----------------------------------------------------------------------------


def _bit_reversal(n: int) -> list[int]:
    bits = n.bit_length() - 1
    return [int(f"{i:0{bits}b}"[::-1], 2) for i in range(n)]


_REVERSED = _bit_reversal(FRAME)
_TWIDDLES = [cmath.exp(-2j * math.pi * k / FRAME) for k in range(FRAME // 2)]
_WINDOW = [0.5 - 0.5 * math.cos(2 * math.pi * i / FRAME) for i in range(FRAME)]


def fft(values: list[complex]) -> list[complex]:
    """Radix-2 FFT of ``FRAME`` complex values."""
    out = [values[i] for i in _REVERSED]
    size = 2
    while size <= FRAME:
        half = size // 2
        stride = FRAME // size
        for start in range(0, FRAME, size):
            for k in range(half):
                w = _TWIDDLES[k * stride]
                a = out[start + k]
                b = out[start + k + half] * w
                out[start + k] = a + b
                out[start + k + half] = a - b
        size *= 2
    return out


def _power_pair(first: list[float], second: list[float]) -> tuple[list[float], list[float]]:
    """The power spectra of two real frames from one complex FFT."""
    spectrum = fft([complex(a, b) for a, b in zip(first, second, strict=True)])
    bins = FRAME // 2 + 1
    left, right = [], []
    for k in range(bins):
        z = spectrum[k]
        mirrored = spectrum[(FRAME - k) % FRAME].conjugate()
        x = (z + mirrored) / 2
        y = (z - mirrored) / 2j
        left.append(x.real * x.real + x.imag * x.imag)
        right.append(y.real * y.real + y.imag * y.imag)
    return left, right


def _hz_to_mel(hz: float) -> float:
    return 2595.0 * math.log10(1.0 + hz / 700.0)


def _mel_to_hz(mel: float) -> float:
    return 700.0 * (10.0 ** (mel / 2595.0) - 1.0)


def _filterbank() -> list[tuple[int, list[float]]]:
    """``MEL_BANDS`` triangular filters, each as its first bin and its weights."""
    low, high = _hz_to_mel(MEL_LOW_HZ), _hz_to_mel(MEL_HIGH_HZ)
    points = [_mel_to_hz(low + (high - low) * i / (MEL_BANDS + 1)) for i in range(MEL_BANDS + 2)]
    bins = [int(math.floor((FRAME + 1) * hz / SAMPLE_RATE)) for hz in points]
    filters = []
    for band in range(MEL_BANDS):
        start, centre, end = bins[band], bins[band + 1], bins[band + 2]
        centre = max(centre, start + 1)
        end = max(end, centre + 1)
        weights = [(k - start) / (centre - start) for k in range(start, centre)]
        weights += [(end - k) / (end - centre) for k in range(centre, end)]
        filters.append((start, weights))
    return filters


_FILTERS = _filterbank()


def _frame_rms(samples: list[float]) -> list[float]:
    out = []
    for start in range(0, max(len(samples) - FRAME, 0) + 1, HOP):
        chunk = samples[start : start + FRAME]
        out.append(math.sqrt(sum(v * v for v in chunk) / len(chunk)))
    return out


def describe(samples: list[float]) -> tuple[list[float], float]:
    """The recording as a fixed-size vector, and the seconds of sound it describes: the
    sound found between the first and the last loud frame, its log-mel bands' mean, spread
    and movement over time, and its length. Loudness is normalised away, so a recording
    made nearer the animal describes the same."""
    if len(samples) < FRAME:
        raise AudioError("The recording is too short to describe.")
    offset = sum(samples) / len(samples)
    samples = [v - offset for v in samples]
    peak = max(abs(v) for v in samples)
    if peak < 1e-4:
        raise AudioError("The recording is silent.")
    samples = [v / peak for v in samples]
    rms = _frame_rms(samples)
    loudest = max(rms)
    loud = [i for i, value in enumerate(rms) if value >= loudest * QUIET]
    first, last = loud[0], loud[-1]
    seconds = ((last - first) * HOP + FRAME) / SAMPLE_RATE
    if seconds < MIN_SECONDS:
        raise AudioError("The sound found is too short: less than a sixth of a second.")
    last = min(last, first + int(MAX_SECONDS * SAMPLE_RATE / HOP))
    frames = [
        [v * w for v, w in zip(samples[i * HOP : i * HOP + FRAME], _WINDOW, strict=True)]
        for i in range(first, last + 1)
    ]
    if len(frames) % 2:
        frames.append(frames[-1])
    spectra: list[list[float]] = []
    for i in range(0, len(frames), 2):
        spectra.extend(_power_pair(frames[i], frames[i + 1]))
    mels = [
        [
            math.log10(sum(w * spectrum[start + k] for k, w in enumerate(weights)) + 1e-10)
            for start, weights in _FILTERS
        ]
        for spectrum in spectra
    ]
    count = len(mels)
    means = [sum(frame[b] for frame in mels) / count for b in range(MEL_BANDS)]
    spreads = [
        math.sqrt(sum((frame[b] - means[b]) ** 2 for frame in mels) / count)
        for b in range(MEL_BANDS)
    ]
    if count > 1:
        moves = [
            sum(abs(mels[i][b] - mels[i - 1][b]) for i in range(1, count)) / (count - 1)
            for b in range(MEL_BANDS)
        ]
    else:
        moves = [0.0] * MEL_BANDS
    return [*means, *spreads, *moves, math.log(seconds)], round(seconds, 2)


# --- The classifier ------------------------------------------------------------------------------


@dataclass(frozen=True)
class Model:
    contexts: list[str]
    centroids: list[list[float]]
    centre: list[float]
    scale: list[float]
    spread: float

    def _standardise(self, vector: list[float]) -> list[float]:
        return [(v - m) / s for v, m, s in zip(vector, self.centre, self.scale, strict=True)]

    def distances(self, vector: list[float]) -> list[float]:
        point = self._standardise(vector)
        return [math.dist(point, centroid) for centroid in self.centroids]


def ready_contexts(recordings: list[dict[str, Any]]) -> list[str]:
    counts = Counter(r["context"] for r in recordings)
    return [context for context, n in counts.items() if n >= MIN_PER_CONTEXT]


def fit(recordings: list[dict[str, Any]]) -> Model | None:
    """A nearest-centroid model over the contexts with enough recordings, in a space where
    every dimension counts the same; None until enough is learned."""
    contexts = sorted(ready_contexts(recordings))
    if len(contexts) < MIN_CONTEXTS:
        return None
    used = [r for r in recordings if r["context"] in contexts]
    vectors = [list(map(float, r["features"])) for r in used]
    dims = len(vectors[0])
    centre = [sum(v[d] for v in vectors) / len(vectors) for d in range(dims)]
    deviations = [
        math.sqrt(sum((v[d] - centre[d]) ** 2 for v in vectors) / len(vectors)) for d in range(dims)
    ]
    floor = max(sum(deviations) / dims * 0.1, 1e-6)
    scale = [max(s, floor) for s in deviations]
    points = [[(v[d] - centre[d]) / scale[d] for d in range(dims)] for v in vectors]
    centroids = []
    squares, members = 0.0, 0
    for context in contexts:
        own = [p for p, r in zip(points, used, strict=True) if r["context"] == context]
        centroid = [sum(p[d] for p in own) / len(own) for d in range(dims)]
        centroids.append(centroid)
        squares += sum(math.dist(p, centroid) ** 2 for p in own)
        members += len(own)
    spread = max(math.sqrt(squares / members), math.sqrt(dims) / 4)
    return Model(contexts, centroids, centre, scale, spread)


def guess(model: Model, vector: list[float]) -> dict[str, Any]:
    """The likeliest context and how sure the code is, as probabilities over the contexts
    learned: a Gaussian of the model's spread around each centroid."""
    distances = model.distances(vector)
    weights = [math.exp(-(d * d) / (2 * model.spread * model.spread)) for d in distances]
    total = sum(weights) or 1.0
    order = sorted(range(len(distances)), key=lambda i: distances[i])
    ranking = [
        {"context": model.contexts[i], "probability": round(weights[i] / total, 3)} for i in order
    ]
    best = ranking[0]
    nearest = distances[order[0]]
    confidence = best["probability"]
    level = "high" if confidence >= HIGH else "medium" if confidence >= MEDIUM else "low"
    familiar = nearest <= FAR * model.spread
    if not familiar:
        level = "low"
    return {
        "context": best["context"],
        "confidence": confidence,
        "level": level,
        "familiar": familiar,
        "ranking": ranking,
    }


def training(recordings: list[dict[str, Any]]) -> dict[str, Any]:
    """Where the training stands: each context's count and what it still misses, and how
    many recordings at least are needed before the first guess."""
    counts = Counter(r["context"] for r in recordings)
    contexts = [
        {"context": context, "count": n, "missing": max(0, MIN_PER_CONTEXT - n)}
        for context, n in sorted(counts.items(), key=lambda item: (-item[1], item[0]))
    ]
    missing = [item["missing"] for item in contexts]
    missing += [MIN_PER_CONTEXT] * max(0, MIN_CONTEXTS - len(missing))
    ready = sum(1 for item in contexts if item["missing"] == 0)
    return {
        "trained": ready >= MIN_CONTEXTS,
        "recordings": len(recordings),
        "contexts": contexts,
        "ready_contexts": ready,
        "min_per_context": MIN_PER_CONTEXT,
        "min_contexts": MIN_CONTEXTS,
        "missing_recordings": sum(sorted(missing)[:MIN_CONTEXTS]),
    }


# --- The store -----------------------------------------------------------------------------------


def _now() -> str:
    return datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def clean_context(value: Any) -> str:
    if not isinstance(value, str):
        raise AnimalError("context", "context must be a few words.")
    words = " ".join(value.split())
    if not words:
        raise AnimalError("context", "context must be a few words.")
    if len(words) > CONTEXT_LIMIT:
        raise AnimalError("context", f"context is at most {CONTEXT_LIMIT} characters.")
    return words


def clean_animal(value: Any) -> str | None:
    if value is None:
        return None
    if not isinstance(value, str):
        raise AnimalError("animal", "animal must be a name.")
    words = " ".join(value.split())
    if len(words) > ANIMAL_LIMIT:
        raise AnimalError("animal", f"animal is at most {ANIMAL_LIMIT} characters.")
    return words or None


def read_audio(body: dict[str, Any]) -> tuple[bytes, tuple[str, str]]:
    """The ``audio`` field (a data URL or bare base64) as bytes, and the kind it is kept as
    (from the data URL's type, else from ``name``'s extension)."""
    raw = body.get("audio")
    if not isinstance(raw, str) or not raw.strip():
        raise AudioError("audio must be the recording, as a base64 data URL.")
    media = None
    if match := _DATA_URL.match(raw):
        media = (match.group(1) or "").lower() or None
        raw = raw[match.end() :]
    if len(raw) > AUDIO_LIMIT * 4 // 3 + 4:
        raise AudioError(f"The recording is over {AUDIO_LIMIT // (1024 * 1024)} MB.")
    try:
        data = base64.b64decode("".join(raw.split()), validate=True)
    except (ValueError, TypeError) as exc:
        raise AudioError("audio is not valid base64.") from exc
    if len(data) > AUDIO_LIMIT:
        raise AudioError(f"The recording is over {AUDIO_LIMIT // (1024 * 1024)} MB.")
    kind = KINDS.get(media or "")
    if kind is None:
        name = body.get("name")
        extension = Path(name).suffix.lower().lstrip(".") if isinstance(name, str) else ""
        kind = BY_EXTENSION.get(extension, UNKNOWN_KIND)
    if data[:4] == b"RIFF" and data[8:12] == b"WAVE":
        kind = BY_EXTENSION["wav"]
    return data, kind


def clean_name(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    name = " ".join(Path(value).name.split())
    return name[:NAME_LIMIT] or None


@dataclass
class AnimalSoundStore:
    """The recordings and their contexts under one folder: ``recordings.json`` (the animal's
    name, every recording with its description) and one audio file per recording, named
    by the code. Written through a temporary file, mode 600."""

    directory: Path
    on_changed: list[Callable[[], None]] = field(default_factory=list)

    def __post_init__(self) -> None:
        self.directory = Path(self.directory)

    @property
    def _file(self) -> Path:
        return self.directory / "recordings.json"

    def _read(self) -> dict[str, Any]:
        try:
            data = json.loads(self._file.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return {"animal": None, "recordings": []}
        except (OSError, ValueError) as exc:
            log.warning("Recordings %s unreadable (%s): none shown", self._file, exc)
            return {"animal": None, "recordings": []}
        if not isinstance(data, dict):
            return {"animal": None, "recordings": []}
        recordings = [
            r
            for r in data.get("recordings") or []
            if isinstance(r, dict)
            and ID.match(str(r.get("id")))
            and isinstance(r.get("features"), list)
        ]
        animal = data.get("animal")
        return {"animal": animal if isinstance(animal, str) else None, "recordings": recordings}

    def _save(self, data: dict[str, Any]) -> None:
        self.directory.mkdir(parents=True, exist_ok=True)
        tmp = self._file.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(self._file)
        for callback in self.on_changed:
            try:
                callback()
            except Exception:
                log.exception("an animal translation listener failed")

    @staticmethod
    def public(recording: dict[str, Any]) -> dict[str, Any]:
        return {key: value for key, value in recording.items() if key != "features"}

    def recordings(self) -> list[dict[str, Any]]:
        return self._read()["recordings"]

    def get(self, recording_id: str) -> dict[str, Any] | None:
        return next((r for r in self.recordings() if r["id"] == recording_id), None)

    def animal(self) -> str | None:
        return self._read()["animal"]

    def set_animal(self, name: str | None) -> None:
        data = self._read()
        data["animal"] = name
        self._save(data)

    def state(self) -> dict[str, Any]:
        data = self._read()
        recordings = data["recordings"]
        return {
            "beta": True,
            "animal": data["animal"],
            "training": training(recordings),
            "recordings": [self.public(r) for r in reversed(recordings)],
            "decoders": decoders(),
        }

    def model(self) -> Model | None:
        return fit(self.recordings())

    def add(
        self, context: str, audio: bytes, kind: tuple[str, str], name: str | None
    ) -> dict[str, Any]:
        """Describes the recording (CPU work: call off the event loop) and keeps it."""
        data = self._read()
        if len(data["recordings"]) >= MAX_RECORDINGS:
            raise AnimalError("audio", f"At most {MAX_RECORDINGS} recordings are kept.")
        features, seconds = describe(decode(audio))
        known = {r["context"].casefold(): r["context"] for r in data["recordings"]}
        recording = {
            "id": "a" + uuid.uuid4().hex[:12],
            "context": known.get(context.casefold(), context),
            "name": name,
            "kind": kind[0],
            "media_type": kind[1],
            "seconds": seconds,
            "added_at": _now(),
            "features": [round(v, 5) for v in features],
        }
        self.directory.mkdir(parents=True, exist_ok=True)
        path = self._audio_file(recording)
        tmp = path.with_suffix(".tmp")
        tmp.write_bytes(audio)
        os.chmod(tmp, 0o600)
        tmp.replace(path)
        data["recordings"].append(recording)
        self._save(data)
        return recording

    def relabel(self, recording_id: str, context: str) -> dict[str, Any] | None:
        data = self._read()
        for recording in data["recordings"]:
            if recording["id"] == recording_id:
                known = {r["context"].casefold(): r["context"] for r in data["recordings"]}
                recording["context"] = known.get(context.casefold(), context)
                self._save(data)
                return recording
        return None

    def delete(self, recording_id: str) -> bool:
        data = self._read()
        kept = [r for r in data["recordings"] if r["id"] != recording_id]
        if len(kept) == len(data["recordings"]):
            return False
        gone = next(r for r in data["recordings"] if r["id"] == recording_id)
        data["recordings"] = kept
        self._save(data)
        self._audio_file(gone).unlink(missing_ok=True)
        return True

    def _audio_file(self, recording: dict[str, Any]) -> Path:
        kind = str(recording.get("kind") or "bin")
        extension = kind if kind in BY_EXTENSION or kind == "bin" else "bin"
        return self.directory / f"{recording['id']}.{extension}"

    def audio(self, recording_id: str) -> tuple[Path, str] | None:
        recording = self.get(recording_id)
        if recording is None:
            return None
        path = self._audio_file(recording)
        if not path.is_file():
            return None
        return path, str(recording.get("media_type") or UNKNOWN_KIND[1])

    def interpret(self, audio: bytes) -> dict[str, Any]:
        """The likeliest context for a new recording (CPU work: call off the event loop)."""
        model = self.model()
        if model is None:
            raise NotTrained
        features, seconds = describe(decode(audio))
        return {"guess": guess(model, features), "seconds": seconds}
