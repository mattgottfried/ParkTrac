#!/usr/bin/env python3
"""Writes the landmark drawings as day/night image sets for the app's asset catalog.  python3 landmarks.py .../Assets.xcassets/Landmarks"""
import json,os,sys,parks
OUT=sys.argv[1]; used=sorted({m[0] for C in [*parks.PARKS.values(),*parks.BACK.values()] for m in C['marks']})
LAMP='<defs><radialGradient id="lamp"><stop offset="0" stop-color="#FFD27A" stop-opacity="0.5"/><stop offset="1" stop-color="#FFD27A" stop-opacity="0"/></radialGradient></defs>'
for n in used:
    d=f'{OUT}/{n}.imageset'; os.makedirs(d,exist_ok=True)
    for night in(False,True):
        open(f'{d}/{n}{"-night" if night else ""}.svg','w').write(f'<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80" viewBox="0 0 80 80">{LAMP if night else ""}<g transform="translate(40 60)">{parks.MARK[n](0,0,1,night)}</g></svg>')
    json.dump(dict(images=[dict(filename=f'{n}.svg',idiom='universal'),dict(appearances=[dict(appearance='luminosity',value='dark')],filename=f'{n}-night.svg',idiom='universal')],info=dict(author='xcode',version=1),properties={'preserves-vector-representation':True}),open(f'{d}/Contents.json','w'),indent=2)
if not os.path.exists(f'{OUT}/Contents.json'): json.dump(dict(info=dict(author='xcode',version=1),properties={'provides-namespace':True}),open(f'{OUT}/Contents.json','w'),indent=2)
print(len(used),'landmarks:',', '.join(used))
