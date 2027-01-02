#!/usr/bin/env python3
"""Packs a park's drawing for the app as shapes, not a picture, so it stays sharp at any zoom.  python3 appart.py KEY OUTDIR
One file holds day and night: the shapes are shared and every color is a [day, night] pair. Read by ParkArt.swift.
Parks are drawn by parkart.py; the three resort backdrops (KEY ends in -back) by backart.py."""
import json,re,sys,zlib,struct,math,types
import xml.etree.ElementTree as ET, parks
MX,MY=195.7,239.3                      # middle of the canvas
KEY,OUT=sys.argv[1:3]; BACK=KEY.endswith('-back'); SPEC=(parks.BACK if BACK else parks.PARKS)[KEY]
HALF,GRID=SPEC.get('half',540),SPEC.get('grid',60); assert HALF*GRID+2*GRID<32767      # half its side, steps per unit
src=open('parkart.py').read().replace(':.1f}',':.3f}')
def sub(a,b):
    global src; assert src.count(a)==1,(a,src.count(a)); src=src.replace(a,b)
sub("d=''.join(map(d1,R)); shade+=d","d=''.join(map(d1,R))+'|'; shade+=d")          # one shape per building
sub("""raw=lambda d,c,x='':f'<path d="{d}" fill="{c}" fill-rule="evenodd" {x}/>' if d else ''""","""raw=lambda d,c,x='':''.join(f'<path d="{q}" fill="{c}" fill-rule="evenodd" {x}/>' for q in d.split('|') if q)""")
sub("    return pr\nif __name__","    return svg,pr,ins,park\nif __name__")
pa=types.ModuleType('pa'); pa.__file__=__import__('os').path.abspath('parkart.py'); exec(compile(src,'pa','exec'),pa.__dict__)
def rgba(h,o=1): return [int(h[i:i+2],16) for i in(1,3,5)]+[round(float(o)*255)] if len(h)==7 else [int(c*2,16) for c in h[1:]]+[round(float(o)*255)]
B=HALF+2
def clip_poly(r):
    for ax,s in((0,-1),(0,1),(1,-1),(1,1)):
        out=[]; f=lambda p:s*p[ax]<=B
        for i,b in enumerate(r):
            a=r[i-1]
            if f(a)!=f(b):
                t=(s*B-a[ax])/(b[ax]-a[ax]); out.append((a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t))
            if f(b): out.append(b)
        r=out
        if not r: break
    return r
def clip_line(r):
    runs=[]; cur=[]
    for a,b in zip(r,r[1:]):
        t0,t1=0,1; d=(b[0]-a[0],b[1]-a[1]); ok=True
        for k in(0,1):
            for s in(-1,1):
                p=s*d[k]; q=B-s*a[k]
                if p==0: ok=ok and q>=0
                elif p<0: t0=max(t0,q/p)
                else: t1=min(t1,q/p)
        if not ok or t0>t1:
            if cur: runs.append(cur); cur=[]
            continue
        at=lambda t:(a[0]+d[0]*t,a[1]+d[1]*t)
        if not cur or t0>0:
            if cur: runs.append(cur)
            cur=[at(t0)]
        cur.append(at(t1))
        if t1<1: runs.append(cur); cur=[]
    return runs+([cur] if cur else [])
def read(svg):
    """The drawing as a flat list of (kind, colors, style, shapes)."""
    N='{http://www.w3.org/2000/svg}'; R=ET.fromstring(svg); g={}; ops=[]
    for q in R.iter(N+'radialGradient'): g[q.get('id')]=(q[0].get('stop-color'),q[0].get('stop-opacity'))
    for q in R.iter(N+'linearGradient'): water=[rgba(s.get('stop-color')) for s in q]
    # the haze outside the park is the whole canvas with the park cut out; its square is written with H and V
    square=lambda d:re.sub(r'M\S+ \S+H\S+?V\S+?H\S+?Z',f'M{MX-B} {MY-B}L{MX+B} {MY-B}L{MX+B} {MY+B}L{MX-B} {MY+B}Z',d)
    rel=lambda d:[[(float(x)-MX,float(y)-MY) for x,y in re.findall(r'(-?[\d.]+) (-?[\d.]+)',s)] for s in square(d).split('M') if s]
    def go(e,cl,dx,dy):
        kids=list(e); i=0
        while i<len(kids):
            k=kids[i]; t=k.tag.replace(N,''); a=k.get; i+=1
            if t=='defs': continue
            if t=='g':
                m=re.match(r'translate\((\S+) (\S+)\)',a('transform') or ''); go(k,cl or bool(a('clip-path')),*(map(float,m.groups()) if m else (dx,dy))); continue
            if t=='rect': ops.append(('rect',[rgba(a('fill'))],(cl,0,0,0,0),[])); continue
            if t=='ellipse':
                c,h=kids[i],kids[i+1]; i+=2
                ops.append(('tree',[rgba(k.get('fill'),k.get('fill-opacity')),rgba(c.get('fill')),rgba('#ffffff',h.get('fill-opacity'))],(cl,0,0,0,0),[(float(c.get('cx'))-MX,float(c.get('cy'))-MY,float(c.get('r')))])); continue
            if t=='circle':
                f=re.match(r'url\(#(\w+)\)',a('fill'))[1]; s=[(float(a('cx'))-MX,float(a('cy'))-MY,float(a('r')))]
                if f=='lamp': ops.append(('lamp',[rgba(*g['lamp']),rgba(kids[i].get('fill'))],(cl,0,0,0,0),s)); i+=1
                else: ops.append(('glow',[rgba(*g[f])],(cl,0,0,0,0),s))
                continue
            assert t=='path',t
            m=re.match(r'translate\((\S+) (\S+)\)',a('transform') or ''); ox,oy=map(float,m.groups()) if m else (dx,dy)
            f,s=a('fill'),a('stroke'); w=float(a('stroke-width') or 0); ds=[float(x) for x in (a('stroke-dasharray') or '0').split()]; rs=rel(a('d'))
            st=(cl,ox,oy,w,ds if len(ds)>1 else 0)
            if f=='none': ops.extend([('line',[rgba(s,a('stroke-opacity') or 1)],st,[q]) for r in rs for q in clip_line(r) if len(q)>1]); continue
            p=[q for q in map(clip_poly,rs) if len(q)>2]
            if not p: continue
            if f=='url(#w)': ops.append(('water',water,st,p))
            else: ops.append(('fill' if not s else 'both',[rgba(f,a('fill-opacity') or 1)]+([rgba(s)] if s else []),st,p))
    go(R,False,0,0); return ops
