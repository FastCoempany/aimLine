"""Python prototype of the detector + solver, used to check the logic on a real
screenshot before porting the same steps to Swift."""
import sys, math
import numpy as np
from PIL import Image, ImageDraw

def classify(px):
    r, g, b = px[..., 0], px[..., 1], px[..., 2]
    mx = np.maximum(np.maximum(r, g), b)
    board = (mx < 80) & (b > r + 15)
    ball = (r > 200) & (g > 150) & (g < 235) & (b < 140)
    ring = (r > 170) & (g > 70) & (g < 150) & (b < 110)
    white = (r > 215) & (g > 215) & (b > 215)
    block = (mx > 110) & ~ball & ~ring & ~white
    return board, ball, ring, white, block

def find_board(img):
    board, *_ = classify(img)
    h, w = board.shape
    colfrac = board.mean(axis=0)
    cols = np.where(colfrac > 0.25)[0]
    x0, x1 = cols.min(), cols.max() + 1
    rowfrac = board[:, x0:x1].mean(axis=1)
    rows = np.where(rowfrac > 0.25)[0]
    # longest contiguous run of board rows
    best = (0, 0); s = rows[0]; prev = rows[0]
    for y in list(rows[1:]) + [None]:
        if y is None or y != prev + 1:
            if prev - s > best[1] - best[0]: best = (s, prev)
            if y is not None: s = y
        if y is not None: prev = y
    y0, y1 = best[0], best[1] + 1
    return x0, y0, x1, y1

def detect(img):
    x0, y0, x1, y1 = find_board(img)
    ncols = 8
    cell = (x1 - x0) / ncols
    nrows = int(round((y1 - y0) / cell))
    _, ball, ring, white, block = classify(img)
    cells = {}
    for rI in range(nrows):
        for cI in range(ncols):
            cx0 = int(x0 + cI * cell); cy0 = int(y0 + rI * cell)
            cs = int(cell)
            m = int(cs * 0.12)
            blk = block[cy0 + m:cy0 + cs - m, cx0 + m:cx0 + cs - m]
            rg = ring[cy0:cy0 + cs, cx0:cx0 + cs].mean()
            wh = white[cy0:cy0 + cs, cx0:cx0 + cs].mean()
            if rg > 0.03 and wh > 0.03:
                cells[(rI, cI)] = ('ring',)
                continue
            n = blk.shape[0]; q = n // 3
            corners = {
                'TL': blk[:q, :q].mean(), 'TR': blk[:q, -q:].mean(),
                'BL': blk[-q:, :q].mean(), 'BR': blk[-q:, -q:].mean(),
            }
            centre = blk[q:-q, q:-q].mean()
            total = blk.mean()
            if total < 0.25:
                continue
            full = [k for k, v in corners.items() if v > 0.5]
            empty = [k for k, v in corners.items() if v < 0.15]
            if len(empty) == 1 and len(full) >= 1:
                # right angle sits opposite the empty corner
                opp = {'TL': 'BR', 'TR': 'BL', 'BL': 'TR', 'BR': 'TL'}[empty[0]]
                cells[(rI, cI)] = ('tri', opp)
            elif len(full) >= 3:
                cells[(rI, cI)] = ('sq',)
            else:
                cells[(rI, cI)] = ('?', corners, centre)
    # launch point: ball pixels in the bottom band
    band = ball[int(y1 - cell * 0.45):y1, x0:x1]
    ys, xs = np.nonzero(band)
    launch = None
    if len(xs):
        launch = (xs.mean() + x0)
    return dict(x0=x0, y0=y0, x1=x1, y1=y1, cell=cell, nrows=nrows, cells=cells, launch=launch)

if __name__ == '__main__':
    img = np.array(Image.open(sys.argv[1]).convert('RGB')).astype(int)
    d = detect(img)
    print({k: v for k, v in d.items() if k != 'cells'})
    for k, v in sorted(d['cells'].items()):
        print(k, v)
