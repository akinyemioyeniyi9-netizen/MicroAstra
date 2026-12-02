"""Offline, synthetic-only imaging experiments; not a native or production engine."""
import math
import random
import statistics

MAX_PIXELS = 65536
MAX_FRAMES = 8

def shape(image):
    if not image or not image[0]:
        raise ValueError("empty image")
    h, w = len(image), len(image[0])
    if h*w > MAX_PIXELS or any(len(row) != w for row in image):
        raise ValueError("invalid shape")
    if any(not math.isfinite(v) or not 0 <= v <= 1 for row in image for v in row):
        raise ValueError("nonfinite/out-of-range intensity")
    return h, w

def pairs(a,b):
    if shape(a) != shape(b):
        raise ValueError("shape mismatch")

def rmse(a,b):
    pairs(a,b)
    h,w=shape(a)
    return math.sqrt(sum((a[y][x]-b[y][x])**2 for y in range(h) for x in range(w))/(h*w))

def psnr(a,b):
    error=rmse(a,b)
    return None if error == 0 else -20*math.log10(error)

def crop(a,margin):
    h,w=shape(a)
    if not isinstance(margin,int) or margin<0 or min(h,w)<=2*margin:
        raise ValueError("invalid crop")
    return [row[margin:w-margin] for row in a[margin:h-margin]]

def synthetic(seed,n=48):
    """Fixed bounded phantom family; seed varies texture, not measured optics."""
    rng=random.Random(seed)
    return [[min(1,max(0,0.48+0.16*math.sin(x*0.72+seed)
                  +0.13*math.cos(y*0.83-seed)+0.11*math.sin((x+y)*1.37)
                  +0.20*((x//7+y//9)%2-0.5)+rng.uniform(-0.035,0.035)))
             for x in range(n)] for y in range(n)]

def shifted(a,dx,dy):
    h,w=shape(a)
    return [[a[y-dy][x-dx] if 0<=y-dy<h and 0<=x-dx<w else 0.0
             for x in range(w)] for y in range(h)]

def noisy(a,seed,sigma=0.055):
    shape(a)
    if not math.isfinite(sigma) or not 0<=sigma<=0.25:
        raise ValueError("invalid noise scale")
    rng=random.Random(seed)
    return [[min(1,max(0,v+rng.gauss(0,sigma))) for v in row] for row in a]

def register(reference,moving,radius=3):
    """Estimate integer shift on identical interior support; reject ambiguous minima."""
    pairs(reference,moving)
    h,w=shape(reference)
    if not isinstance(radius,int) or not 1<=radius<=4 or min(h,w)<=2*radius+2:
        raise ValueError("invalid search radius")
    costs=[]
    for dy in range(-radius,radius+1):
        for dx in range(-radius,radius+1):
            mse=sum((reference[y][x]-moving[y+dy][x+dx])**2
                    for y in range(radius,h-radius) for x in range(radius,w-radius))
            mse/=((h-2*radius)*(w-2*radius))
            costs.append((mse,dx,dy))
    costs.sort()
    first,second=costs[:2]
    # Fixed prototype threshold, not calibrated confidence.
    if second[0]-first[0] <= 1e-5:
        raise ValueError("ambiguous registration")
    return first[1],first[2]

def aligned_stack(frames,radius=3):
    if not 2<=len(frames)<=MAX_FRAMES:
        raise ValueError("invalid frame count")
    ref=frames[0]
    h,w=shape(ref)
    if not isinstance(radius,int) or not 1<=radius<=4 or min(h,w)<=2*radius+2:
        raise ValueError("invalid search radius")
    shifts=[(0,0)]+[register(ref,f,radius) for f in frames[1:]]
    result=[[statistics.mean(f[y+dy][x+dx] for f,(dx,dy) in zip(frames,shifts))
             for x in range(radius,w-radius)] for y in range(radius,h-radius)]
    return result,shifts

def blur(a,radius=2):
    h,w=shape(a)
    if not isinstance(radius,int) or not 1<=radius<=3:
        raise ValueError("invalid blur radius")
    return [[statistics.mean(a[yy][xx] for yy in range(max(0,y-radius),min(h,y+radius+1))
                       for xx in range(max(0,x-radius),min(w,x+radius+1)))
             for x in range(w)] for y in range(h)]

def focus_pair(a):
    """Simplified complementary depth zones, not a calibrated defocus model."""
    h,w=shape(a); b=blur(a)
    return ([[a[y][x] if x<w//2 else b[y][x] for x in range(w)] for y in range(h)],
            [[b[y][x] if x<w//2 else a[y][x] for x in range(w)] for y in range(h)])

def focus_stack(frames):
    """Local Laplacian energy selector; no inpainting or learned prior."""
    if not 2<=len(frames)<=MAX_FRAMES:
        raise ValueError("invalid frame count")
    h,w=shape(frames[0])
    for f in frames[1:]:
        pairs(frames[0],f)
    if min(h,w)<7:
        raise ValueError("insufficient support")
    energies=[]
    for f in frames:
        e=[[0.0]*w for _ in range(h)]
        for y in range(1,h-1):
            for x in range(1,w-1):
                e[y][x]=(4*f[y][x]-f[y-1][x]-f[y+1][x]-f[y][x-1]-f[y][x+1])**2
        energies.append(e)
    output=[]
    for y in range(2,h-2):
        row=[]
        for x in range(2,w-2):
            scores=[sum(e[yy][xx] for yy in range(y-1,y+2) for xx in range(x-1,x+2)) for e in energies]
            k=max(range(len(frames)),key=lambda j:scores[j])
            row.append(frames[k][y][x])
        output.append(row)
    return output

def phase_samples(a):
    h,w=shape(a)
    if h%2 or w%2:
        raise ValueError("even dimensions required")
    return {(dy,dx):[row[dx::2] for row in a[dy::2]] for dy in (0,1) for dx in (0,1)}

def phase_interlace(samples):
    """Idealised 2x sampling with known exact phases; not blind super-resolution."""
    phases={(0,0),(0,1),(1,0),(1,1)}
    if set(samples)!=phases:
        raise ValueError("all four known phases required")
    first=samples[(0,0)]
    h,w=shape(first)
    if 4*h*w>MAX_PIXELS:
        raise ValueError("output over budget")
    for s in samples.values():
        pairs(first,s)
    return [[samples[(y%2,x%2)][y//2][x//2] for x in range(2*w)] for y in range(2*h)]

def nearest2(a):
    h,w=shape(a)
    if 4*h*w>MAX_PIXELS:
        raise ValueError("output over budget")
    return [[a[y//2][x//2] for x in range(2*w)] for y in range(2*h)]
