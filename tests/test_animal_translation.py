"""Animal translation, under test: the audio decoded and described, the classifier, the store and
the hub's routes (docs/hub-api.md §40)."""

import base64
import io
import math
import random
import stat
import struct
import subprocess
import wave

import pytest
from fastapi.testclient import TestClient

from lineup_agent import animal_translation as at
from lineup_agent import main
from lineup_agent.animal_translation import AnimalSoundStore, AudioError
from lineup_agent.config import get_settings
from tests.test_hub_guides import AGENT_TOKEN, BASE, _pair, assert_error

RATE = at.SAMPLE_RATE


def tone(freq, seconds=1.0, rate=RATE, vibrato=0.0, noise=0.02, seed=0):
    """A synthetic call: a tone with a harmonic, an envelope, some noise."""
    rng = random.Random(seed)
    out = []
    for i in range(int(seconds * rate)):
        t = i / rate
        f = freq * (1 + vibrato * math.sin(2 * math.pi * 5 * t))
        envelope = math.sin(math.pi * t / seconds)
        voice = 0.6 * math.sin(2 * math.pi * f * t) + 0.3 * math.sin(2 * math.pi * 2 * f * t)
        out.append(envelope * voice + noise * rng.uniform(-1, 1))
    return out


def wav(samples, rate=RATE, channels=1, width=2):
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as writer:
        writer.setnchannels(channels)
        writer.setsampwidth(width)
        writer.setframerate(rate)
        frames = bytearray()
        for sample in samples:
            value = max(-1.0, min(1.0, sample))
            if width == 1:
                packed = struct.pack("<B", int(value * 127) + 128)
            elif width == 2:
                packed = struct.pack("<h", int(value * 32767))
            elif width == 3:
                packed = int(value * 8_388_607).to_bytes(3, "little", signed=True)
            else:
                packed = struct.pack("<i", int(value * 2_147_483_647))
            frames += packed * channels
        writer.writeframes(bytes(frames))
    return buffer.getvalue()


def data_url(data: bytes, media="audio/wav") -> str:
    return f"data:{media};base64," + base64.b64encode(data).decode()


def food(seed):
    rng = random.Random(seed)
    return tone(700 + rng.uniform(-40, 40), 0.8 + rng.uniform(-0.1, 0.1), vibrato=0.05, seed=seed)


def door(seed):
    rng = random.Random(seed)
    return tone(400 + rng.uniform(-30, 30), 1.6 + rng.uniform(-0.2, 0.2), seed=seed)


# --- The description ---------------------------------------------------------------------------


def test_the_fft_matches_a_plain_dft():
    rng = random.Random(1)
    values = [complex(rng.uniform(-1, 1), rng.uniform(-1, 1)) for _ in range(at.FRAME)]
    got = at.fft(values)
    for k in (0, 1, 7, 255, 300, 511):
        plain = sum(values[n] * cmath_exp(k, n) for n in range(at.FRAME))
        assert abs(plain - got[k]) < 1e-6


def cmath_exp(k, n):
    return complex(
        math.cos(-2 * math.pi * k * n / at.FRAME), math.sin(-2 * math.pi * k * n / at.FRAME)
    )


def test_a_description_has_a_fixed_size_and_ignores_loudness_and_silence_around():
    call = tone(600, 1.0)
    vector, seconds = at.describe([0.0] * 8000 + call + [0.0] * 8000)
    assert len(vector) == 3 * at.MEL_BANDS + 1
    assert 0.9 <= seconds <= 1.1
    quieter, _ = at.describe([v * 0.2 for v in call])
    assert max(abs(a - b) for a, b in zip(vector, quieter, strict=True)) < 0.5


def test_a_description_refuses_silence_and_a_blip():
    with pytest.raises(AudioError, match="silent"):
        at.describe([0.0] * RATE)
    with pytest.raises(AudioError, match="too short"):
        at.describe([0.0] * 4000 + [0.5, -0.5] * 200 + [0.0] * 4000)
    with pytest.raises(AudioError, match="too short to describe"):
        at.describe([0.1] * 100)


# --- The classifier ----------------------------------------------------------------------------


def learned(food_count=4, door_count=4):
    recordings = []
    for i in range(food_count):
        recordings.append({"context": "before food", "features": at.describe(food(i))[0]})
    for i in range(door_count):
        recordings.append({"context": "at the door", "features": at.describe(door(10 + i))[0]})
    return recordings


