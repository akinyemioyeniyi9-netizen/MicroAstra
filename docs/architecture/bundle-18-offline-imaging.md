# Bundle 18: offline computational imaging validation, initial increment

Sponsor approved independent offline development while B17 physical iPhone camera validation proceeds. B17 merged engineering scope only. Device camera functionality, physical data and scientific performance NOT_TESTED. This increment is deliberately isolated in validation/b18, Python standard library only, no native integration, dependencies, paid service, device acquisition, AI, GPU, production or scientific activation. B14/B15 gates and B16 UI/accessibility gaps remain. Claude PR17 untouched.

## Experiments and baselines

- Integer-translation registration with common interior, bounded search and ambiguity rejection. Known synthetic shifts; not rotation, rolling shutter, blur correction or subpixel motion estimation.
- Registered arithmetic mean vs single noisy frame and unaligned mean; seeded independent clipped Gaussian noise, simplified phantom, no sensor noise calibration.
- Focus fusion using local Laplacian energy and actual pixel selection vs best of two single-focus frames, using complementary simplified sharp/blurred regions. No depth measurement, seam correction or validated real focus stacking.
- Ideal 2x interlacing of four exact known sampling phases vs nearest-neighbour enlargement of one phase. Target is an already box-blurred reference; no claim of optical detail recovery. Missing phases rejected. This is a sampling proof, not an implemented blind super-resolution engine.
- Negative control: distinct high-resolution checkerboards yield identical averaged observation. Ambiguity cannot be solved uniquely without extra information.
- Metrics: same-support RMSE (lower is better), PSNR for noise experiment (exact match encoded null, not infinity), per-seed results and mean RMSE. All reference values normalized to [0,1]. Fixed five seed suite, not statistically representative; thresholds only prototype regression guards, not acceptance criteria for real sensors. No runtime performance claim, no uncertainty estimate from real observations.
- Synthetic benchmark includes favourable conditions intentionally; results do not transfer to iPhone optics. Actual motion, noise, lens distortion, autofocus and exposure stability, processing artifacts, resolution targets and native camera comparator remain required. No native app changes.

## Reproduce

From repository root:
    python3 -m unittest discover -s validation/b18 -p 'test_*.py'
    python3 validation/b18/benchmark.py

New Linux-only CI checks these commands on PRs changing this isolated experiment; Foundation CI remains unchanged. No uploaded physical images or artifacts. Record exact commit, test and benchmark outputs before engineering review. Offline development is an initial restricted increment, not full B18 closure. Before real-image validation: complete B17 camera tests and separately review capture/repeated-frame protocol, privacy, comparator, calibration, reference-target traceability, uncertainty, optical limits and acceptance thresholds. No solar targets; no synthetic outputs presented as observations.
