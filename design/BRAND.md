# MicroAstra brand guide

Version 1.0.0 candidate, 1 December 2026. Awaiting Sponsor approval. Not trademark-cleared.

## Idea

MicroAstra has two equal instruments, Microscope and Telescope, and one honest laboratory between them. The identity is built from what both instruments share: an **aperture**, a **focal point** and a **scale**.

## The mark: Aperture Star

![Aperture Star](logo/aperture-star-icon.svg)

* **Two opposing aperture arcs** share one ring. The teal Micro arc and the violet Cosmic arc are the same length and rotationally symmetric, so neither instrument dominates.
* **A graduated scale** of five ticks grows inside the Micro arc, from small to large: the journey from the microscopic to the cosmic.
* **A focal star** (a concave four-point sparkle) marks the optical centre.
* **A particle dot** rests in the lower-right gap: the smallest observable thing, and the way in.

Geometry lives on a 100-unit grid in `brand_geometry.py`. Clear space is 12 units on every side. Minimum size is 24 px (16 px for the monochrome mark, where the ticks may be dropped).

Variants: dark (on Abyss), light (on Mist), monochrome (single colour, used for the Android 13+ themed icon), and app icon (on Abyss with a soft Nebula glow).

Do not recolour one arc only, rotate the mark, outline it, add effects to the static mark, or put it on a busy photograph.

## Wordmark

`Micro` in the system font at Light weight, `Astra` at Bold, tracking +0.5. The weight shift says the same thing as the scale ticks: small to large. The lockup places the mark at 1x cap-height spacing to the left. Use the platform font (SF Pro on iOS, Roboto on Android); no font files are bundled.

## Colour

| Token | Hex | Role |
| --- | --- | --- |
| Abyss | `#07090F` | Dark background, launch, app icon |
| Void | `#10131C` | Dark surface |
| Nebula | `#181C29` | Dark elevated / glass panels |
| Lumen | `#EEF1F7` | Text and focal star on dark |
| Haze | `#A9B1C3` | Secondary text and scale ticks on dark |
| Micro (dark / light) | `#45E0C8` / `#00786B` | Microscope accent, primary actions |
| Cosmic (dark / light) | `#A99BFF` / `#5B45D6` | Telescope accent, secondary actions |
| Mist | `#F6F7FB` | Light background |
| Ink | `#0B0E16` | Text on light |
| Slate | `#525A6B` | Secondary text on light |

Every text pairing the apps use is at least 4.5:1 (WCAG AA), checked by `check_design.py`. The Aperture gradient (Micro to Cosmic) is for borders, glows and motion only, never behind body text. Semantic success, caution, error and information colours are unchanged from the earlier token set.

## Typography

Display 34 Light (-0.5 tracking), Title 22 Semibold, Body 16 Regular, Label 13 Semibold uppercase (+1.2 tracking). All text scales with the system text-size setting.

## Shape and surfaces

Radius 10 (controls), 16 (buttons), 20 (panels), 28 (sheets). Panels are "glass": a translucent elevated surface with a 1 px hairline; instrument cards use an Aperture-gradient hairline. Touch targets are at least 48 dp (Android) and 44 pt (iOS).

## Motion

Motion explains structure, it does not decorate data.

| Motion | What it does | Duration |
| --- | --- | --- |
| Aperture convergence | Arcs swing in from opposite sides and close to full sweep | 900 ms |
| Graduated scale | Ticks appear one after another, small to large | 500 ms |
| Star ignition | Focal star scales in with an 18 % overshoot and a soft glow | 600 ms |
| Optical sweep | A light band passes over the mark and wordmark | 1100 ms |
| Scale-shift transition | Going deeper zooms in (0.92 to 1), returning zooms out | 420 ms |
| Press feedback | Cards scale to 0.97 with a spring, plus a light haptic tick | spring |
| Idle | Arcs counter-rotate ±10°, star glow breathes, depth field drifts | 24 s / 5 s / 60 s loops |
| 3D tilt | Drag the hero mark to tilt it in perspective; it springs back | spring |

The full launch is 2.2 s and can be skipped by tapping anywhere or the Skip button.

**Reduced motion.** When the system setting is on (iOS Reduce Motion, Android Remove animations) or the in-app "Reduce motion in MicroAstra" switch is on, the launch sequence is not shown, loops freeze on a still frame, tilt is disabled and screens switch without zoom. The system setting always wins; the in-app switch can only reduce motion further.

## Launch

1. The operating system shows the static launch: Abyss with the centred mark (Android 12+ animates the arcs converging and the star igniting in its system splash).
2. The app takes over on the same Abyss background with the full launch sequence, so there is no flash.
3. Home fades in.

## Integrity rules for visuals

* The depth field, halo, glyphs and launch graphics are abstract brand graphics. They are never presented as observations, captured detail, reference imagery or results, and they are hidden from screen readers.
* No scientific or medical claims in brand copy. "From the microscopic to the cosmic" is a brand line, not a capability statement.
* Safety copy (never point at the Sun) keeps a high-contrast caution style and is never animated.
