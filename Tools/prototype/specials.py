import sys, numpy as np
from PIL import Image
from proto2 import classify, detect
def load(f):
    im=Image.open(f).convert('RGB'); w=300; h=int(im.height*w/im.width)
    return np.array(im.resize((w,h), Image.BILINEAR)).astype(int)
def feats(img, d, r, c):
    cell=d['cell']; x0=int(d['x0']+c*cell); y0=int(d['y0']+r*cell); s=int(cell)
    px=img[y0:y0+s, x0:x0+s]; R,G,B=px[...,0],px[...,1],px[...,2]
    mx=np.maximum(np.maximum(R,G),B); mn=np.minimum(np.minimum(R,G),B)
    board=(mx<80)&(B>R+15)
    pink=(R>170)&(B>110)&(G<130)&(R>G+60)
    white=(R>200)&(G>200)&(B>200)
    orange=(R>190)&(G>80)&(G<170)&(B<90)
    m=s//4; inner=board[m:s-m, m:s-m].mean()
    band=np.ones((s,s),bool); band[3:s-3,3:s-3]=False
    bright=((mx>150)&(mx-mn>70))[band].mean()
    q=s//3
    wh=white[q:s-q,:].mean() if white.any() else 0  # middle rows
    wv=white[:,q:s-q].mean() if white.any() else 0
    # white spread: horizontal extent vs vertical extent of white pixels
    ys,xs=np.nonzero(white)
    spanx=(xs.max()-xs.min()+1)/s if len(xs) else 0; spany=(ys.max()-ys.min()+1)/s if len(ys) else 0
    return dict(pink=round(pink.mean(),3), white=round(white.mean(),3), orange=round(orange.mean(),3), inner_board=round(inner,2), border_bright=round(bright,2), wspan_x=round(spanx,2), wspan_y=round(spany,2), solid=round(((mx>90)&~board).mean(),2))
F='/home/claude/vid/frames/'
cases=[('burst_blue.png',[(4,5,'starburst blue'),(4,4,'normal 90'),(3,7,'normal 160')]),
       ('v6_start.png',[(2,1,'starburst green 80'),(3,4,'laser horizontal'),(2,7,'laser vertical'),(4,1,'+ball icon'),(3,0,'normal 40')]),
       ('cross_greendash.png',[(1,2,'green dashed 60'),(3,6,'crosshair')])]
for f,cl in cases:
    img=load(F+f); d,cells=detect(img)
    print('==',f,{k:round(float(v),1) for k,v in d.items() if v is not None})
    for r,c,name in cl:
        print('  %-20s'%name, cells.get((r,c)), feats(img,d,r,c))
