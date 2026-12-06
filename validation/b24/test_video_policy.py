"""B24 microscope video acceptance (Gate R6-04: no audio, bounded duration, storage reserve).

1. Recomputes every case in shared/conformance/video_logic.json from the written rules, independently of the app
   code, so the fixture both apps run cannot drift from the specification.
2. Checks the recorder sources on both platforms: no audio source or input is ever configured, no microphone
   permission is declared, and the duration cap and storage reserve are applied to the recorder itself.
"""

import json
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
FIXTURE = json.loads((ROOT / "shared/conformance/video_logic.json").read_text(encoding="utf-8"))
ANDROID = ROOT / "android/app/src/main"
KOTLIN = ANDROID / "java/com/microastra/foundation"
IOS = ROOT / "ios/Sources"

MAX_SECONDS = 60
RESERVE = 500 * 1024 * 1024


def bits_per_second(w, h, fps):
    if w <= 0 or h <= 0 or fps <= 0:
        return 0
    return min(max(w * h * fps // 10, 2_000_000), 20_000_000)


def choose(sizes):
    fits = [s for s in sizes if s[0] > 0 and s[1] > 0 and max(s) <= 1920 and min(s) <= 1080]
    return list(max(fits, key=lambda s: (s[0] * s[1], s[0]))) if fits else None


def clock(ms):
    s = max(ms, 0) // 1000
    return f"{s // 60}:{s % 60:02d}"


def megabytes(b):
    return f"{max(b, 0) / 1_000_000:.1f} MB"


STOPS = {
    "user": "Stopped by you.",
    "time_limit": "Stopped at the {} s limit.",
    "storage": "Stopped to keep 500 MB free on this device.",
    "interrupted": "Recording was interrupted; the part recorded before that is kept.",
}


class FixtureMatchesRules(unittest.TestCase):
    def test_bit_rate_size_and_start(self):
        for c in FIXTURE["bits_per_second"]:
            self.assertEqual(c["expected"], bits_per_second(c["width"], c["height"], c["frame_rate"]), c)
        for c in FIXTURE["choose"]:
            self.assertEqual(c["expected"], choose(c["sizes"]), c)
        for c in FIXTURE["can_start"]:
            self.assertEqual(c["expected"], c["allowed_seconds"] >= 5, c)

    def test_wording(self):
        for c in FIXTURE["clock"]:
            self.assertEqual(c["expected"], clock(c["millis"]))
        for c in FIXTURE["megabytes"]:
            self.assertEqual(c["expected"], megabytes(c["bytes"]))
        for c in FIXTURE["message"]:
            text = (f"Recorded {clock(c['duration_ms'])} of video, {c['width']} × {c['height']} px, {megabytes(c['bytes'])}, no audio. "
                    + STOPS[c["stop"]].format(c["allowed_seconds"]))
            self.assertEqual(c["expected"], text)

    def test_provenance_records_no_audio_and_the_bounds(self):
        for c in FIXTURE["provenance"]:
            p = json.loads(c["expected"])
            self.assertEqual("microastra.video.v1", p["format"])
            self.assertIs(False, p["audio"])
            self.assertEqual(MAX_SECONDS, p["max_seconds"])
            self.assertLessEqual(p["allowed_seconds"], MAX_SECONDS)
            self.assertLessEqual(p["duration_ms"], p["allowed_seconds"] * 1000)
            self.assertEqual("none", p["processing"])
            self.assertEqual(c["file"], p["file"])
            for key in ("duration_ms", "bytes", "width", "height", "bits_per_second_budget", "created_ms"):
                self.assertEqual(c[key if key != "bits_per_second_budget" else "bits_per_second"], p[key])


class RecordersHaveNoAudio(unittest.TestCase):
    def test_android(self):
        manifest = (ANDROID / "AndroidManifest.xml").read_text(encoding="utf-8")
        self.assertNotIn("RECORD_AUDIO", manifest)
        camera = (KOTLIN / "BurstCamera.kt").read_text(encoding="utf-8")
        for forbidden in ("setAudioSource", "setAudioEncoder", "AudioSource", "AudioRecord"):
            self.assertNotIn(forbidden, camera)
        self.assertIn("setVideoSource(MediaRecorder.VideoSource.SURFACE)", camera)
        self.assertRegex(camera, r"setMaxDuration\(allowed \* 1000\)")
        self.assertIn("setMaxFileSize(freeBytes - VideoPolicy.RESERVE_BYTES)", camera)

    def test_ios(self):
        sources = "\n".join(p.read_text(encoding="utf-8") for p in IOS.glob("*.swift"))
        for forbidden in ("NSMicrophoneUsageDescription", "AVMediaType.audio", "for: .audio", ".builtInMicrophone", "AVAudioSession"):
            self.assertNotIn(forbidden, sources)
        plists = "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / "ios").rglob("*.plist"))
        plists += (ROOT / "ios/MicroAstra.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        self.assertNotIn("NSMicrophoneUsageDescription", plists)
        camera = (IOS / "StandardCamera.swift").read_text(encoding="utf-8")
        self.assertIn("movie.maxRecordedDuration = CMTime(seconds: Double(allowed)", camera)
        self.assertIn("movie.minFreeDiskSpaceLimit = VideoPolicy.reserveBytes", camera)

    def test_video_is_microscope_only(self):
        kotlin = (KOTLIN / "CaptureLogic.kt").read_text(encoding="utf-8")
        swift = (IOS / "CaptureLogic.swift").read_text(encoding="utf-8")
        self.assertRegex(kotlin, r"listOf\(SINGLE, STACK, FOCUS, VIDEO\) else listOf\(SINGLE, STACK, STARS\)")
        self.assertRegex(swift, re.escape("[.single, .stack, .focus, .video] : [.single, .stack, .stars]"))


if __name__ == "__main__":
    unittest.main()
