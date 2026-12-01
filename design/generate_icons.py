"""Deterministic opaque PNG from approved geometry; no dependencies."""
from pathlib import Path
import struct, zlib, binascii
ROOT = Path(__file__).resolve().parents[1]
LEFT = [(8,84),(22,13),(47,29),(43,39),(30,32),(20,76)]
def bezier(p0,p1,p2,p3):
    return [tuple((1-t)**3*a+3*(1-t)**2*t*b+3*(1-t)*t*t*c+t**3*d for a,b,c,d in zip(p0,p1,p2,p3)) for t in (i/64 for i in range(65))]
CRESCENT=bezier((50,30),(28,45),(28,62),(50,77))+bezier((50,77),(40,59),(40,48),(50,30))
def mirror(poly): return [(100-x,y) for x,y in poly]
def chunk(t,p): return struct.pack(">I",len(p))+t+p+struct.pack(">I",binascii.crc32(t+p)&0xffffffff)
def render(n):
    ss=2; m=n*ss
    rows=[bytearray(bytes((11,12,15))*m) for _ in range(m)]
    def paint(poly, rgb):
        pts=[((.18+.0064*x)*m,(.18+.0064*y)*m) for x,y in poly]
        for y in range(max(0,int(min(p[1] for p in pts))), min(m,int(max(p[1] for p in pts))+1)):
            yy=y+.5
            xs=sorted(x1+(yy-y1)*(x2-x1)/(y2-y1) for (x1,y1),(x2,y2) in zip(pts,pts[1:]+pts[:1]) if (y1<=yy<y2) or (y2<=yy<y1))
            for l,r in zip(xs[::2],xs[1::2]):
                a=max(0,int(l+.5)); b=min(m,int(r+.5))
                if b>a: rows[y][3*a:3*b]=bytes(rgb)*(b-a)
    for p in (LEFT,mirror(LEFT)): paint(p,(244,244,242))
    for p in (CRESCENT,mirror(CRESCENT)): paint(p,(130,168,255))
    out=bytearray()
    for y in range(n):
        out.append(0)
        for x in range(n):
            for c in range(3):
                out.append(sum(rows[2*y+dy][3*(2*x+dx)+c] for dy in (0,1) for dx in (0,1))//4)
    return b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack(">IIBBBBB",n,n,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(out,9))+chunk(b'IEND',b'')
if __name__=="__main__":
    dest=ROOT/"ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    dest.write_bytes(render(1024))
    for n in (32,48,64,128):
        dest=ROOT/"design/generated"/f"icon-{n}.png"; dest.parent.mkdir(exist_ok=True); dest.write_bytes(render(n))
