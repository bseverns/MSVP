import copy
import json
import tempfile
import unittest
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from validate_media_bank import validate  # noqa: E402


REAL_MANIFEST = Path(__file__).resolve().parents[1] / "MidiVideoSyphonBeats/data/heat/media_bank.json"


def base_manifest():
    return json.loads(REAL_MANIFEST.read_text())


class MediaBankTests(unittest.TestCase):
    def test_real_manifest_is_valid(self):
        validate(REAL_MANIFEST, min_clips=8)

    def test_heat_bank_clip_ids_map_to_controller_notes(self):
        manifest = base_manifest()
        self.assertEqual(
            [clip["id"] for clip in manifest["clips"]],
            [f"clip_{index:02d}" for index in range(1, 9)],
        )
        self.assertEqual(manifest["defaultClipId"], "clip_01")

    def test_duplicate_id_fails(self):
        manifest = base_manifest()
        manifest["clips"][1]["id"] = manifest["clips"][0]["id"]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "media_bank.json"
            path.write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                validate(path, min_clips=8, require_files=False)

    def test_path_traversal_fails(self):
        manifest = base_manifest()
        manifest["clips"][0]["file"] = "../escape.mp4"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "media_bank.json"
            path.write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                validate(path, min_clips=8, require_files=False)

    def test_inverted_loop_fails(self):
        manifest = base_manifest()
        manifest["clips"][0]["loopEndSec"] = manifest["clips"][0]["loopStartSec"]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "media_bank.json"
            path.write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                validate(path, min_clips=8, require_files=False)

    def test_speed_bounds_fail(self):
        manifest = base_manifest()
        manifest["clips"][0]["speedMin"] = 3
        manifest["clips"][0]["speedMax"] = 1
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "media_bank.json"
            path.write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                validate(path, min_clips=8, require_files=False)

    def test_too_few_clips_fail(self):
        manifest = base_manifest()
        manifest["clips"] = manifest["clips"][:7]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "media_bank.json"
            path.write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                validate(path, min_clips=8, require_files=False)

    def test_missing_file_fails(self):
        manifest = base_manifest()
        manifest["clips"][0]["file"] = "heat/does_not_exist.mp4"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            data = root / "data"
            (data / "heat").mkdir(parents=True)
            path = data / "heat/media_bank.json"
            path.write_text(json.dumps(manifest))
            with self.assertRaises(ValueError):
                validate(path, min_clips=8, require_files=True)


if __name__ == "__main__":
    unittest.main()