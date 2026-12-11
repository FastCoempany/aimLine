"""Prototype v2: blocks and balls are found by being solid and non-board, not by exact colour."""
import sys, numpy as np
from PIL import Image
def classify(px):
    r,g,b=px[...,0],px[...,1],px[...,2]
    mx=np.maximum(np.maximum(r,g),b); mn=np.minimum(np.minimum(r,g),b)
    k=np.zeros(r.shape,np.uint8)              # 0 other
    board=(mx<80)&(b>r+15)
    hidden=~board&(mx<70)&(mx-mn<14)
    white=(r>215)&(g>215)&(b>215)
    solid=~board&~hidden&~white&(mx>90)
    ringc=solid&(r>170)&(g>70)&(g<150)&(b<110)
    k[board]=1;k[hidden]=6;k[white]=4;k[solid]=5;k[ringc]=3
    return k
def detect(img,cols=8):
    k=classify(img); h,w=k.shape
    colfrac=(k==1).mean(axis=0); cs=np.where(colfrac>0.25)[0]; x0,x1=cs.min(),cs.max()+1
    rowfrac=(k[:,x0:x1]==1).mean(axis=1); isb=rowfrac>0.25
    cell=(x1-x0)/cols
    runs=[]; s0=-1
    for y in range(h+1):
        v= isb[y] if y<h else False
        if v and s0<0: s0=y
        elif not v and s0>=0: runs.append((s0,y-1)); s0=-1
    runs=[r for r in runs if (r[1]-r[0]+1)>=cell*0.4]
    groups=[]
    for r in runs:
        if groups and r[0]-groups[-1][1] <= cell*3.2: groups[-1]=[groups[-1][0], r[1], groups[-1][2]+r[1]-r[0]+1]
        else: groups.append([r[0], r[1], r[1]-r[0]+1])
    best=max(groups,key=lambda g:g[2])
    span=round((best[1]+1-best[0])/cell)
    rows=10
    y0=best[0]; y1=int(round(y0+rows*cell))
    def fr(code,a,b_,c,d): 
        sub=k[b_:d,a:c]; return (sub==code).mean() if sub.size else 0
    def frs(a,b_,c,d):
        sub=k[b_:d,a:c]; return ((sub==5)|(sub==3)).mean() if sub.size else 0
    cells={}; csz=int(cell); m=int(csz*0.12)
    for r in range(rows):
        for c in range(cols):
            cx0=int(x0+c*cell); cy0=int(y0+r*cell)
            whole=frs(cx0,cy0,cx0+csz,cy0+csz)
            if fr(3,cx0,cy0,cx0+csz,cy0+csz)>0.03 and fr(4,cx0,cy0,cx0+csz,cy0+csz)>0.03 and whole<0.45:
                cells[(r,c)]='ring'; continue
            ix0,iy0,n=cx0+m,cy0+m,csz-2*m; q=max(n//3,1)
            tot=frs(ix0,iy0,ix0+n,iy0+n)
            if tot<0.25: continue
            cor={'TL':frs(ix0,iy0,ix0+q,iy0+q),'TR':frs(ix0+n-q,iy0,ix0+n,iy0+q),'BL':frs(ix0,iy0+n-q,ix0+q,iy0+n),'BR':frs(ix0+n-q,iy0+n-q,ix0+n,iy0+n)}
            full=[a for a,v in cor.items() if v>0.5]; empty=[a for a,v in cor.items() if v<0.15]
            if fr(6,ix0,iy0,ix0+n,iy0+n)>0.2: cells[(r,c)]='sq*'
            elif len(empty)==1 and full: cells[(r,c)]='tri-'+{'TL':'BR','TR':'BL','BL':'TR','BR':'TL'}[empty[0]]
            elif len(full)>=3: cells[(r,c)]='sq'
            else: cells[(r,c)]=('?',{a:round(v,2) for a,v in cor.items()})
    band_top=int(y1-cell*0.45)
    band=(k[band_top:y1,x0:x1]==5)|(k[band_top:y1,x0:x1]==3)
    hist=band.sum(axis=0).astype(float)
    sm=np.convolve(hist,np.ones(max(int(cell*0.3),1)),'same')
    launch=(int(np.argmax(sm))/cell) if sm.max()>=3 else None
    fly=0
    for r in range(rows):
        for c in range(cols):
            if (r,c) in cells: continue
            cx0=int(x0+c*cell); cy0=int(y0+r*cell); ye=min(cy0+csz,band_top)
            if ye>cy0: fly+=int(((k[cy0:ye,cx0:cx0+csz]==5)|(k[cy0:ye,cx0:cx0+csz]==3)).sum())
    return dict(x0=x0,y0=y0,x1=x1,y1=y1,cell=cell,rows=rows,launch=launch,fly_cells=fly/(cell*cell)),cells
if __name__=='__main__':
  for f in sys.argv[1:]:
    im=np.array(Image.open(f).convert('RGB').resize((300,int(300*2576/1184)))).astype(int)
    d,cells=detect(im); print('==',f.split('/')[-1],{k:(round(float(v),2) if v is not None else None) for k,v in d.items()})
    for rc in sorted(cells): print('  ',rc,cells[rc])
