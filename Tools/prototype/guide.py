import sys, math, numpy as np
from PIL import Image
from proto2 import classify
def guide(f, x0, y0, cell, lxpx, lypx, blocks, scale):
    im=np.array(Image.open(f).convert('RGB').resize((300,int(300*2576/1184)))).astype(int)
    k=classify(im); h,w=k.shape
    lx=lxpx*scale; ly=lypx*scale
    angs=[]
    for y in range(int(ly-3*cell), int(ly-0.3*cell)):
        for x in range(max(0,int(lx-3*cell)), min(w,int(lx+3*cell))):
            if k[y,x] not in (5,4,3): continue
            c=int((x-x0)/cell); r=int((y-y0)/cell)
            if (r,c) in blocks: continue
            d=math.hypot(x-lx, ly-y)
            if 0.9*cell<=d<=3*cell: angs.append(math.degrees(math.atan2(ly-y, x-lx)))
    angs.sort(); best=(0,0); j=0
    for i in range(len(angs)):
        while angs[i]-angs[j]>3: j+=1
        if i-j+1>best[0]: best=(i-j+1,j)
    sl=angs[best[1]:best[1]+best[0]]
    return len(angs), np.mean(sl), np.median(sl)
s=300/1184
print('board3', guide('../../TestBoards/board3_colours_pink_ball.png',3,136,36.75,835,1968,{(4,0)},s),'expect 134.4')
print('board4', guide('../../TestBoards/board4_game_guide_left_wall.png',3,136,36.75,205,1968,{(4,1),(3,1)},s),'expect 120.8')
