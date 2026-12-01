"""Bounded source/POM and OSV screen of the observed B2 runtime graph.
Does not constitute a complete SBOM, legal review, or security clearance.
"""
import concurrent.futures, json, urllib.request, urllib.error, xml.etree.ElementTree as ET, pathlib, sys, datetime
ROOT=pathlib.Path(__file__).resolve().parent
source=pathlib.Path(sys.argv[1]) if len(sys.argv)>1 else ROOT/"runtime-coordinates.txt"
coords=[x for x in source.read_text().splitlines() if x and not x.startswith("#")]
assert coords and len(set(coords))==len(coords)
if len(sys.argv)==1:assert len(coords)==80
def request(url, data=None):
    req=urllib.request.Request(url,data=data,headers={"User-Agent":"MicroAstra-dependency-validation/1.0","Content-Type":"application/json"})
    with urllib.request.urlopen(req,timeout=20) as r:return r.read()
def pom_info(coord, depth=0):
    g,a,v=coord.split(":")
    path=f"{g.replace('.','/')}/{a}/{v}/{a}-{v}.pom"
    roots=["https://dl.google.com/dl/android/maven2/","https://repo.maven.apache.org/maven2/"] if g.startswith("androidx.") else ["https://repo.maven.apache.org/maven2/","https://dl.google.com/dl/android/maven2/"]
    errors=[]
    for root in roots:
        try:
            src=root+path
            raw=request(src)
            tree=ET.fromstring(raw)
            for e in tree.iter():e.tag=e.tag.split("}")[-1]
            licenses=[{"name":x.findtext("name"),"url":x.findtext("url")} for x in tree.findall("./licenses/license")]
            parent=tree.find("parent")
            if not licenses and parent is not None and depth<3:
                parent_coord=":".join(parent.findtext(k,"") for k in ("groupId","artifactId","version"))
                if "$" not in parent_coord and parent_coord.count(":")==2:
                    inherited=pom_info(parent_coord,depth+1)
                    if inherited.get("licenses"):return {"coordinate":coord,"source":src,"licenses":inherited["licenses"],"inherited_from":parent_coord}
            return {"coordinate":coord,"source":src,"licenses":licenses,"packaging":tree.findtext("packaging","jar")}
        except Exception as exc:errors.append(f"{type(exc).__name__}: {str(exc)[:140]}")
    return {"coordinate":coord,"error":errors}
def osv():
    queries=[{"package":{"ecosystem":"Maven","name":":".join(c.split(":")[:2])},"version":c.split(":")[2]} for c in coords]
    results=[]
    for start in range(0,len(queries),100):
        raw=request("https://api.osv.dev/v1/querybatch",json.dumps({"queries":queries[start:start+100]}).encode())
        results.extend(json.loads(raw)["results"])
    if len(results)!=len(coords):raise ValueError("OSV response count mismatch")
    findings=[]
    for c,r in zip(coords,results):
        if r.get("next_page_token"):raise ValueError("OSV result paginated; incomplete")
        for vuln in r.get("vulns",[]):findings.append({"coordinate":c,"id":vuln["id"],"modified":vuln.get("modified")})
    return findings
print("UTC:",datetime.datetime.now(datetime.timezone.utc).isoformat(),flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
    records=list(pool.map(pom_info,coords))
for rec in records:print("POM",json.dumps(rec,sort_keys=True))
matched=sum(bool(r.get("licenses")) for r in records)
print("POM licence metadata covered:",matched,"/",len(coords))
try:
    findings=osv()
    for item in findings:print("OSV",json.dumps(item,sort_keys=True))
    print("OSV query complete:",len(coords),"coordinates;",len(findings),"coordinate-advisory matches")
except Exception as exc:
    print("OSV INCOMPLETE:",repr(exc))
    sys.exit(2)
print("No inference of vulnerability absence outside the queried OSV coverage. Missing licences and all findings require review.")
if matched!=len(coords) or findings:sys.exit(3)
