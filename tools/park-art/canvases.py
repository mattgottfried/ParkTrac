"""Where each drawing is: middle (lat, lon), meters in one drawing unit, half its side in units. Worked out from parks.py."""
import math,parks
CANVAS={}
for k,C in {**parks.PARKS,**parks.BACK}.items():
    la,lo,cx,cy,m=C['center']; CANVAS[k]=(la-(239.3-cy)*m/110900,lo+(195.7-cx)*m/(math.cos(math.radians(la))*111320),m,C.get('half',540))