def pack(key,out):
    C=SPEC
    if BACK: import backart; draw=backart.draw
    else: draw=pa.draw
    (ds,pr,ins,park),(ns,*_)=draw(key,False),draw(key,True); D,N=read(ds),read(ns); lamps=[o for o in N if o[0]=='lamp']; M=[o for o in N if o[0]!='lamp']
    assert len(D)==len(M) and all(a[0]==b[0] and a[3]==b[3] for a,b in zip(D,M)),'day and night differ'
    at=next((i for i,o in enumerate(N) if o[0]=='lamp'),len(D)); ops=[(k,[list(z) for z in zip(c,n[1])],st,s,False) for (k,c,st,s),n in zip(D,M)]; ops[at:at]=[('lamp',[[x,x] for x in c],st,s,True) for k,c,st,s in lamps]
    colors=[]; ix={}
    def col(c):
        t=json.dumps(c)
        if t not in ix: ix[t]=len(colors); colors.append(c)
        return ix[t]
    q=lambda v:max(-32767,min(32767,round(v*GRID))); layers=[]; blob=b''; last=None
    for k,c,st,s,night in ops:
        ci=[col(x) for x in c]; same=(k,st if not isinstance(st[4],list) else str(st),ci[:1]+ci[2:] if k=='tree' else ci,night)
        if same!=last: layers.append(dict(kind=k,colors=ci,clip=st[0],dx=st[1],dy=st[2],width=st[3],dash=st[4] or [],night=night,count=0)); last=same
        if k=='rect': pass
        elif k in('tree','lamp','glow'): blob+=struct.pack('<hhhh',q(s[0][0]),q(s[0][1]),q(s[0][2]),ci[1] if k=='tree' else 0)
        else: blob+=struct.pack('<H',len(s))+b''.join(struct.pack('<H',len(r))+b''.join(struct.pack('<hh',q(x),q(y)) for x,y in r) for r in s)
        layers[-1]['count']+=1
    pb=struct.pack('<H',len(park))+b''.join(struct.pack('<H',len(r))+b''.join(struct.pack('<hh',q(x-MX),q(y-MY)) for x,y in r) for r in park)
    la0,lo0,cx,cy,m=C['center']; kx=math.cos(math.radians(la0))*111320/m; ky=110900/m; U=lambda a,b:pr(dict(lat=a,lon=b)) if b<0 else (a,b)
    lat,lon=la0-(MY-cy)/ky,lo0+(MX-cx)/kx; W=2**28/360; wc=[]; wcp=[]
    for a,o,x in [] if BACK else json.load(open('osm/restrooms.json')):
        p=pr(dict(lat=a,lon=o))
        if x!='private' and ins(*p,park) and all(math.dist(p,q)>4 for q in wcp): wcp.append(p); wc.append([round(p[0]-MX,2),round(p[1]-MY,2)])
    spot=lambda n,x,y,z:dict(name=n,x=round(U(x,y)[0]-MX,2),y=round(U(x,y)[1]-MY,2),size=z)
    H=dict(name=C['name'],resort=C['resort'],backdrop=BACK,lat=lat,lon=lon,unitX=W/kx,unitY=W/math.cos(math.radians(lat))/ky,meters=m,half=HALF,grid=GRID,waterTop=-MY,waterBottom=700-MY,colors=colors,layers=layers,
        names=[spot(*q) for q in C['names']],marks=[spot(*q) for q in C['marks']],restrooms=[dict(name='Restroom',x=x,y=y,size=1) for x,y in wc])
    h=json.dumps(H,separators=(',',':')).encode(); z=zlib.compressobj(9,zlib.DEFLATED,-15); raw=struct.pack('<I',len(h))+h+pb+blob; d=z.compress(raw)+z.flush()
    open(f'{out}/{key}.parkart','wb').write(d); print(key,len(raw)//1024,'KB ->',len(d)//1024,'KB; layers',len(layers),'colors',len(colors),'restrooms',len(wc))
pack(KEY,OUT)
