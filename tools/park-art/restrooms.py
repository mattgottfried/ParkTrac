"""Downloads where the restrooms around every park are, from OpenStreetMap.  python3 restrooms.py  ->  osm/restrooms.json"""
import json,urllib.request,urllib.parse,parks
B=';'.join(f'nwr[amenity=toilets](around:1500,{parks.PARKS[k]["center"][0]},{parks.PARKS[k]["center"][1]})' for k in('mk','epcot','dhs','dak','typhoon','blizzard','universal','epic','seaworld'))
Q=f'[out:json][timeout:40];({B};);out center tags;'
for u in('https://overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter'):
    try:
        d=json.loads(urllib.request.urlopen(urllib.request.Request(u,urllib.parse.urlencode(dict(data=Q)).encode(),{'User-Agent':'map-sketch/1.0'}),timeout=45).read())['elements']
        json.dump([[e.get('lat') or e['center']['lat'],e.get('lon') or e['center']['lon'],e.get('tags',{}).get('access','')] for e in d],open('osm/restrooms.json','w')); print(len(d)); break
    except Exception as e: print(u.split('/')[2],repr(e)[:100])
