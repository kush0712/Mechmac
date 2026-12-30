#!/usr/bin/env python3
"""
Imports real microphone-recorded open-source mechanical switch packs from
thock-soundpacks (MIT tplai/kbsim & CC BY 4.0 Mechvibes), trims leading silence
to <0.2ms, resamples to 48 kHz mono 16-bit PCM WAV, normalizes per-pack dynamics,
and writes Mechmac pack.json manifests.
"""

import glob
import json
import math
import os
import shutil
import struct
import tempfile
import wave
import zipfile

TARGET_SR = 48000
ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_PACKS = os.path.join(ROOT_DIR, "Sources", "Mechmac", "Resources", "SoundPacks")
THOCK_REF = "/tmp/sound_ref/thock-soundpacks"

PACK_SPECS = [
    {
        "id": "holy-panda",
        "name": "Holy Panda",
        "subtitle": "Long-pole tactile bump (real recording)",
        "switchType": "Tactile",
        "author": "tplai (kbsim)",
        "license": "MIT",
        "src": "keyboard/drop/tplai/holy_panda",
    },
    {
        "id": "ink-black",
        "name": "Gateron Ink Black",
        "subtitle": "Deep thocky linear (real recording)",
        "switchType": "Linear",
        "author": "tplai (kbsim)",
        "license": "MIT",
        "src": "keyboard/gateron/tplai/ink_black",
    },
    {
        "id": "alpaca",
        "name": "Durock Alpaca",
        "subtitle": "Crisp smooth linear (real recording)",
        "switchType": "Linear",
        "author": "tplai (kbsim)",
        "license": "MIT",
        "src": "keyboard/durock/tplai/alpaca",
    },
    {
        "id": "nk-cream",
        "name": "NovelKeys Cream",
        "subtitle": "Bright clacky POM linear (real recording)",
        "switchType": "Linear",
        "author": "tplai (kbsim)",
        "license": "MIT",
        "src": "keyboard/novelkeys/tplai/cream",
    },
    {
        "id": "box-navy",
        "name": "Kailh Box Navy",
        "subtitle": "Heavy clickbar snap (real recording)",
        "switchType": "Clicky",
        "author": "tplai (kbsim)",
        "license": "MIT",
        "src": "keyboard/kailh/tplai/box_navy",
    },
    {
        "id": "cherry-mx-blue",
        "name": "Cherry MX Blue PBT",
        "subtitle": "Classic click-jacket switch (real recording)",
        "switchType": "Clicky",
        "author": "Mechvibes (https://mechvibes.com)",
        "license": "CC BY 4.0",
        "src": "keyboard/cherry_mx/mechvibes/blue_pbt",
    },
    {
        "id": "cherry-mx-brown",
        "name": "Cherry MX Brown PBT",
        "subtitle": "Subtle tactile office switch (real recording)",
        "switchType": "Tactile",
        "author": "Mechvibes (https://mechvibes.com)",
        "license": "CC BY 4.0",
        "src": "keyboard/cherry_mx/mechvibes/brown_pbt",
    },
    {
        "id": "topre",
        "name": "Topre Electro-Capacitive",
        "subtitle": "Damped rubber-dome thock (real recording)",
        "switchType": "Topre",
        "author": "tplai (kbsim)",
        "license": "MIT",
        "src": "keyboard/topre/tplai/unknown",
    },
    {
        "id": "buckling-spring",
        "name": "IBM Buckling Spring",
        "subtitle": "Classic Model M metallic click (real recording)",
        "switchType": "Buckling Spring",
        "author": "tplai (kbsim)",
        "license": "MIT",
        "src": "keyboard/ibm/tplai/buckling_spring",
    },
]


def read_wav_mono_float(path):
    with wave.open(path, "rb") as w:
        ch = w.getnchannels()
        sw = w.getsampwidth()
        sr = w.getframerate()
        nf = w.getnframes()
        raw = w.readframes(nf)

    if sw == 2:
        ints = struct.unpack(f"<{nf * ch}h", raw)
        floats = [v / 32768.0 for v in ints]
    elif sw == 3:
        floats = []
        for i in range(0, len(raw), 3):
            b = raw[i : i + 3]
            val = int.from_bytes(b + (b"\xff" if b[2] & 0x80 else b"\x00"), "little", signed=True)
            floats.append(val / 8388608.0)
    elif sw == 1:
        floats = [(b - 128) / 128.0 for b in raw]
    else:
        raise ValueError(f"Unsupported sample width {sw} in {path}")

    if ch > 1:
        mono = []
        for i in range(0, len(floats), ch):
            mono.append(sum(floats[i : i + ch]) / ch)
        return mono, sr
    return floats, sr


def resample_cubic(samples, src_sr, dst_sr):
    if src_sr == dst_sr or len(samples) < 4:
        return list(samples)
    ratio = src_sr / float(dst_sr)
    out_len = int(len(samples) / ratio)
    out = [0.0] * out_len
    n = len(samples)
    for i in range(out_len):
        pos = i * ratio
        idx = int(pos)
        t = pos - idx
        p0 = samples[max(0, idx - 1)]
        p1 = samples[min(n - 1, idx)]
        p2 = samples[min(n - 1, idx + 1)]
        p3 = samples[min(n - 1, idx + 2)]
        # Catmull-Rom spline interpolation
        a = -0.5 * p0 + 1.5 * p1 - 1.5 * p2 + 0.5 * p3
        b = p0 - 2.5 * p1 + 2.0 * p2 - 0.5 * p3
        c = -0.5 * p0 + 0.5 * p2
        d = p1
        out[i] = ((a * t + b) * t + c) * t + d
    return out


