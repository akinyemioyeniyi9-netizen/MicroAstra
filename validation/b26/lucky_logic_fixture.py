"""Writes shared/conformance/lucky_logic.json: B26 lucky-stack wording and provenance record, which Android
(LuckyLogic.kt) and iOS (LuckyStack.swift) must both reproduce. Pure logic; independent Python statement of the rules.
"""
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PATH = ROOT / "shared" / "conformance" / "lucky_logic.json"
OK, AMBIGUOUS = 0, 7
KEEP_PERCENT = 25
FRAMES = 24
LIMITATIONS = ("Lucky stack of a reduced grey working copy on this device: frames ranked by a sharpness score, "
               "the sharpest share aligned by whole-pixel translation to the sharpest frame and averaged; the rest were "
               "left out. A phone burst is far slower than a planetary video camera, so this picks steadier moments "
               "rather than freezing the air. No de-rotation, sub-pixel alignment or deconvolution. Noise values are "
               "estimates that include fine detail. Engineering output, not a measurement. Originals are unmodified.")


def fixed(value, decimals):
    f = 10.0 ** decimals
    rounded = math.floor(abs(value) * f + 0.5) / f
    return f"{-rounded if value < 0 else rounded:.{decimals}f}"


def message(status, frames, selected, stacked, ref, nr, ns, w, h):
    if status != OK:
        return ("Fewer than two of the sharpest frames could be aligned (too little detail, or the target moved more "
                "than 48 px), so nothing was stacked. The originals are kept as captured.")
    left = selected - stacked
    left_out = ""
    if left > 0:
        left_out = f" {left} of the sharpest frames could not be aligned and {'was' if left == 1 else 'were'} left out."
    return (f"Stacked the sharpest {stacked} of {frames} frames on this device, aligned to frame {ref + 1}. "
            f"Noise estimate {fixed(nr, 1)} → {fixed(ns, 1)} grey levels. "
            f"Grey working copy, {w} × {h} px.{left_out}")


def record(keep, ref, used, nr, ns):
    return (f'{{"keep_percent":{keep},"reference_frame":{ref},"frames_used":[{",".join(map(str, used))}],'
            f'"noise_reference":"{fixed(nr, 2)}","noise_stack":"{fixed(ns, 2)}"}}')


def main():
    summary = [dict(status=OK, frames=24, selected=6, stacked=6, reference=3, noise_reference=6.71,
                    noise_stack=3.04, width=920, height=664),
               dict(status=OK, frames=24, selected=6, stacked=5, reference=0, noise_reference=4.26,
                    noise_stack=2.05, width=664, height=920),
               dict(status=OK, frames=24, selected=6, stacked=2, reference=17, noise_reference=9.0,
                    noise_stack=6.449, width=920, height=664),
               dict(status=AMBIGUOUS, frames=24, selected=6, stacked=1, reference=2, noise_reference=0.0,
                    noise_stack=0.0, width=0, height=0)]
    for s in summary:
        s["expected"] = message(s["status"], s["frames"], s["selected"], s["stacked"], s["reference"],
                                s["noise_reference"], s["noise_stack"], s["width"], s["height"])
    records = [dict(keep_percent=25, reference=3, used=[0, 3, 7, 12, 19, 23], noise_reference=6.7049,
                    noise_stack=3.0449),
               dict(keep_percent=25, reference=0, used=[0, 1], noise_reference=12.0, noise_stack=0.004)]
    for r in records:
        r["expected"] = record(r["keep_percent"], r["reference"], r["used"], r["noise_reference"], r["noise_stack"])
    doc = {"schema_version": 1, "generator": "validation/b26/lucky_logic_fixture.py",
           "purpose": "B26 shared rules: lucky-stack mode, wording and provenance record. Android (LuckyLogic.kt) and "
                      "iOS (LuckyStack.swift) must both pass. Pure logic; noise values are engine estimates.",
           "mode": {"key": "lucky", "label": "Planet", "frames": FRAMES, "keep_percent": KEEP_PERCENT,
                    "operation": "ma_lucky_stack_gray8", "limitations": LIMITATIONS},
           "summary": summary, "record": records}
    PATH.write_text(json.dumps(doc, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"wrote {PATH.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
