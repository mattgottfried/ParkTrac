#!/usr/bin/env python3
"""Draws a park in the illustrated style from OpenStreetMap data.  python3 parkart.py epcot day  ->  art/epcot-day.svg
The canvas is a square around unit (195.7, 239.3), `half` units to each side (see parks.py). Names, landmarks and restrooms
are not in the picture: the app lays them on top so they stay upright. Backdrops are drawn by backart.py with the same colors."""
import json,math,random,sys,os,re
import parks
D=os.path.dirname(os.path.abspath(__file__))
DAY=dict(ground='#F3E6C8',out='#B9DB9A',inground='#F8EBCF',grass='#BFE0A0',garden='#A8D78F',sand='#F2D9A4',lot='#E9DCBE',w1='#6CC6EA',w2='#3E9FD2',rim='#E9F8FF',stream='#5BBBE4',rc='#D9C59B',road='#FFFDF6',pc='#DCC79B',path='#FFF8E6',
 rail='#8E6B4A',bfill='#E6DCC8',bline='#C6B694',shade='#3B2F55',shadeo=.26,fog=.34,label='#22355E',halo='#FFF9EC',trees=['#6FB46A','#7FC176','#5FA65F','#8CCB7C'],tshade='#2F6B45',tlight=.22,glow=.75,track='#7A5FA8',lamp=None)
NIGHT=dict(ground='#1A2440',out='#1C3A3C',inground='#26324F',grass='#22473F',garden='#285545',sand='#4A4436',lot='#202B48',w1='#1F5C8C',w2='#153F68',rim='#3E7FAE',stream='#245F8C',rc='#141D36',road='#36425F',pc='#3A3A48',path='#7C6A4A',
 rail='#9A7C56',bfill='#303B58',bline='#46527A',shade='#070C1C',shadeo=.5,fog=.45,label='#FFF1CF',halo='#121B33',trees=['#2F6B4C','#377A54','#2A6046','#3F8459'],tshade='#0A1A1C',tlight=.1,glow=.5,track='#B49BE0',lamp='#FFD27A')
def mix(a,b,t):
    p=lambda c:[int(c[i:i+2],16) for i in (1,3,5)]; return '#'+''.join(f'{round(x+(y-x)*t):02X}' for x,y in zip(p(a),p(b)))
MX,MY=195.7,239.3
def join(e,line):
    """A way or relation as closed rings."""
    if e['type']=='way': p=line(e); return [p] if len(p)>2 else []
    seg=[line(x) for x in e.get('members',[]) if x['type']=='way' and x['role'] in('outer','inner','')]; seg=[q for q in seg if len(q)>1]; out=[]
    near=lambda a,b:abs(a[0]-b[0])<.02 and abs(a[1]-b[1])<.02
    while seg:
        r=seg.pop(0); go=True
        while go and not near(r[0],r[-1]):
            go=False
            for i,q in enumerate(seg):
                if near(r[-1],q[0]): r=r+q[1:]
                elif near(r[-1],q[-1]): r=r+q[::-1][1:]
                elif near(r[0],q[-1]): r=q+r[1:]
                elif near(r[0],q[0]): r=q[::-1]+r[1:]
                else: continue
                seg.pop(i); go=True; break
        if len(r)>2: out.append(r)
    return out
def inside(x,y,R):
    c=False
    for p in R:
        j=len(p)-1
        for i in range(len(p)):
            (xi,yi),(xj,yj)=p[i],p[j]
            if (yi>y)!=(yj>y) and x<(xj-xi)*(y-yi)/(yj-yi)+xi: c=not c
            j=i
    return c
WOOD={False:('#6FB46A',.34),True:('#2F6B4C',.34)}      # open woods outside the parks: the average color of green covered with trees
def thinning(park,half):
    """How likely a tree is at a spot: all of them in and near the park, fewer and fewer away from it and toward the canvas edge, so the woods melt into the backdrop."""
    segs=[(a,b) for r in park for a,b in zip(r,r[1:]+r[:1]) if a!=b]; memo={}; soft=lambda t:(lambda t:t*t*(3-2*t))(max(0,min(1,t)))
    def far(x,y):
        k=(round(x/12),round(y/12))
        if k not in memo:
            px,py=k[0]*12,k[1]*12; best=1e9
            for (ax,ay),(bx,by) in segs:
                dx,dy=bx-ax,by-ay; t=max(0,min(1,((px-ax)*dx+(py-ay)*dy)/(dx*dx+dy*dy))); best=min(best,(px-ax-t*dx)**2+(py-ay-t*dy)**2)
            memo[k]=math.sqrt(best)
        return memo[k]
    return lambda x,y:1 if inside(x,y,park) else soft(1-(far(x,y)-45)/170)*soft((half-max(abs(x-MX),abs(y-MY))-35)/110)