def test_the_model_needs_three_of_two_contexts():
    assert at.fit(learned(3, 2)) is None
    assert at.fit([]) is None
    model = at.fit(learned(3, 3))
    assert model is not None and model.contexts == ["at the door", "before food"]


def test_a_guess_names_the_nearest_context_with_its_probability():
    model = at.fit(learned())
    sure = at.guess(model, at.describe(food(99))[0])
    assert sure["context"] == "before food" and sure["level"] == "high" and sure["familiar"]
    assert sure["confidence"] >= 0.75
    assert [item["context"] for item in sure["ranking"]] == ["before food", "at the door"]
    assert abs(sum(item["probability"] for item in sure["ranking"]) - 1) < 0.01
    other = at.guess(model, at.describe(door(99))[0])
    assert other["context"] == "at the door"


def test_a_sound_unlike_anything_learned_is_said_so():
    model = at.fit(learned())
    rng = random.Random(3)
    noise = [rng.uniform(-1, 1) for _ in range(RATE)]
    result = at.guess(model, at.describe(noise)[0])
    assert result["familiar"] is False and result["level"] == "low"


def test_the_training_counts_what_is_missing():
    empty = at.training([])
    assert empty["trained"] is False and empty["missing_recordings"] == 6
    some = at.training(
        [{"context": "before food"}] * 3
        + [{"context": "at the door"}]
        + [{"context": "cuddle"}] * 2
    )
    assert some["trained"] is False and some["ready_contexts"] == 1
    assert some["missing_recordings"] == 1
    assert some["contexts"][0] == {"context": "before food", "count": 3, "missing": 0}
    assert some["contexts"][1] == {"context": "cuddle", "count": 2, "missing": 1}
    assert at.training([{"context": "a"}] * 3 + [{"context": "b"}] * 3)["trained"] is True


# --- Decoding ----------------------------------------------------------------------------------


