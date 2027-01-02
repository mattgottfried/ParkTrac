#!/usr/bin/env python3
"""Downloads the OpenStreetMap shapes one canvas needs.  python3 osmget.py epcot  ->  osm/epcot-wide.json"""
import json,math,sys,time,urllib.request,urllib.parse
import canvases
def ask(q,least=1):
    for n in range(3):
        for u in('https://overpass-api.de/api/interpreter','https://overpass.kumi.systems/api/interpreter'):
            try:
                d=urllib.request.urlopen(urllib.request.Request(u,urllib.parse.urlencode(dict(data=q)).encode(),{'User-Agent':'map-sketch/1.0'}),timeout=100).read(); e=json.loads(d); assert len(e['elements'])>=least,(len(e['elements']),e.get('remark')); return d,len(e['elements'])
            except Exception as x: print(u.split('/')[2],repr(x)[:140],flush=True); time.sleep(4)
    raise SystemExit('no answer')
if __name__=='__main__':
    for k in sys.argv[1:]:
        la,lo,m,h=canvases.CANVAS[k]; r=(h+6)*m; a=r/110900; o=r/(math.cos(math.radians(la))*111320); B=f'{la-a:.5f},{lo-o:.5f},{la+a:.5f},{lo+o:.5f}'; t0=time.time()
        if k.endswith('-back'):
            q=(f'[out:json][timeout:90];(way[highway~"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential)(_link)?$"]({B});way[highway=service][!service]({B})(if:length()>150);way[building]({B})(if:length()>230);relation[building]({B});'
               f'way[natural~"^(water|wood|scrub|wetland|grassland|sand|beach)$"]({B})(if:length()>220);relation[natural~"^(water|wood|wetland)$"]({B});way[landuse~"^(grass|forest|meadow)$"]({B})(if:length()>400);relation[landuse~"^(grass|forest|meadow)$"]({B});way[leisure~"^(park|golf_course)$"]({B});relation[leisure~"^(park|golf_course)$"]({B});way[waterway~"^(canal|stream|river)$"]({B});way[railway=monorail]({B});way[amenity=parking]({B})(if:length()>300););out geom;')
        else:
            K=['building','highway','area:highway','natural','landuse','leisure','waterway','railway','roller_coaster','attraction','tourism','man_made']
            q=f'[out:json][timeout:90];('+''.join(f'way["{t}"]({B});' for t in K)+''.join(f'relation["{t}"]({B});' for t in K if t not in('railway','roller_coaster','waterway','tourism','leisure'))+f'relation[leisure~"^(garden|park|golf_course|pitch|swimming_pool)$"]({B});relation[tourism=theme_park][name!="Walt Disney World"][name!="Universal Orlando"]({B});way[amenity=parking]({B});relation[amenity=parking]({B});node[natural=tree]({B}););out geom;'
        d,n=ask(q,300); open(f'osm/{k}-wide.json','wb').write(d); print(k,n,len(d)//1024,'KB',round(time.time()-t0),'s',flush=True)
