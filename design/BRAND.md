# MicroAstra brand guide

Version 2.0.0, 1 December 2026. Logo direction "Focal Eye" chosen by the Sponsor (OA) on 1 December 2026. Not trademark-cleared.

## Idea

MicroAstra turns an ordinary phone camera, with no attachments, into a microscope and a telescope. Both instruments are the same thing: one lens bringing light to focus. The identity draws exactly that.

## The mark: Focal Eye

![Focal Eye](logo/focal-eye-icon.svg)

The mark is the ray diagram of a single lens.

* **A cell** (membrane and nucleus) on the near side, in Micro teal: the microscopic.
* **Five rays** leave the cell and meet **one biconvex lens**, drawn as the overlap of two equal circles, with tinted glass.
* The rays leave the lens in Cosmic violet and **come to focus on a four-point star** on the far side: the cosmic.
* Read as a whole, the outline is also an eye: the phone looking both ways.

Line: **One lens · two worlds.**

Geometry lives on a 100-unit grid in `brand_geometry.py` (the mark itself is 100 x 56 units). Clear space is the cell diameter (10 units) on every side. Minimum size is 32 px wide; below that use the app icon, where the cell and star glows carry the shape.

Variants: dark (on Abyss), light (on Mist, ink lens edge, violet star), monochrome (single colour, used for the Android 13+ themed icon), and app icon (on Abyss with a Nebula glow and soft light behind the cell and star).

Do not rotate or mirror the mark (light always travels from the cell to the star, left to right), recolour the near and far rays the same, remove the lens, add extra rays, or put it on a busy photograph.

## Wordmark

`Micro` in the system font at Light weight, `Astra` at Bold, tracking +0.5. The weight shift says the same thing as the mark: small to large. The lockup places the mark at 1x cap-height spacing to the left. Use the platform font (SF Pro on iOS, Roboto on Android); no font files are bundled.

## Colour

| Token | Hex | Role |
| --- | --- | --- |
| Abyss | `#07090F` | Dark background, launch, app icon |
| Void | `#10131C` | Dark surface |
| Nebula | `#181C29` | Dark elevated / glass panels |
| Lumen | `#EEF1F7` | Text, lens edge and focal star on dark |
| Haze | `#A9B1C3` | Secondary text on dark |
| Micro (dark / light) | `#45E0C8` / `#00786B` | Cell and near rays; Microscope accent, primary actions |
| Cosmic (dark / light) | `#A99BFF` / `#5B45D6` | Far rays, lens glass, star on light; Telescope accent |
| Mist | `#F6F7FB` | Light background |
| Ink | `#0B0E16` | Text on light |
| Slate | `#525A6B` | Secondary text on light |

Every text pairing the apps use is at least 4.5:1 (WCAG AA), checked by `check_design.py`. The light-path gradient (Micro to Cosmic) is for borders, glows and motion only, never behind body text. Semantic success, caution, error and information colours are unchanged from the earlier token set.

## Typography

Display 34 Light (-0.5 tracking), Title 22 Semibold, Body 16 Regular, Label 13 Semibold uppercase (+1.2 tracking). All text scales with the system text-size setting.

## Shape and surfaces

Radius 10 (controls), 16 (buttons), 20 (panels), 28 (sheets). Panels are "glass": a translucent elevated surface with a 1 px hairline; instrument cards use a light-path gradient hairline. Touch targets are at least 48 dp (Android) and 44 pt (iOS).

## Motion

Motion explains structure, it does not decorate data.

| Motion | What it does | Duration |
| --- | --- | --- |
| Cell | The cell appears with a 20 % overshoot and a soft teal glow | 400 ms |
| Rays | Five rays grow from the cell to the lens | 500 ms |
| Lens | The lens opens vertically from the axis | 450 ms |
| Focus | The rays grow from the lens and meet at the focus | 650 ms |
| Star ignition | The star scales in with a 25 % overshoot and a violet glow | 450 ms |
| Scale-shift transition | Going deeper zooms in (0.92 to 1), returning zooms out | 420 ms |
| Press feedback | Cards scale to 0.97 with a spring, plus a light haptic tick | spring |
| Idle | A point of light travels from the cell through the lens to the star, the glows breathe, the depth field drifts | 4 s / 5 s / 60 s loops |
| 3D tilt | Drag the hero mark to tilt it in perspective; it springs back | spring |

The full launch follows the light in that order, then the wordmark settles in with "One lens · two worlds". It is 2.2 s and can be skipped by tapping anywhere or the Skip button.

**Reduced motion.** There is no in-app switch. When the phone's own setting is on (iOS Reduce Motion, Android Remove animations), the launch sequence is not shown, loops freeze on a still frame, tilt is disabled and screens switch without zoom.

## Launch

1. The operating system shows the static launch: Abyss with the centred mark (Android 12+ plays the light path in under a second in its system splash: cell, rays, lens, focus, star).
2. The app takes over on the same Abyss background with the full launch sequence, so there is no flash.
3. Home fades in.

## Integrity rules for visuals

* The depth field, halo, glyphs and launch graphics are abstract brand graphics. They are never presented as observations, captured detail, reference imagery or results, and they are hidden from screen readers.
* No scientific or medical claims in brand copy. "One lens · two worlds" and "From the microscopic to the cosmic" are brand lines, not capability statements. The mark is a simplified diagram, not an optical specification of any phone.
* Safety copy (never point at the Sun) keeps a high-contrast caution style and is never animated.
