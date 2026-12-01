# MicroAstra brand system

The full brand guide is in [BRAND.md](BRAND.md). This folder holds the single source of truth for every brand asset:

| File | Purpose |
| --- | --- |
| `tokens.json` | Colour, type, motion, spacing, radius and touch-target tokens |
| `brand_geometry.py` | Geometry of the Focal Eye mark; every export is generated from it |
| `generate_icons.py` | Writes the iOS AppIcon, iOS LaunchMark and sample rasters (git-ignored). `--sync` also rewrites the committed SVG logos and Android vectors |
| `check_design.py` | CI check: contrast, raster formats, vector exports equal the geometry, and Android/iOS token parity |
| `logo/` | Committed SVG mark (dark, light, monochrome, app icon) and horizontal lockups |

```sh
python3 design/generate_icons.py --sync   # after changing tokens or geometry
python3 design/check_design.py
```

Status: the Focal Eye direction was chosen by the Sponsor on 1 December 2026. They are not trademark-cleared, and no font binaries are bundled (the apps use the platform system font).
