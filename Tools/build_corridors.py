"""Generate offline stop pairs for the ride scanner from the same feed as build_index.py."""
import csv
import io
import json
import sys
import zipfile
from collections import Counter, defaultdict

feed = zipfile.ZipFile(sys.argv[1])


def rows(name):
    with feed.open(name + '.txt') as file:
        yield from csv.DictReader(io.TextIOWrapper(file, encoding='utf-8-sig'))


def seconds(clock):
    h, m, s = map(int, clock.split(':'))
    return h * 3600 + m * 60 + s


routes = {r['route_id']: (r['route_short_name'].split('(')[0].replace(' ', '').upper(),
                          r['route_type'] in ('2', '106', '109')) for r in rows('routes')}
trips = {r['trip_id']: routes[r['route_id']] for r in rows('trips')}
stops, parents = {}, {}
for row in rows('stops'):
    key = row['NVBW_HST_DHID'] or row['stop_id']
    if key.startswith('de:05'):
        key = ':'.join(key.split(':')[:3]).removesuffix('_Parent')
        parents[row['stop_id']] = key
        if key not in stops or row['stop_id'] == key:
            stops[key] = [round(float(row['stop_lat']), 6), round(float(row['stop_lon']), 6)]

indices = {key: i for i, key in enumerate(stops)}
pairs = defaultdict(Counter)
previous = None
with feed.open('stop_times.txt') as file:
    times = csv.reader(io.TextIOWrapper(file, encoding='utf-8-sig'))
    header = next(times)
    trip, stop, arrival, departure, pickup = map(header.index, ['trip_id', 'stop_id', 'arrival_time', 'departure_time', 'pickup_type'])
    for row in times:
        key = parents.get(row[stop])
        if key and previous and previous[trip] == row[trip] and previous[pickup] != '1':
            start = parents.get(previous[stop])
            line, rail = trips[row[trip]]
            if line and start and start != key and row[arrival] and previous[departure]:
                duration = seconds(row[arrival]) - seconds(previous[departure])
                if 0 <= duration <= 1800:
                    pairs[indices[start], indices[key], int(rail)][max(30, duration)] += 1
        previous = row

data = dict(ids=list(stops), points=list(stops.values()),
            links=[[*key, times.most_common(1)[0][0]] for key, times in sorted(pairs.items())])
with open('App/Resources/Corridors.json', 'w') as f:
    json.dump(data, f, separators=(',', ':'))
print(len(stops), len(pairs))
