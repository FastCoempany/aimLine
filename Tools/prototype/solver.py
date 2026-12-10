import math
EPS=1e-7
def poly_for(kind, c, r, orient=None):
    x0,y0,x1,y1=c,r,c+1,r+1
    if kind=='sq': return [(x0,y0),(x1,y0),(x1,y1),(x0,y1)]
    corners={'TL':(x0,y0),'TR':(x1,y0),'BR':(x1,y1),'BL':(x0,y1)}
    order=['TL','TR','BR','BL']; skip={'TL':'BR','TR':'BL','BR':'TL','BL':'TR'}[orient]
    return [corners[k] for k in order if k!=skip]
def offset(poly, d):
    # poly clockwise in screen coords (y down). outward normal of edge a->b = (dy,-dx) normalized
    n=len(poly); lines=[]
    for i in range(n):
        ax,ay=poly[i]; bx,by=poly[(i+1)%n]; dx,dy=bx-ax,by-ay; L=math.hypot(dx,dy); nx,ny=dy/L,-dx/L
        lines.append((ax+nx*d,ay+ny*d,dx,dy))
    out=[]
    for i in range(n):
        p=lines[i-1]; q=lines[i]
        # intersect p line with q line
        den=p[2]*q[3]-p[3]*q[2]
        t=((q[0]-p[0])*q[3]-(q[1]-p[1])*q[2])/den
        out.append((p[0]+p[2]*t,p[1]+p[3]*t))
    return out
def simulate(blocks, rings, W, H, lx, rad, ang_deg, nballs, maxb=300, record=False):
    hp=[b['hp'] for b in blocks]; polys=[offset(b['poly'],rad) for b in blocks]
    edges=[]
    for i,p in enumerate(polys):
        for k in range(len(p)):
            ax,ay=p[k]; bx,by=p[(k+1)%len(p)]; dx,dy=bx-ax,by-ay; L=math.hypot(dx,dy)
            edges.append((i,ax,ay,dx,dy,dy/L,-dx/L))
    got=set(); dmg=0; killed=[]; path=[]
    a=math.radians(ang_deg)
    for ball in range(nballs):
        x,y=lx,H-rad; dx,dy=math.cos(a),-math.sin(a)
        if record and ball==0: path=[(x,y)]
        for _ in range(maxb):
            best=1e9; hit=None
            # walls
            if dx<0: t=(rad-x)/dx; 
            else: t=(W-rad-x)/dx if dx>0 else 1e9
            if 0<t<best: best=t; hit=('wx',)
            if dy<0:
                t=(rad-y)/dy
                if 0<t<best: best=t; hit=('wy',)
            elif dy>0:
                t=(H-rad-y)/dy
                if 0<t<best: best=t; hit=('floor',)
            for (i,ax,ay,ex,ey,nx,ny) in edges:
                if hp[i]<=0: continue
                dn=dx*nx+dy*ny
                if dn>=0: continue
                den=dx*ey-dy*ex
                if abs(den)<1e-12: continue
                t=((ax-x)*ey-(ay-y)*ex)/den
                u=((ax-x)*dy-(ay-y)*dx)/den
                if t>EPS and -1e-9<=u<=1+1e-9 and t<best: best=t; hit=('e',i,nx,ny)
            # rings
            for j,(rx,ry) in enumerate(rings):
                if j in got: continue
                fx,fy=x-rx,y-ry; bq=fx*dx+fy*dy; cq=fx*fx+fy*fy-0.35**2; disc=bq*bq-cq
                if disc>=0:
                    t=-bq-math.sqrt(disc)
                    if 0<t<best: got.add(j)
            x+=dx*best; y+=dy*best
            if record and ball==0: path.append((x,y))
            if hit[0]=='floor': break
            if hit[0]=='wx': dx=-dx
            elif hit[0]=='wy': dy=-dy
            else:
                _,i,nx,ny=hit; d=dx*nx+dy*ny; dx-=2*d*nx; dy-=2*d*ny
                hp[i]-=1; dmg+=1
                if hp[i]==0: killed.append(i)
            # avoid near-horizontal loops
            if abs(dy)<0.02: dy=0.02 if dy>=0 else -0.02; n=math.hypot(dx,dy); dx/=n; dy/=n
    return dict(dmg=dmg,killed=killed,rings=len(got),path=path)
def score(res, blocks, H):
    s=res['dmg']+300*res['rings']
    for i in res['killed']: s+=1000*(1+2*blocks[i]['row']/H)
    return s
def solve(blocks, rings, W, H, lx, rad, nballs):
    best=None
    for k in range(0,341):
        ang=5+k*0.5
        r=simulate(blocks,rings,W,H,lx,rad,ang,nballs)
        sc=score(r,blocks,H)
        if best is None or sc>best[0]: best=(sc,ang,r)
    return best
