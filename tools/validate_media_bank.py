#!/usr/bin/env python3
"""Validate an MSVP H.E.A.T. media bank manifest.

The manifest is the trust boundary for local clip loading: IDs are stable,
paths stay inside the sketch data folder, loop regions are bounded, and every
declared clip is a readable local video file.
"""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
from pathlib import Path


def fail(message: str) -> None:
    raise ValueError(message)


def probe_duration(path: Path) -> float:
    ffprobe = shutil.which("ffprobe")
    if ffprobe is None:
        raise ValueError("ffprobe is required to verify clip duration")
    result = subprocess.run(
        [ffprobe, "-v", "error", "-show_entries", "format=duration",
         "-of", "default=noprint_wrappers=1:nokey=1", str(path)],
        capture_output=True, text=True, check=False,
    )
    if result.returncode != 0:
        raise ValueError(f"ffprobe failed for {path.name}: {result.stderr.strip()}")
    try:
        return float(result.stdout.strip())
    except ValueError as exc:
        raise ValueError(f"unreadable duration for {path.name}: {result.stdout.strip()}") from exc


def validate(manifest_path: Path, min_clips: int = 8, require_files: bool = True) -> dict:
    try:
        manifest = json.loads(manifest_path.read_text())
    except FileNotFoundError:
        fail(f"manifest not found: {manifest_path}")
    except json.JSONDecodeError as exc:
        fail(f"invalid JSON in {manifest_path.name}: {exc}")

    if not isinstance(manifest, dict):
        fail("manifest root must be an object")
    for key in ("defaultClipId", "clips"):
        if key not in manifest:
            fail(f"missing required key: {key}")

    clips = manifest["clips"]
    if not isinstance(clips, list) or not clips:
        fail("clips must be a non-empty array")
    if len(clips) < min_clips:
        fail(f"expected at least {min_clips} clips, found {len(clips)}")

    render_w = manifest.get("renderWidth", 1280)
    render_h = manifest.get("renderHeight", 720)
    if not (isinstance(render_w, (int, float)) and 320 <= render_w <= 3840):
        fail("renderWidth outside 320..3840")
    if not (isinstance(render_h, (int, float)) and 240 <= render_h <= 2160):
        fail("renderHeight outside 240..2160")
    preload = manifest.get("maxPreloadedClips", 2)
    if not (isinstance(preload, int) and 1 <= preload <= 4):
        fail("maxPreloadedClips must be an integer 1..4")
    for key in ("clockQuantizedLaunch", "clockQuantizedLoop"):
        if not isinstance(manifest.get(key, True), bool):
            fail(f"{key} must be a boolean")

    data_dir = manifest_path.parent.parent  # .../data
    ids: set[str] = set()
    seen_files: set[str] = set()

    for index, clip in enumerate(clips):
        where = f"clips[{index}]"
        if not isinstance(clip, dict):
            fail(f"{where} must be an object")
        for key in ("id", "file"):
            if not isinstance(clip.get(key), str) or not clip[key].strip():
                fail(f"{where}.{key} must be a non-empty string")

        clip_id = clip["id"]
        if clip_id in ids:
            fail(f"duplicate clip id: {clip_id}")
        ids.add(clip_id)

        rel = clip["file"]
        if rel.startswith("/") or ".." in Path(rel).parts or "\\" in rel:
            fail(f"{where}.file must be a safe relative path: {rel}")
        if rel in seen_files:
            fail(f"{where}.file duplicates another clip: {rel}")
        seen_files.add(rel)

        clip_path = data_dir / rel
        if require_files and not clip_path.is_file():
            fail(f"{where}.file does not exist: {rel}")
        duration = probe_duration(clip_path) if require_files else 0.0

        loop_start = float(clip.get("loopStartSec", 0))
        loop_end = float(clip.get("loopEndSec", duration or 2))
        if loop_start < 0 or loop_end <= loop_start:
            fail(f"{where} has an invalid loop region: {loop_start}..{loop_end}")
        if require_files and loop_end > duration + 0.05:
            fail(f"{where} loopEnd {loop_end}s exceeds clip duration {duration}s")

        speed_min = float(clip.get("speedMin", 0.25))
        speed_max = float(clip.get("speedMax", 2))
        default_speed = float(clip.get("defaultSpeed", 1))
        if not (0.05 <= speed_min <= speed_max <= 4):
            fail(f"{where} speed bounds are invalid: {speed_min}..{speed_max}")
        if not (speed_min <= default_speed <= speed_max):
            fail(f"{where} defaultSpeed {default_speed} is outside {speed_min}..{speed_max}")

        direction = clip.get("direction", 1)
        if direction not in (-1, 1):
            fail(f"{where}.direction must be -1 or 1")
        if not isinstance(clip.get("seed", 0), int):
            fail(f"{where}.seed must be an integer")

    if manifest["defaultClipId"] not in ids:
        fail(f"defaultClipId not found: {manifest['defaultClipId']}")

    return manifest


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: validate_media_bank.py <manifest.json> [--min-clips N]")
        return 2
    manifest_path = Path(sys.argv[1])
    min_clips = 8
    if "--min-clips" in sys.argv:
        min_clips = int(sys.argv[sys.argv.index("--min-clips") + 1])
    try:
        validate(manifest_path, min_clips=min_clips)
    except ValueError as exc:
        print(f"FAIL: {exc}")
        return 1
    print(f"PASS: {manifest_path} ({len(json.loads(manifest_path.read_text())['clips'])} clips)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())