@pytest.mark.parametrize("width", [1, 2, 3, 4])
def test_wav_files_are_read_in_every_width_and_resampled(width):
    samples = at.decode(wav(tone(500, 0.5, rate=44100), rate=44100, channels=2, width=width))
    assert abs(len(samples) - RATE // 2) <= 2
    assert max(abs(v) for v in samples) > 0.3


def test_a_broken_wav_and_an_empty_recording_are_refused():
    with pytest.raises(AudioError):
        at.decode(b"RIFF\x00\x00\x00\x00WAVEjunk")
    with pytest.raises(AudioError, match="empty"):
        at.decode(b"")


def test_without_a_decoder_only_wav_is_read(monkeypatch):
    monkeypatch.setattr(at, "decoders", lambda: [])
    with pytest.raises(AudioError, match="Only WAV"):
        at.decode(b"\x00\x00\x00\x20ftypM4A ")


def test_ffmpeg_decodes_the_rest(monkeypatch):
    seen = {}

    def fake_run(command, **kwargs):
        seen["command"] = command
        seen["input"] = kwargs["input"]
        pcm = struct.pack("<" + "h" * 4, 1000, -1000, 2000, -2000)
        return subprocess.CompletedProcess(command, 0, stdout=pcm, stderr=b"")

    monkeypatch.setattr(at, "decoders", lambda: ["ffmpeg"])
    monkeypatch.setattr(at.subprocess, "run", fake_run)
    samples = at.decode(b"\x00\x00\x00\x20ftypM4A ")
    assert seen["command"][0] == "ffmpeg" and seen["input"] == b"\x00\x00\x00\x20ftypM4A "
    assert len(samples) == 4 and abs(samples[2] - 2000 / 32768) < 1e-6

    def failing(command, **kwargs):
        return subprocess.CompletedProcess(command, 1, stdout=b"", stderr=b"Invalid data found")

    monkeypatch.setattr(at.subprocess, "run", failing)
    with pytest.raises(AudioError, match="Invalid data"):
        at.decode(b"\x00\x00\x00\x20ftypM4A ")


def test_the_audio_field_is_a_data_url_or_bare_base64():
    data = wav(tone(500, 0.3))
    got, kind = at.read_audio({"audio": data_url(data, "audio/x-m4a")})
    assert got == data and kind == ("wav", "audio/wav")  # a WAV is kept as one whatever is said
    got, kind = at.read_audio(
        {"audio": base64.b64encode(b"\x00\x00\x00\x20ftyp").decode(), "name": "memo.m4a"}
    )
    assert kind == ("m4a", "audio/mp4")
    _, kind = at.read_audio(
        {"audio": "data:audio/mpeg;base64," + base64.b64encode(b"ID3").decode()}
    )
    assert kind == ("mp3", "audio/mpeg")
    _, kind = at.read_audio({"audio": base64.b64encode(b"????").decode()})
    assert kind == at.UNKNOWN_KIND
    with pytest.raises(AudioError, match="base64"):
        at.read_audio({"audio": "data:audio/wav;base64,@@@"})
    with pytest.raises(AudioError):
        at.read_audio({"audio": ""})
    with pytest.raises(AudioError, match="over"):
        at.read_audio({"audio": "A" * (at.AUDIO_LIMIT * 4 // 3 + 8)})


def test_contexts_and_names_are_cleaned():
    assert at.clean_context("  before   food ") == "before food"
    with pytest.raises(at.AnimalError):
        at.clean_context("   ")
    with pytest.raises(at.AnimalError):
        at.clean_context("x" * 41)
    assert at.clean_animal(None) is None and at.clean_animal("  ") is None
    assert at.clean_name("/home/sam/some dir/memo 1.m4a") == "memo 1.m4a"
    assert at.clean_name(3) is None


# --- The store ---------------------------------------------------------------------------------


def test_the_store_keeps_recordings_their_audio_and_tells_listeners(tmp_path):
    store = AnimalSoundStore(tmp_path / "animal")
    changes = []
    store.on_changed.append(lambda: changes.append(1))
    audio = wav(food(1))
    first = store.add("Before food", audio, ("wav", "audio/wav"), "memo.wav")
    assert at.ID.match(first["id"]) and first["seconds"] > 0.5 and first["context"] == "Before food"
    path, media = store.audio(first["id"])
    assert path.read_bytes() == audio and media == "audio/wav"
    assert stat.S_IMODE(path.stat().st_mode) == 0o600
    assert stat.S_IMODE((tmp_path / "animal" / "recordings.json").stat().st_mode) == 0o600
    # The same words in another case are the same context, spelt as the first time.
    second = store.add("before FOOD", wav(food(2)), ("wav", "audio/wav"), None)
    assert second["context"] == "Before food"
    assert store.relabel(second["id"], "at the door")["context"] == "at the door"
    assert store.relabel("a000000000000", "x") is None
    state = store.state()
    assert [r["id"] for r in state["recordings"]] == [second["id"], first["id"]]
    assert "features" not in state["recordings"][0] and state["beta"] is True
    assert state["training"]["recordings"] == 2
    store.set_animal("Sam")
    assert store.state()["animal"] == "Sam"
    assert store.delete(first["id"]) and not path.exists()
    assert not store.delete(first["id"])
    assert len(changes) == 5


def test_the_store_interprets_once_trained(tmp_path):
    store = AnimalSoundStore(tmp_path / "animal")
    with pytest.raises(at.NotTrained):
        store.interpret(wav(food(50)))
    for i in range(3):
        store.add("before food", wav(food(i)), ("wav", "audio/wav"), None)
        store.add("at the door", wav(door(10 + i)), ("wav", "audio/wav"), None)
    result = store.interpret(wav(door(60)))
    assert result["guess"]["context"] == "at the door" and result["seconds"] > 1


def test_an_unreadable_file_shows_no_recording(tmp_path):
    (tmp_path / "recordings.json").write_text("{nope")
    assert AnimalSoundStore(tmp_path).state()["recordings"] == []


# --- The hub -----------------------------------------------------------------------------------


@pytest.fixture
def env(monkeypatch, tmp_path):
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", AGENT_TOKEN)
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("HUB_ENABLED", "true")
    monkeypatch.setenv("HUB_DIR", str(tmp_path / "hub"))
    monkeypatch.setenv("ANIMAL_TRANSLATION_ENABLED", "true")
    get_settings.cache_clear()
    yield tmp_path
    get_settings.cache_clear()


@pytest.fixture
def app(env):
    with TestClient(main.app) as client:
        client.headers["Authorization"] = f"Bearer {_pair(client)}"
        yield client


def post_recording(app, context, samples, **extra):
    return app.post(
        f"{BASE}/animal-translation/recordings",
        json={"context": context, "audio": data_url(wav(samples)), **extra},
    )


def test_the_screen_through_the_hub(app):
    state = app.get(f"{BASE}/animal-translation").json()
    assert state["beta"] is True and state["training"]["trained"] is False
    assert state["training"]["missing_recordings"] == 6 and state["recordings"] == []
    assert isinstance(state["decoders"], list)

    named = app.put(f"{BASE}/animal-translation", json={"animal": " Sam "}).json()
    assert named["animal"] == "Sam"
    assert_error(
        app.put(f"{BASE}/animal-translation", json={"animal": "x" * 50}), 422, "invalid", "animal"
    )

    created = post_recording(app, "before food", food(1), name="memo.wav")
    assert created.status_code == 201, created.text
    recording = created.json()["recording"]
    assert recording["context"] == "before food" and recording["name"] == "memo.wav"
    assert "features" not in recording and created.json()["training"]["recordings"] == 1

    assert_error(post_recording(app, "   ", food(2)), 422, "invalid", "context")
    assert_error(post_recording(app, "before food", [0.0] * RATE), 422, "invalid", "audio")
    assert_error(
        app.post(f"{BASE}/animal-translation/recordings", json={"context": "x", "audio": "nope!"}),
        422,
        "invalid",
        "audio",
    )

    relabelled = app.put(
        f"{BASE}/animal-translation/recordings/{recording['id']}", json={"context": "at the door"}
    )
    assert relabelled.json()["recording"]["context"] == "at the door"
    assert_error(
        app.put(f"{BASE}/animal-translation/recordings/a000000000000", json={"context": "x"}),
        404,
        "not_found",
    )

    audio = app.get(f"{BASE}/animal-translation/recordings/{recording['id']}/audio")
    assert audio.status_code == 200 and audio.headers["content-type"].startswith("audio/wav")
    assert audio.content[:4] == b"RIFF"
    assert_error(
        app.get(f"{BASE}/animal-translation/recordings/a000000000000/audio"), 404, "not_found"
    )

    assert app.delete(f"{BASE}/animal-translation/recordings/{recording['id']}").status_code == 204
    assert_error(
        app.delete(f"{BASE}/animal-translation/recordings/{recording['id']}"), 404, "not_found"
    )


def test_a_guess_comes_only_once_trained(app):
    refused = app.post(
        f"{BASE}/animal-translation/interpret", json={"audio": data_url(wav(food(50)))}
    )
    body = assert_error(refused, 409, "not_trained")
    assert body["training"]["missing_recordings"] == 6
    for i in range(3):
        assert post_recording(app, "before food", food(i)).status_code == 201
        assert post_recording(app, "at the door", door(10 + i)).status_code == 201
    assert app.get(f"{BASE}/animal-translation").json()["training"]["trained"] is True
    answer = app.post(
        f"{BASE}/animal-translation/interpret", json={"audio": data_url(wav(food(60)))}
    )
    assert answer.status_code == 200, answer.text
    guess = answer.json()["guess"]
    assert guess["context"] == "before food" and 0 < guess["confidence"] <= 1
    assert guess["level"] in ("high", "medium", "low") and len(guess["ranking"]) == 2
    assert_error(
        app.post(
            f"{BASE}/animal-translation/interpret", json={"audio": data_url(wav([0.0] * RATE))}
        ),
        422,
        "invalid",
        "audio",
    )


def test_the_routes_need_the_feature_and_a_device(env, monkeypatch):
    monkeypatch.setenv("ANIMAL_TRANSLATION_ENABLED", "false")
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        client.headers["Authorization"] = f"Bearer {_pair(client)}"
        assert_error(client.get(f"{BASE}/animal-translation"), 404, "not_found")
        assert "animal_translation" not in client.get(f"{BASE}/about").json()["features"]
        # Under test: the app neither lists it nor turns it on, .env alone does.
        names = [f["name"] for f in client.get(f"{BASE}/features").json()["features"]]
        assert "animal_translation" not in names
        turn_on = client.put(f"{BASE}/features/animal_translation", json={"on": True})
        assert_error(turn_on, 404, "not_found")
        assert_error(client.get(f"{BASE}/animal-translation"), 404, "not_found")


def test_on_in_env_the_app_sees_it_but_cannot_switch_it(app):
    listed = {f["name"]: f for f in app.get(f"{BASE}/features").json()["features"]}
    row = listed["animal_translation"]
    assert row["on"] and not row["switchable"] and row["set_in"] == "server"
    assert row["group"] is None and row["doc"] is None
    turn_off = app.put(f"{BASE}/features/animal_translation", json={"on": False})
    assert turn_off.status_code == 400
    assert app.get(f"{BASE}/animal-translation").status_code == 200


def test_the_about_lists_the_feature_when_on(app):
    assert "animal_translation" in app.get(f"{BASE}/about").json()["features"]
    unknown = app.get(f"{BASE}/animal-translation", headers={"Authorization": "Bearer nope"})
    assert unknown.status_code == 401
