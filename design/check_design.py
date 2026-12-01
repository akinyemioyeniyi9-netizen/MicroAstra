import json,struct,sys
from pathlib import Path
root=Path(__file__).resolve().parents[1]
t=json.loads((root/"design/tokens.json").read_text())["palette"]
def lum(hex):
    v=[int(hex[i:i+2],16)/255 for i in (1,3,5)]
    return sum(a*b for a,b in zip((.2126,.7152,.0722),[(x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4) for x in v]))
def ratio(a,b):
    x,y=sorted([lum(t[a]),lum(t[b])])
    return (y+.05)/(x+.05)
for a,b in [("graphite","titanium"),("slate","titanium"),("white","cobalt"),("titanium","graphite"),("darkSecondary","darkSurface"),("graphite","darkAccent")]:
    r=ratio(a,b); print(f"{a}/{b}: {r:.2f}:1"); assert r>=4.5
p=root/"ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
assert p.read_bytes()[:8]==b"\x89PNG\r\n\x1a\n"
assert struct.unpack(">IIBBBBB",p.read_bytes()[16:29])==(1024,1024,8,2,0,0,0)
print("Token contrast and opaque icon format passed; visual device legibility not tested.")
