import numpy as np
from PIL import Image
from proto2 import detect
def analyse(f, cl):
    full=Image.open(f).convert('RGB'); W=300; sc=full.width/W
    small=np.array(full.resize((W,int(full.height/sc)), Image.BILINEAR)).astype(int)
    d,cells=detect(small); fa=np.array(full).astype(int)
    print('==',f.split('/')[-1],'y0',d['y0'],'rows',d['rows'])
    for r,c,name in cl:
        cell=d['cell']*sc; x0=int((d['x0']+c*d['cell'])*sc); y0=int((d['y0']+r*d['cell'])*sc); s=int(cell)
        px=fa[y0:y0+s,x0:x0+s]; R,G,B=px[...,0],px[...,1],px[...,2]
        mx=np.maximum(np.maximum(R,G),B); mn=np.minimum(np.minimum(R,G),B)
        board=(mx<80)&(B>R+15); m=s//4
        pink=(R>170)&(B>110)&(G<140)&(R>G+50)
        white=(R>215)&(G>215)&(B>215)
        cy,cx=s//2,s//2; k=int(s*0.22)
        core=white[cy-k:cy+k, cx-k:cx+k]
        ys,xs=np.nonzero(core)
        hx=(xs.max()-xs.min()+1) if len(xs) else 0; hy=(ys.max()-ys.min()+1) if len(ys) else 0
        # white pixels along the centre row band vs centre column band, outside the very centre dot
        band=max(2,s//30)
        rowband=white[cy-band:cy+band, :]; colband=white[:, cx-band:cx+band]
        hor=rowband[:, np.r_[0:cx-k//2, cx+k//2:s]].mean(); ver=colband[np.r_[0:cy-k//2, cy+k//2:s], :].mean()
        bandmask=np.ones((s,s),bool); bandmask[int(s*.12):int(s*.88),int(s*.12):int(s*.88)]=False
        bright=((mx>150)&(mx-mn>70))[bandmask].mean()
        inner=board[m:s-m,m:s-m].mean()
        print('  %-20s %-10s pink=%.3f white=%.3f inner_board=%.2f border_bright=%.2f hor=%.3f ver=%.3f'%(name,str(cells.get((r,c)))[:10],pink.mean(),white.mean(),inner,bright,hor,ver))
F='/home/claude/vid/frames/'
analyse(F+'burst_blue.png',[(4,5,'starburst blue'),(4,4,'normal 90'),(3,7,'normal 160'),(4,6,'normal 60')])
analyse(F+'v6_start.png',[(2,1,'starburst green 80'),(3,4,'laser horizontal'),(2,7,'laser vertical'),(4,1,'+ball icon'),(3,0,'normal 40'),(5,0,'normal 17 glow')])
analyse(F+'cross_greendash.png',[(1,2,'green dashed 60'),(3,6,'crosshair'),(1,1,'normal 40')])
