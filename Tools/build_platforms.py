"""python3 Tools/build_platforms.py nrw.osm.pbf google_transit.zip
Requires osmium. See README for licenses and attribution.
"""
import osmium as o
import json, sys, csv, io, zipfile, re, math, collections
p=sys.argv[1]
ways={}
points=[]
for w in o.FileProcessor(p,o.osm.WAY).with_filter(o.filter.TagFilter(('railway','platform_edge'),('public_transport','platform_edge'))):
    ways[w.id]=[dict(w.tags),[n.ref for n in w.nodes]]
print(len(ways),flush=True)
for n in o.FileProcessor(p,o.osm.NODE).with_filter(o.filter.TagFilter(('public_transport','platform_section_sign'),('railway','platform_section_sign'))):
    points.append([dict(n.tags),[n.lon,n.lat]])
print(len(points),flush=True)
nodes={n.id:[n.lon,n.lat] for n in o.FileProcessor(p,o.osm.NODE).with_filter(o.filter.IdFilter({i for t,ns in ways.values() for i in ns}))}
edges = [(t,[nodes[i] for i in ns if i in nodes]) for t,ns in ways.values()]

feed = zipfile.ZipFile(sys.argv[2])
def rows(name):
    with feed.open(name + '.txt') as file:
        yield from csv.DictReader(io.TextIOWrapper(file, encoding='utf-8-sig'))

routes = {r['route_id'] for r in rows('routes') if r['route_type'] in ('106','109','2')}
trips = {r['trip_id'] for r in rows('trips') if r['route_id'] in routes}
ids = set()
with feed.open('stop_times.txt') as file:
    times = csv.reader(io.TextIOWrapper(file, encoding='utf-8-sig'))
    header = next(times)
    trip, stop = header.index('trip_id'), header.index('stop_id')
    for row in times:
        if row[trip] in trips:
            ids.add(row[stop])

stations = collections.defaultdict(list)
for r in rows('stops'):
    if r['stop_id'] in ids and r['stop_id'].startswith('de:05'):
        key = ':'.join(r['stop_id'].split(':')[:3])
        stations[key].append((float(r['stop_lon']),float(r['stop_lat'])))

def nearest(p):
    def distance(k):
        return min(math.hypot((x-p[0])*69500,(y-p[1])*111320) for x,y in stations[k])
    key = min(stations,key=distance)
    return key if distance(key) < 330 else None

output = collections.defaultdict(lambda: {'edges':[], 'signs':[]})
def geo(p):
    return {'latitude': p[1], 'longitude': p[0]}

for t,coords in edges:
    ref = t.get('local_ref') or t.get('ref','')
    if not re.fullmatch('[1-9][0-9]?',ref) or len(coords)<2:
        continue
    mid = [(a+b)/2 for a,b in zip(coords[0],coords[-1])]
    key = nearest(mid)
    if key and math.hypot((coords[0][0]-coords[-1][0])*69500,(coords[0][1]-coords[-1][1])*111320)>35:
        output[key]['edges'].append(dict(track=ref,points=list(map(geo,coords))))

for t,p in points:
    ref = t.get('platform_ref') or t.get('ref:track','')
    section = t.get('platform_section_sign_value') or t.get('platform_section_sign') or t.get('ref','')
    if not re.fullmatch('[A-Z]',section):
        continue
    key = nearest(p)
    if key and re.fullmatch('[1-9][0-9]?',ref):
        output[key]['signs'].append(dict(track=ref,section=section,point=geo(p)))

with open('App/Resources/Platforms.json','w') as f:
    json.dump(output,f,sort_keys=True,separators=(',',':'))
print(len(output),sum(len(s['edges']) for s in output.values()),sum(len(s['signs']) for s in output.values()))
