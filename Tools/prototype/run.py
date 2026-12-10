import sys, numpy as np
from PIL import Image, ImageDraw
from proto import detect
from solver import *
img=np.array(Image.open(sys.argv[1]).convert('RGB')).astype(int)
d=detect(img); cell=d['cell']
hps={(1,3):5,(2,2):34,(2,3):11,(3,2):73,(3,3):17,(4,3):36}
blocks=[];rings=[]
for (r,c),v in d['cells'].items():
    if v[0]=='ring': rings.append((c+.5,r+.5)); continue
    if v[0]=='?': continue
    poly=poly_for('sq' if v[0]=='sq' else 'tri',c,r,v[1] if v[0]=='tri' else None)
    blocks.append(dict(poly=poly,hp=hps.get((r,c),30),row=r))
lx=(d['launch']-d['x0'])/cell
import time;t=time.time()
best=solve(blocks,rings,8,d['nrows'],lx,0.165,40)
print('time',time.time()-t,'angle',best[1],'score',best[0],'dmg',best[2]['dmg'],'killed',len(best[2]['killed']),'rings',best[2]['rings'])
r=simulate(blocks,rings,8,d['nrows'],lx,0.165,best[1],1,record=True)
im=Image.open(sys.argv[1]).convert('RGB'); dr=ImageDraw.Draw(im)
P=[(d['x0']+x*cell,d['y0']+y*cell) for x,y in r['path'][:8]]
dr.line(P,fill=(255,0,255),width=8)
im.save('out.png')