def trim_and_shape(samples, sr):
    if not samples:
        return samples
    # DC offset removal
    mean = sum(samples) / len(samples)
    samples = [s - mean for s in samples]

    peak = max(abs(s) for s in samples)
    if peak < 1e-5:
        return samples

    # Trim leading silence right to transient onset (-34 dB relative to peak)
    onset_thresh = max(peak * 0.02, 0.0025)
    first_idx = next((i for i, s in enumerate(samples) if abs(s) >= onset_thresh), 0)
    start = max(0, first_idx - 4)
    samples = samples[start:]

    # Trim silent tail after at least 35 ms beyond peak
    peak_idx = max(range(len(samples)), key=lambda i: abs(samples[i]))
    min_keep = min(len(samples), peak_idx + int(0.040 * sr))
    tail_thresh = max(peak * 0.008, 0.0012)
    last_idx = len(samples) - 1
    while last_idx > min_keep and abs(samples[last_idx]) < tail_thresh:
        last_idx -= 1
    end = min(len(samples), last_idx + int(0.004 * sr))
    samples = samples[:end]

    # Gentle 4-sample fade-in and 3ms fade-out
    for i in range(min(4, len(samples))):
        samples[i] *= (i + 1) / 4.0
    fade_out = min(int(0.003 * sr), len(samples))
    for i in range(fade_out):
        samples[len(samples) - 1 - i] *= i / float(fade_out)

    return samples


def write_wav_48k(path, samples, gain=1.0):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    pcm = bytearray()
    for s in samples:
        v = max(-1.0, min(1.0, s * gain))
        pcm += struct.pack("<h", int(v * 32767.0))
    with wave.open(path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(TARGET_SR)
        wf.writeframes(pcm)


def process_clip(src_path, dst_path, target_peak):
    raw, sr = read_wav_mono_float(src_path)
    resampled = resample_cubic(raw, sr, TARGET_SR)
    trimmed = trim_and_shape(resampled, TARGET_SR)
    peak = max((abs(s) for s in trimmed), default=1.0) or 1.0
    gain = target_peak / peak
    write_wav_48k(dst_path, trimmed, gain=gain)


def pick_files(cfg_sounds, key, fallback=None):
    entry = cfg_sounds.get(key) or (cfg_sounds.get(fallback) if fallback else None)
    if not entry:
        return [], []
    return entry.get("down", []), entry.get("up", [])


def main():
    if os.path.exists(OUT_PACKS):
        shutil.rmtree(OUT_PACKS)
    os.makedirs(OUT_PACKS, exist_ok=True)

    for spec in PACK_SPECS:
        src_dir = os.path.join(THOCK_REF, spec["src"])
        zips = glob.glob(os.path.join(src_dir, "*.zip"))
        if not zips:
            raise FileNotFoundError(f"Missing zip in {src_dir}")

        with tempfile.TemporaryDirectory() as tmp:
            with zipfile.ZipFile(zips[0], "r") as zf:
                zf.extractall(tmp)
            with open(os.path.join(tmp, "config.json")) as f:
                cfg = json.load(f)

            sounds = cfg["sounds"]
            pack_out = os.path.join(OUT_PACKS, spec["id"])
            zones_manifest = {}

            # Map real recordings cleanly across all Mechmac zones
            zone_mapping = [
                ("alpha", "default", None, 0.80, 0.36),
                ("space", "space", "default", 0.88, 0.40),
                ("enter", "enter", "default", 0.85, 0.38),
                ("backspace", "backspace", "enter", 0.84, 0.38),
                ("modifier", "shift", "default", 0.72, 0.32),
                ("function", "esc", "default", 0.74, 0.32),
            ]

            for zone_name, primary_key, fallback_key, down_peak, up_peak in zone_mapping:
                down_files, up_files = pick_files(sounds, primary_key, fallback_key)
                if not down_files and fallback_key:
                    down_files, _ = pick_files(sounds, fallback_key)
                if not up_files and primary_key != "default":
                    _, up_files = pick_files(sounds, "default")

                # Limit round-robin to 6 takes per zone to keep memory lean
                down_files = down_files[:6]
                up_files = up_files[:4]

                zone_entry = {}
                down_rels = []
                for idx, fn in enumerate(down_files, 1):
                    src_wav = os.path.join(tmp, fn)
                    if not os.path.exists(src_wav):
                        continue
                    rel = f"samples/{zone_name}_down_{idx}.wav"
                    process_clip(src_wav, os.path.join(pack_out, rel), down_peak)
                    down_rels.append(rel)
                if down_rels:
                    zone_entry["down_medium"] = down_rels

                up_rels = []
                for idx, fn in enumerate(up_files, 1):
                    src_wav = os.path.join(tmp, fn)
                    if not os.path.exists(src_wav):
                        continue
                    rel = f"samples/{zone_name}_up_{idx}.wav"
                    process_clip(src_wav, os.path.join(pack_out, rel), up_peak)
                    up_rels.append(rel)
                if up_rels:
                    zone_entry["up"] = up_rels

                zones_manifest[zone_name] = zone_entry

            manifest = {
                "id": spec["id"],
                "name": spec["name"],
                "subtitle": spec["subtitle"],
                "switchType": spec["switchType"],
                "author": spec["author"],
                "license": spec["license"],
                "zones": zones_manifest,
            }
            with open(os.path.join(pack_out, "pack.json"), "w") as f:
                json.dump(manifest, f, indent=2)

            print(f"Imported {spec['name']} ({spec['license']})")


if __name__ == "__main__":
    main()
