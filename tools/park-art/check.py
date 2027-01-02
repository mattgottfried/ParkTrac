#!/usr/bin/env python3
"""Reads the packed maps back the way the app does and reports what's in them.  python3 check.py FILE.parkart ..."""
import json,math,struct,sys,zlib
def read(path):
    raw=zlib.decompress(open(path,'rb').read(),-15); n,=struct.unpack_from('<I',raw); H=json.loads(raw[4:4+n]); at=4+n
    def polygon():
        nonlocal at
        k,=struct.unpack_from('<H',raw,at); at+=2; out=[]
        for _ in range(k):
            c,=struct.unpack_from('<H',raw,at); at+=2; v=struct.unpack_from(f'<{2*c}h',raw,at); at+=4*c; out.append([(v[i]/H['grid'],v[i+1]/H['grid']) for i in range(0,2*c,2)])
        return out
    park=polygon(); shapes=points=0
    for L in H['layers']:
        assert all(0<=c<len(H['colors']) for c in L['colors']),'color'
        for _ in range(L['count']):
            shapes+=1
            if L['kind']=='rect': continue
            if L['kind'] in('tree','lamp','glow'): struct.unpack_from('<hhhh',raw,at); at+=8
            else: points+=sum(map(len,polygon()))
    assert at==len(raw),f'{len(raw)-at} bytes left over'
    return H,park,shapes,points
def place(H,s): return H['lat']-s['y']*H['meters']/110900,H['lon']+s['x']*H['meters']/(math.cos(math.radians(H['lat']))*111320)
if __name__=='__main__':
    for f in sys.argv[1:]:
        H,park,n,pts=read(f); h=H['half']
        for k in('names','marks','restrooms'): assert all(abs(s['x'])<h and abs(s['y'])<h for s in H[k]),k
        assert all(abs(c)<=h+3 for r in park for p in r for c in p) or H['backdrop'] or print('  park reaches past the canvas:',f)
        print(f"{f.split('/')[-1]:24} {H['resort']:9} backdrop={str(H['backdrop']):5} half={h} grid={H['grid']} {H['meters']} m; outline parts {len(park)}, layers {len(H['layers'])}, shapes {n}, points {pts}, names {len(H['names'])}, marks {len(H['marks'])}, restrooms {len(H['restrooms'])}")
