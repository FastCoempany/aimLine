"""Prototype: find balls in flight as small solid blobs outside block cells."""
import sys, numpy as np
from PIL import Image
from proto2 import classify, detect
def find_balls(img, d, cells):
    k = classify(img); h, w = k.shape
    solid = (k == 5) | (k == 3)
    mask = np.zeros_like(solid)
    x0, y0, cell = int(d['x0']), int(d['y0']), d['cell']
    mask[y0:int(d['y1']), x0:int(d['x1'])] = True
    for (r, c) in cells:
        cx0 = int(x0 + c * cell); cy0 = int(y0 + r * cell)
        mask[cy0:cy0 + int(cell) + 1, cx0:cx0 + int(cell) + 1] = False
    sol = solid & mask
    seen = np.zeros_like(sol); out = []
    ball_area = np.pi * (0.165 * cell) ** 2
    for y in range(h):
        for x in range(w):
            if sol[y, x] and not seen[y, x]:
                stack = [(y, x)]; seen[y, x] = True; pts = []
                while stack:
                    cy, cx = stack.pop(); pts.append((cy, cx))
                    for ny, nx in ((cy+1,cx),(cy-1,cx),(cy,cx+1),(cy,cx-1)):
                        if 0 <= ny < h and 0 <= nx < w and sol[ny, nx] and not seen[ny, nx]:
                            seen[ny, nx] = True; stack.append((ny, nx))
                a = len(pts)
                if a < ball_area * 0.35: continue
                ys = np.array([p[0] for p in pts]); xs = np.array([p[1] for p in pts])
                bw, bh = np.ptp(xs) + 1, np.ptp(ys) + 1
                fill = a / (bw * bh)
                if fill < 0.45:  # thin streaks: aim guide or trails
                    continue
                rgb = img[ys, xs].mean(axis=0)
                col = 'pink' if rgb[0] > 180 and rgb[2] > 140 else ('yellow' if rgb[0] > 180 and rgb[2] < 140 else 'other')
                n = max(1, int(round(a / ball_area)))
                out.append(dict(x=round((xs.mean() - x0) / cell, 2), y=round((ys.mean() - y0) / cell, 2), n=n, colour=col, area=a))
    return out
for f in sys.argv[1:]:
    im = np.array(Image.open(f).convert('RGB').resize((300, int(300 * 2576 / 1184)))).astype(int)
    d, cells = detect(im)
    cells = {rc: v for rc, v in cells.items() if not isinstance(v, tuple)}
    if 'board1' in f: cells = {(1,3):1,(2,2):1,(2,3):1,(3,2):1,(3,3):1,(4,3):1}
    b = find_balls(im, d, cells)
    print('==', f.split('/')[-1], 'balls found:', sum(x['n'] for x in b))
    for x in b: print('  ', x)
