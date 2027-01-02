#!/usr/bin/env python3
"""Draws a resort's backdrop: the same look as parkart.py, without trees, footpaths and lamps.  python3 backart.py disney-back day
The park drawings melt into it at their edges, so its colors and road widths (in meters) match theirs."""
import json,math,sys,os
import parks,parkart
from parkart import DAY,NIGHT,WOOD,mix,MX,MY
D=os.path.dirname(os.path.abspath(__file__))
def area(r): return abs(sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(r,r[1:]+r[:1])))/2
def thin(p,t):
    """Fewer points, never more than t units off (Douglas-Peucker)."""
    if len(p)<3: return p
    keep={0,len(p)-1}; st=[(0,len(p)-1)]
    if p[0]==p[-1]: k=max(range(len(p)),key=lambda i:math.dist(p[0],p[i])); keep.add(k); st=[(0,k),(k,len(p)-1)]
    while st:
        i,j=st.pop(); (ax,ay),(bx,by)=p[i],p[j]; n=math.hypot(bx-ax,by-ay); best=t; k=None
        for q in range(i+1,j):
            x,y=p[q]; d=abs((bx-ax)*(ay-y)-(ax-x)*(by-ay))/n if n else math.hypot(x-ax,y-ay)
            if d>best: best,k=d,q
        if k: keep.add(k); st+=[(i,k),(k,j)]
    return [p[i] for i in sorted(keep)]
