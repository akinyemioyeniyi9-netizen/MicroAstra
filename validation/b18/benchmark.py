"""Reproducible synthetic-only baseline comparisons. No device claims."""
import json
import statistics
from imaging import *

SEEDS=(11,23,37,53,79)

def run():
    rows=[]
    for seed in SEEDS:
        truth=synthetic(seed)
        shifts=[(0,0),(2,-1),(-2,1),(1,2)]
        frames=[noisy(shifted(truth,dx,dy),seed*10+i) for i,(dx,dy) in enumerate(shifts)]
        avg,estimated=aligned_stack(frames)
        target=crop(truth,3)
        single=crop(frames[0],3)
        unaligned=crop([[statistics.mean(f[y][x] for f in frames) for x in range(48)] for y in range(48)],3)
        f=focus_pair(truth)
        stacked=focus_stack(f)
        focus_target=crop(truth,2)
        # Reference includes synthetic blur: interlacing cannot invert that blur.
        optical=blur(truth,1)
        samples=phase_samples(optical)
        sr=phase_interlace(samples)
        baseline=nearest2(samples[(0,0)])
        rows.append({"seed":seed,"registration_exact":estimated==shifts,
          "noise_single_rmse":rmse(single,target),"noise_unaligned_rmse":rmse(unaligned,target),
          "noise_aligned_rmse":rmse(avg,target),"noise_aligned_psnr_db":psnr(avg,target),
          "focus_best_single_rmse":min(rmse(crop(x,2),focus_target) for x in f),
          "focus_stack_rmse":rmse(stacked,focus_target),
          "phase_nearest_rmse_to_blurred":rmse(baseline,optical),
          "phase_interlaced_rmse_to_blurred":rmse(sr,optical),
          "phase_interlaced_rmse_to_unblurred":rmse(sr,truth)})
    # Non-identifiability: two high-resolution scenes have the same box-sampled low-resolution observation.
    a=[[0.,1.],[1.,0.]]; b=[[1.,0.],[0.,1.]]
    assert statistics.mean(v for row in a for v in row)==statistics.mean(v for row in b for v in row)
    assert a!=b
    return {"scope":"SYNTHETIC_ONLY","physical_validation":"NOT_TESTED","scientific_validation":"NOT_TESTED",
            "seeds":list(SEEDS),"rows":rows,
            "negative_control":"Distinct checkerboards yield identical box average; no unique recovery from that observation.",
            "registration_exact_count":sum(r["registration_exact"] for r in rows),
            "mean_rmse":{key:statistics.mean(r[key] for r in rows) for key in rows[0] if "rmse" in key}}

if __name__=="__main__":
    print(json.dumps(run(),indent=2,sort_keys=True,allow_nan=False))
