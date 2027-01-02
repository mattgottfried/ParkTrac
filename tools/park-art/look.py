#!/usr/bin/env python3
"""Previews the drawings the way the app stacks them: backdrop, parks with soft edges, then names, landmarks and restrooms.
python3 look.py views.json : each view {out, lat, lon, mpp (meters per point), w, h, s, turn, mode: day|night, layers: [keys], labels: key|null}"""
import json,math,re,sys,os,subprocess,html
import parks,canvases
D=os.path.dirname(os.path.abspath(__file__)); EDGE=70
def page(v,i):
    w,h,t=v['w'],v['h'],v.get('turn',0); R=math.ceil(math.hypot(w,h)) if t else 0; W,Hh=(R,R) if t else (w,h); M=v['mpp']; body=''
    for n,k in enumerate(v['layers']):
        la,lo,m,half=canvases.CANVAS[k]; kx=math.cos(math.radians(la))*111320/m; ky=110900/m; u=M/m              # units per point
        ux=195.7+(v['lon']-lo)*kx; uy=239.3-(v['lat']-la)*ky; x0,y0=ux-W/2*u,uy-Hh/2*u
        if x0>195.7+half or y0>239.3+half or x0+W*u<195.7-half or y0+Hh*u<239.3-half: continue
        s=open(f'{D}/art/{k}-{v["mode"]}.svg').read(); s=re.sub(r'<svg [^>]*>',f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{Hh}" viewBox="{x0} {y0} {W*u} {Hh*u}">',s,count=1)
        f=f'look/{i}-{n}.svg'; open(f'{D}/{f}','w').write(s); mask=''
        if not k.endswith('-back') and v.get('fade',True):
            e=lambda c,z:[(c-half-z)/u,(c-half+EDGE-z)/u,(c+half-EDGE-z)/u,(c+half-z)/u]
            g=lambda d,q:f'linear-gradient(to {d},transparent {q[0]:.0f}px,#000 {q[1]:.0f}px,#000 {q[2]:.0f}px,transparent {q[3]:.0f}px)'
            mask=f'-webkit-mask-image:{g("right",e(195.7,x0))},{g("bottom",e(239.3,y0))};-webkit-mask-composite:source-in;mask-composite:intersect;'
        body+=f'<img src="{i}-{n}.svg" style="position:absolute;left:0;top:0;width:{W}px;height:{Hh}px;{mask}">'
    body=f'<div style="position:absolute;left:{(w-W)/2}px;top:{(h-Hh)/2}px;width:{W}px;height:{Hh}px;transform:rotate({t}deg)">{body}</div>'; night=v['mode']=='night'; a=math.radians(t); boxes=[]
    for k in(v.get('labels') or []):
        C={**parks.PARKS,**parks.BACK}[k]; la0,lo0,cx,cy,m=C['center']; ppu=m/M; kx=math.cos(math.radians(la0))*111320/m; ky=110900/m
        def at(x,y):
            if y>=0: x,y=la0-(y-cy)/ky,lo0+(x-cx)/kx
            X=(y-v['lon'])*math.cos(math.radians(v['lat']))*111320/M; Y=-(x-v['lat'])*110900/M; return w/2+X*math.cos(a)-Y*math.sin(a),h/2+X*math.sin(a)+Y*math.cos(a)
        for q,x,y,z in C['marks']:
            X,Y=at(x,y); z=80*z*ppu; body+=f'<svg viewBox="-40 -60 80 80" style="position:absolute;left:{X-z/2}px;top:{Y-z*.75}px;width:{z}px;height:{z}px;overflow:visible"><defs><radialGradient id="lamp"><stop offset="0" stop-color="#FFD27A" stop-opacity=".5"/><stop offset="1" stop-color="#FFD27A" stop-opacity="0"/></radialGradient></defs>{parks.MARK[q](0,0,1,night)}</svg>'
        for q,x,y,z in C['names']:
            X,Y=at(x,y); z*=1.17; L=q.split('\n'); bw=max(map(len,L))*z*.56; bh=len(L)*z*1.15; boxes.append((q,X-bw/2,Y-bh/2,X+bw/2,Y+bh/2))
            body+=f'<div style="position:absolute;left:{X-200}px;top:{Y-bh/2}px;width:400px;text-align:center;font:700 {z}px/1.15 ui-serif,Georgia,serif;color:{"#FFF1CF" if night else "#22355E"};-webkit-text-stroke:3px {"#121B33" if night else "#FFF9EC"};paint-order:stroke fill;white-space:pre">{html.escape(q)}</div>'
    hit=[(p[0].replace('\n',' '),q[0].replace('\n',' ')) for j,p in enumerate(boxes) for q in boxes[j+1:] if p[1]<q[3] and q[1]<p[3] and p[2]<q[4] and q[2]<p[4]]
    if hit: print(os.path.basename(v['out']),'names touch:',hit)
    open(f'{D}/look/{i}.html','w').write(f'<meta charset="utf-8"><body style="margin:0;overflow:hidden;background:#f0f">{body}</body>'); return dict(url=f'file://{D}/look/{i}.html',out=v['out'],w=w,h=h,s=v.get('s',1))
if __name__=='__main__':
    os.makedirs(D+'/look',exist_ok=True); V=json.load(open(sys.argv[1])); json.dump([page(v,i) for i,v in enumerate(V)],open(D+'/look/jobs.json','w')); sys.exit(subprocess.call(['node','shots.mjs','look/jobs.json'],cwd=D))