def draw(key,night=False):
    C=parks.BACK[key]; P=dict(NIGHT if night else DAY); E=json.load(open(f'{D}/osm/{key}-wide.json'))['elements']; H=C['half']; X0,Y0,S0=MX-H,MY-H,2*H
    la0,lo0,cx,cy,m=C['center']; kx=math.cos(math.radians(la0))*111320/m; ky=110900/m; s=2.05/m
    pr=lambda g:(cx+(g['lon']-lo0)*kx, cy-(g['lat']-la0)*ky)
    line=lambda e:[pr(g) for g in (e.get('geometry') or []) if g]; out=lambda c:mix(c,*WOOD[night])
    rings=lambda e,t=.3,small=3:[r for r in (thin(r,t) for r in parkart.join(e,line)) if len(r)>3 and area(r)>small]
    seen=lambda p:any(X0-4<x<X0+S0+4 and Y0-4<y<Y0+S0+4 for x,y in p)
    ins=parkart.inside; d1=lambda p,z=True:'M'+'L'.join(f'{x:.1f} {y:.1f}' for x,y in p)+('Z' if z else '')
    park=[]; lands=[]
    for k in C['parks']:
        K=parks.PARKS[k]; own=K.get('osm',(K['name'],)); a,o,x,y,mm=K['center']; px=math.cos(math.radians(a))*111320/mm
        for e in json.load(open(f'{D}/osm/{k}-wide.json'))['elements']:
            t=e.get('tags',{})
            if t.get('name') in own and (t.get('tourism')=='theme_park' or t.get('landuse')=='retail'): park+=[thin(r,.05) for r in parkart.join(e,line)]
        for q,v in K['lands'].items():
            for u,w in v['at']:
                if w>=0: u,w=a-(w-y)*mm/110900,o+(u-x)/px
                lands.append((pr(dict(lat=u,lon=w)),v['c'],K['glow']/m,K['reach']/m))
    def link(ps):
        from collections import defaultdict
        key=lambda q:(round(q[0],2),round(q[1],2)); ends=defaultdict(list); out=[]; used=set()
        for i,p in enumerate(ps): ends[key(p[0])].append(i); ends[key(p[-1])].append(i)
        for i,p in enumerate(ps):
            if i in used: continue
            used.add(i); p=list(p)
            for _ in(0,1):
                while len(ends[key(p[-1])])==2:
                    j=next((j for j in ends[key(p[-1])] if j not in used),None)
                    if j is None: break
                    used.add(j); q=ps[j]; p+=(q if key(q[0])==key(p[-1]) else q[::-1])[1:]
                p.reverse()
            out.append(thin(p,.3))
        return out
    L={k:[] for k in 'green sand lot water'.split()}; W={k:[] for k in 'stream big road mono'.split()}; B=[]
    for e in E:
        t=e.get('tags',{}); g=t.get
        if g('tunnel')=='yes' or g('location')=='underground': continue
        if g('building'):
            if g('building')=='no': continue
            R=[r for r in rings(e,.13,5) if seen(r)]
            if R: B.append(R)
            continue
        if g('natural')=='water': k='water'
        elif g('natural') in('wood','scrub','wetland','grassland') or g('landuse') in('grass','forest','meadow') or g('leisure') in('park','golf_course'): k='green'
        elif g('natural') in('sand','beach'): k='sand'
        elif g('amenity')=='parking': k='lot'
        else: k=None
        if k: R=[r for r in rings(e,.3 if k=='water' else .5,5 if k=='water' else 14) if seen(r)]; L[k]+=[R] if R else []; continue
        p=line(e)
        if len(p)<2 or not seen(p): continue
        p=thin(p,.25); hw=g('highway') or ''
        if g('waterway'): W['stream'].append(p)
        elif g('railway')=='monorail': W['mono'].append(p)
        elif hw=='service' and (g('service') in('parking_aisle','driveway','drive-through') or sum(map(math.dist,p,p[1:]))<9): continue       # too small to see from this far
        elif hw: W['big' if hw.split('_')[0] in('motorway','trunk','primary','secondary') else 'road'].append(p)
    W={k:link(v) for k,v in W.items()}
    cols=sorted({c for _,c,_,_ in lands}); G=''.join(f'<radialGradient id="g{i}"><stop offset="0" stop-color="{c}" stop-opacity="{P["glow"]}"/><stop offset="1" stop-color="{c}" stop-opacity="0"/></radialGradient>' for i,c in enumerate(cols))
    glow=''.join(f'<circle cx="{q[0]:.1f}" cy="{q[1]:.1f}" r="{r:.1f}" fill="url(#g{cols.index(c)})"/>' for q,c,r,_ in lands)
    roof={c:'' for c in cols}; other=''; shade=''
    for R in B:
        q=R[0]; x=sum(a for a,b in q)/len(q); y=sum(b for a,b in q)/len(q); d=''.join(map(d1,R))+'|'; shade+=d
        dd,c,far=min((math.hypot(x-p[0],y-p[1]),c,far) for p,c,_,far in lands)
        if dd<far and ins(x,y,park): roof[c]+=d
        else: other+=d
    tint={c:((mix(c,'#141D36',.42),mix(c,'#FFF1CF',.12)) if night else (c,mix(c,'#2A2140',.28))) for c in cols}
    fl=lambda gs,c,x='':''.join(f'<path d="{"".join(map(d1,g))}" fill="{c}" fill-rule="evenodd" {x}/>' for g in gs)
    st=lambda ps,c,w,x='':f'<path d="{"".join(d1(p,False) for p in ps)}" fill="none" stroke="{c}" stroke-width="{w:.3f}" stroke-linecap="round" stroke-linejoin="round" {x}/>' if ps else ''
    raw=lambda d,c,x='':''.join(f'<path d="{q}" fill="{c}" fill-rule="evenodd" {x}/>' for q in d.split('|') if q)
    sides=[(min(a for a,b in r),max(a for a,b in r),min(b for a,b in r),max(b for a,b in r)) for r in park]; close=lambda G:[g for g in G if any(min(a for a,b in g[0])<q[1] and max(a for a,b in g[0])>q[0] and min(b for a,b in g[0])<q[3] and max(b for a,b in g[0])>q[2] for q in sides)]
    pk=''.join(map(d1,park)); hole=f'M{X0} {Y0}H{X0+S0}V{Y0+S0}H{X0}Z'+pk; mid=mix(P['w1'],P['w2'],.5); rect=f'<rect x="{X0}" y="{Y0}" width="{S0}" height="{S0}"'
    svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="{S0}" height="{S0}" viewBox="{X0} {Y0} {S0} {S0}"><defs>{G}<clipPath id="park"><path d="{pk}"/></clipPath><linearGradient id="w" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="700"><stop offset="0" stop-color="{mid}"/><stop offset="1" stop-color="{mid}"/></linearGradient></defs>
{rect} fill="{P['ground']}"/>{fl(L['green'],out(P['out']))}<g clip-path="url(#park)">{rect} fill="{P['inground']}"/>{fl(close(L['green']),out(P['grass']))}</g>{fl(L['sand'],P['sand'])}{fl(L['lot'],P['lot'])}<g clip-path="url(#park)">{glow}</g>
{st(W['stream'],P['stream'],2.4*s)}{fl(L['water'],mid,f'stroke="{P["rim"]}" stroke-width="{1.2*s:.2f}"')}{st(W['road'],P['rc'],4.6*s)}{st(W['big'],P['rc'],8.4*s)}{st(W['road'],P['road'],3.4*s)}{st(W['big'],P['road'],6.6*s)}
<g transform="translate({1.3*s:.3f} {2*s:.3f})">{raw(shade,P['shade'],f'fill-opacity="{P["shadeo"]}"')}</g>{raw(other,P['bfill'],f'stroke="{P["bline"]}" stroke-width="{.7*s:.2f}"')}{"".join(raw(roof[c],tint[c][0],f'stroke="{tint[c][1]}" stroke-width="{.8*s:.2f}"') for c in cols)}{st(W['mono'],mix(P['road'],'#8FA3C8',.35),3*s)}
{raw(hole,P['ground'],f'fill-opacity="{P["fog"]}"')}</svg>'''
    n=f'{D}/art/{key}-{"night" if night else "day"}'; open(n+'.svg','w').write(svg); open(n+'.html','w').write(f'<body style="margin:0"><img src="{os.path.basename(n)}.svg" style="display:block;width:1264px;height:1264px"></body>')
    print(key,'night' if night else 'day',len(svg)//1024,'KB; buildings',len(B),{k:len(v) for k,v in {**L,**W}.items()},flush=True)
    return svg,pr,ins,park
if __name__=='__main__': draw(sys.argv[1],sys.argv[2:]==['night'])
