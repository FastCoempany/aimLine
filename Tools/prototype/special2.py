import sys, glob, numpy as np
from PIL import Image, ImageDraw
sys.path.insert(0,'/home/claude/aimline/Tools/prototype')
from proto2 import detect
def masks(px):
    R,G,B=px[...,0],px[...,1],px[...,2]
    mx=np.maximum(np.maximum(R,G),B); mn=np.minimum(np.minimum(R,G),B)
    board=(mx<80)&(B>R+15)
    pink=(R>170)&(B>100)&(G<140)&(R>G+50)
    solid=(mx>90)&~board
    bar=(R>170)&(G>150)&~pink
    return board,pink,solid,bar
def special(img,d,r,c):
    cell=d['cell']; x0=d['x0']+c*cell; y0=d['y0']+r*cell; s=int(cell)
    px=img[int(y0):int(y0)+s, int(x0):int(x0)+s]
    if px.shape[0]<s or px.shape[1]<s: return None,{}
    board,pink,solid,bar=masks(px)
    q=s//4; centre=board[q:s-q,q:s-q].mean()
    f={'pink':pink.mean(),'centre':centre}
    if pink.mean()>0.04 and centre>0.25:
        k=max(1,s//10); m=int(s*0.3)
        hseg=np.r_[int(s*.1):m, s-m:int(s*.9)]
        h=bar[s//2-k:s//2+k, hseg].mean(); v=bar[hseg, s//2-k:s//2+k].mean()
        f.update(h=h,v=v)
        return ('laser'+('H' if h>0.25 else '')+('V' if v>0.25 else '')), f
    b=max(2,int(s*0.14)); a,e=int(s*.15),int(s*.85)
    sides=[solid[:b,a:e].mean(), solid[s-b:,a:e].mean(), solid[a:e,:b].mean(), solid[a:e,s-b:].mean()]
    f.update(sides=min(sides))
    if min(sides)>0.3 and centre>0.2: return 'starburst', f
    return None, f
if __name__=='__main__':
    out=[]
    for fn in sorted(glob.glob('v*_*.png')):
        img=np.array(Image.open(fn).convert('RGB')).astype(int)
        try: d,cells=detect(img)
        except Exception as ex: continue
        if d is None: continue
        found=[]
        for r in range(int(d['rows'])):
            for c in range(8):
                k,f=special(img,d,r,c)
                if k: found.append((r,c,k))
        out.append((fn,d,found))
        print(fn, found)
    import pickle; pickle.dump(out,open('/tmp/spec.pkl','wb'))
