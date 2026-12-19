"""python3 Tools/build_index.py google_transit.zip (VRR OpenData GTFS)."""
import collections
import csv
import io
import json
import sys
import zipfile

feed = zipfile.ZipFile(sys.argv[1])


def rows(name):
    with feed.open(name + '.txt') as file:
        yield from csv.DictReader(io.TextIOWrapper(file, encoding='utf-8-sig'))


routes = {r['route_id']: r['route_short_name'].split('(')[0].replace(' ', '').upper()
          for r in rows('routes')}
trips = {}
numbers = collections.defaultdict(set)
for row in rows('trips'):
    line = routes[row['route_id']]
    if line:
        trips[row['trip_id']] = line
        number = row['trip_short_name']
        if number.isdigit() and line.startswith(('RE', 'RB', 'S')) and not line.startswith('SB'):
            numbers[number].add(line)

stations = {}
parents = {}
for row in rows('stops'):
    key = row['NVBW_HST_DHID'] or row['stop_id']
    if not key.startswith('de:05'):
        continue
    key = ':'.join(key.split(':')[:3]).removesuffix('_Parent')
    parents[row['stop_id']] = key
    if key not in stations or row['stop_id'] == key:
        suffix = row['platform_code']
        stations[key] = row['stop_name'].removesuffix(' ' + suffix).strip()

lines = collections.defaultdict(collections.Counter)
with feed.open('stop_times.txt') as file:
    times = csv.reader(io.TextIOWrapper(file, encoding='utf-8-sig'))
    header = next(times)
    trip, stop, pickup = map(header.index, ['trip_id', 'stop_id', 'pickup_type'])
    for row in times:
        key = parents.get(row[stop])
        line = trips.get(row[trip])
        if key and line and row[pickup] != '1':
            lines[line][key] += 1

# Prefer major interchange stops inside the VRR over distant line extensions.
hubs = ['de:05112:16032', 'de:05113:9289', 'de:05913:131', 'de:05111:18235',
        'de:05911:5194', 'de:05124:11376']


def ordered(counts):
    return sorted(counts, key=lambda key: (key not in hubs, -counts[key], stations[key]))


data = dict(stations=stations, lines={line: ordered(counts)
                                      for line, counts in sorted(lines.items())},
            numbers={k: sorted(v) for k, v in numbers.items()})
with open('App/Resources/VRRIndex.json', 'w') as file:
    json.dump(data, file, ensure_ascii=False, separators=(',', ':'))
print(len(lines), len(stations), len(numbers))