def draw(key,night=False):
    C=parks.PARKS[key]; P=NIGHT if night else DAY; E=json.load(open(f'{D}/osm/{key}-wide.json'))['elements']
    H=C.get('half',540); X0,Y0,S0=round(MX-H,1),round(MY-H,1),2*H; own=C.get('osm',(C['name'],))
    la0,lo0,cx,cy,m=C['center']; kx=math.cos(math.radians(la0))*111320/m; ky=110900/m
    pr=lambda g:(cx+(g['lon']-lo0)*kx, cy-(g['lat']-la0)*ky)
    s=min(1.15,max(.72,2.05/m))                    # line widths follow the scale
    line=lambda e:[pr(g) for g in (e.get('geometry') or []) if g]
    rings=lambda e:join(e,line)
    d1=lambda p,z=True:'M'+'L'.join(f'{x:.1f} {y:.1f}' for x,y in p)+('Z' if z else '')
    seen=lambda p:any(X0-4<x<X0+S0+4 and Y0-4<y<Y0+S0+4 for x,y in p)
    ins=inside
    L={k:[] for k in 'green garden sand lot water plaza'.split()}; W={k:[] for k in 'stream road path steps rail mono pier'.split()}; B=[]; T=[]; nodes=[]; park=[]
    for e in E:
        t=e.get('tags',{}); g=t.get
        if e['type']=='node':
            if g('natural')=='tree': nodes.append(pr(e))
            continue
        if g('tourism')=='theme_park' or g('name') in own:
            if g('name') in own and (g('tourism')=='theme_park' or g('landuse')=='retail'): park+=rings(e)
            if g('tourism')=='theme_park': continue
        if g('tunnel') in('yes','building_passage') or g('location')=='underground' or g('highway')=='corridor': continue
        closed=e['type']=='relation' or (len(line(e))>3 and line(e)[0]==line(e)[-1]); k=None
        if (g('building') and g('building')!='no') or g('building:part'):
            if g('name') in C.get('skip',()): continue
            R=[r for r in rings(e) if seen(r)]
            if R and not(g('building:part') and not g('building')): B.append((R,g('name'),g('building')=='roof'))
            continue
        if g('roller_coaster')=='track' or g('attraction')=='roller_coaster': T.append((line(e),g('name') or '')); continue
        hw,ra=g('highway'),g('railway')
        if g('natural')=='water' or g('leisure')=='swimming_pool' or g('amenity')=='fountain': k='water'
        elif g('natural') in('wood','scrub','wetland','grassland') or g('landuse') in('grass','forest','meadow','village_green') or g('leisure') in('park','pitch','golf_course'): k='green'
        elif g('leisure')=='garden' or g('landuse')=='flowerbed': k='garden'
        elif g('natural') in('sand','beach','bare_rock','rock') : k='sand'
        elif g('amenity')=='parking': k='lot'
        elif closed and (g('area:highway') or (hw in('pedestrian','footway','path','service') and (g('area')=='yes' or e['type']=='relation')) or g('man_made') in('pier','bridge')): k='plaza'
        if k and closed: R=[r for r in rings(e) if seen(r)]; L[k]+=[R] if R else []; continue
        p=line(e)
        if len(p)<2 or not seen(p): continue
        if g('waterway') in('canal','stream','river','ditch','drain'): W['stream'].append(p)
        elif ra=='monorail': W['mono'].append(p)
        elif ra in('narrow_gauge','rail','miniature','light_rail','funicular'): W['rail'].append(p)
        elif g('man_made') in('pier','bridge'): W['pier'].append(p)
        elif hw=='steps': W['steps'].append(p)
        elif hw in('footway','path','pedestrian','cycleway'): W['path'].append(p)
        elif hw and hw not in('proposed','construction'): W['road'].append(p)
    pts=[((pr(dict(lat=a,lon=b)) if b<0 else (a,b)),k) for k,v in C['lands'].items() for a,b in v['at']]
    land=lambda x,y:min((math.hypot(x-q[0],y-q[1]),k) for q,k in pts)
    col={k:((mix(v['c'],'#141D36',.42),mix(v['c'],'#FFF1CF',.12)) if night else (v['c'],mix(v['c'],'#2A2140',.28))) for k,v in C['lands'].items()}
    roof={k:'' for k in col}; lit=''; other=''; shade=''; Bb=[]
    for R,n,isroof in B:
        q=R[0]; x=sum(a for a,b in q)/len(q); y=sum(b for a,b in q)/len(q); dd,k=land(x,y); d=''.join(map(d1,R)); shade+=d
        if dd<C['reach']/m and ins(x,y,park): roof[k]+=d
        else: other+=d
        xs=[a for a,b in q]; ys=[b for a,b in q]; Bb.append((min(xs),max(xs),min(ys),max(ys),R))
    def index(S):
        I={}
        for q in S:
            for i in range(int(max(q[0],X0)//30),int(min(q[1],X0+S0)//30)+1):
                for j in range(int(max(q[2],Y0)//30),int(min(q[3],Y0+S0)//30)+1): I.setdefault((i,j),[]).append(q)
        return I
    hit=lambda x,y,I:any(a<=x<=b and c<=y<=e and ins(x,y,R) for a,b,c,e,R in I.get((int(x//30),int(y//30)),()))
    box=lambda rs:[(min(a for a,b in r),max(a for a,b in r),min(b for a,b in r),max(b for a,b in r),[r]) for g in rs for r in g]
    gb,wb,pb,Bb=map(index,(box(L['green']+L['garden']),box(L['water']),box(L['plaza']),Bb)); random.seed(7); trees=[]; grid={}
    def room(x,y,r):
        c=(int(x//8),int(y//8))
        for i in(-1,0,1):
            for j in(-1,0,1):
                if any((x-a)**2+(y-b)**2<r*r for a,b in grid.get((c[0]+i,c[1]+j),())): return False
        grid.setdefault(c,[]).append((x,y)); return True
    for x,y in nodes:
        if X0<x<X0+S0 and Y0<y<Y0+S0 and not hit(x,y,Bb) and room(x,y,4.3): trees.append((x,y))
    for _ in range(round(34000*(H/540)**2)):
        x,y=random.uniform(X0,X0+S0),random.uniform(Y0,Y0+S0)
        if hit(x,y,gb) and not hit(x,y,Bb) and not hit(x,y,pb) and not hit(x,y,wb) and room(x,y,5.8): trees.append((x,y))
    sides=[(min(a for a,b in r),max(a for a,b in r),min(b for a,b in r),max(b for a,b in r)) for r in park]; close=lambda G:[g for g in G if any(min(a for a,b in g[0])<q[1] and max(a for a,b in g[0])>q[0] and min(b for a,b in g[0])<q[3] and max(b for a,b in g[0])>q[2] for q in sides)]      # greens that reach into a park
    wet=[g for g in L['water'] if any(ins(*q,park) for q in g[0][::3])]; dry=[g for g in L['water'] if g not in wet]      # water away from the parks has the backdrop's color
    keep=thinning(park,H); trees=[p for p in trees if random.random()<keep(*p)]; trees.sort(key=lambda p:p[1]); tr=''
    for x,y in trees:
        r=random.uniform(2,3.3); tr+=f'<ellipse cx="{x+1:.1f}" cy="{y+1.5:.1f}" rx="{r:.1f}" ry="{r*.85:.1f}" fill="{P["tshade"]}" fill-opacity=".28"/><circle cx="{x:.1f}" cy="{y:.1f}" r="{r:.1f}" fill="{random.choice(P["trees"])}"/><circle cx="{x-r*.3:.1f}" cy="{y-r*.35:.1f}" r="{r*.45:.1f}" fill="#fff" fill-opacity="{P["tlight"]}"/>'
    fl=lambda gs,c,x='':''.join(f'<path d="{"".join(map(d1,g))}" fill="{c}" fill-rule="evenodd" {x}/>' for g in gs)
    st=lambda ps,c,w,x='':f'<path d="{"".join(d1(p,False) for p in ps)}" fill="none" stroke="{c}" stroke-width="{w:.2f}" stroke-linecap="round" stroke-linejoin="round" {x}/>' if ps else ''
    raw=lambda d,c,x='':f'<path d="{d}" fill="{c}" fill-rule="evenodd" {x}/>' if d else ''
    G=''.join(f'<radialGradient id="g{i}"><stop offset="0" stop-color="{v["c"]}" stop-opacity="{P["glow"]}"/><stop offset="1" stop-color="{v["c"]}" stop-opacity="0"/></radialGradient>' for i,v in enumerate(C['lands'].values()))
    ids={k:i for i,k in enumerate(C['lands'])}; gr=C['glow']/m
    glow=''.join(f'<circle cx="{q[0]:.1f}" cy="{q[1]:.1f}" r="{gr:.1f}" fill="url(#g{ids[k]})"/>' for q,k in pts)
    lamps=''
    if P['lamp']:
        for p in W['path']+[r for g in L['plaza'] for r in g]:
            for x,y in p[::3]:
                if ins(x,y,park) and room(x+500,y,9): lamps+=f'<circle cx="{x:.1f}" cy="{y:.1f}" r="4.5" fill="url(#lamp)"/><circle cx="{x:.1f}" cy="{y:.1f}" r=".8" fill="#FFF3CF"/>'
    tc=C.get('tracks',{}); tk=''
    for p,n in T:
        q=p[len(p)//2]; c=min(tc,key=lambda t:math.dist(q,pr(dict(lat=t[0],lon=t[1]))))[2] if isinstance(tc,list) and tc else next((v for k,v in (tc or {}).items() if k in n),P['track']); tk+=st([p],mix(c,'#FFFFFF',.15) if night else c,1.5*s)
    pk=''.join(map(d1,park)); hole=f'M{X0} {Y0}H{X0+S0}V{Y0+S0}H{X0}Z'+pk
    svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="{S0}" height="{S0}" viewBox="{X0} {Y0} {S0} {S0}"><defs>{G}<radialGradient id="lamp"><stop offset="0" stop-color="#FFD27A" stop-opacity=".5"/><stop offset="1" stop-color="#FFD27A" stop-opacity="0"/></radialGradient><clipPath id="park"><path d="{pk}"/></clipPath><linearGradient id="w" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="0" y2="700"><stop offset="0" stop-color="{P['w1']}"/><stop offset="1" stop-color="{P['w2']}"/></linearGradient></defs>
<rect x="{X0}" y="{Y0}" width="{S0}" height="{S0}" fill="{P['ground']}"/>{fl(L['green'],mix(P['out'],*WOOD[night]))}<g clip-path="url(#park)"><rect x="{X0}" y="{Y0}" width="{S0}" height="{S0}" fill="{P['inground']}"/>{fl(close(L['green']),P['grass'])}</g>{fl(L['garden'],P['garden'])}{fl(L['sand'],P['sand'])}{fl(L['lot'],P['lot'])}<g clip-path="url(#park)">{glow}</g>
{fl(L['water'],P['w1'],f'stroke="{P["rim"]}" stroke-width="2.2"')}{st(W['stream'],P['stream'],2.4*s)}{fl(wet,'url(#w)')}{fl(dry,mix(P['w1'],P['w2'],.5))}{st(W['road'],P['rc'],4.6*s)}{st(W['road'],P['road'],3.4*s)}{st(W['path']+W['pier'],P['pc'],3.7*s)}{fl(L['plaza'],P['path'],f'stroke="{P["pc"]}" stroke-width=".8"')}{st(W['path']+W['pier'],P['path'],2.5*s)}{st(W['steps'],P['pc'],2.2*s)}{tr}
{st(W['rail'],P['rail'],1.5*s,'stroke-dasharray="3 1.6"')}<g transform="translate(1.3 2)">{raw(shade,P['shade'],f'fill-opacity="{P["shadeo"]}"')}</g>{raw(other,P['bfill'],f'stroke="{P["bline"]}" stroke-width=".7"')}{"".join(raw(roof[k],col[k][0],f'stroke="{col[k][1]}" stroke-width=".8"') for k in col)}{st(W['mono'],P['shade'],2.6*s,'stroke-opacity=".25" transform="translate(1 2)"')}{st(W['mono'],mix(P['road'],'#8FA3C8',.35),2*s)}{tk}{lamps}
{raw(hole,P['ground'],f'fill-opacity="{P["fog"]}"')}</svg>'''
    os.makedirs(D+'/art',exist_ok=True); n=f'{D}/art/{key}-{"night" if night else "day"}'; open(n+'.svg','w').write(svg)
    open(n+'.html','w').write(f'<body style="margin:0"><img src="{os.path.basename(n)}.svg" style="display:block;width:1264px;height:1264px"></body>')
    print(key,'night' if night else 'day',len(svg)//1024,'KB; buildings',len(B),'trees',len(trees),'tracks',len(T),{k:len(v) for k,v in {**L,**W}.items()})
    return pr
if __name__=='__main__': draw(sys.argv[1],sys.argv[2:]==['night'])
