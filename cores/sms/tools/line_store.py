# Smallest rolling line store that keeps sms_video.sv's picture exact (timing arithmetic only)
import math
H=746; L=H/262.0          # HDMI lines per console line
modes=[]
for src in (192,224,240):
    for z,(top,wh,sync) in enumerate([(0,720,-23),(12,576,-125),(24,432,-250)]):
        modes.append(("SMS %d z%d"%(src,z),src,top,wh,sync,0))
for z,(top,wh) in enumerate([(0,720),(12,576),(24,432)]):
    for gt in (24,40):
        modes.append(("GG top%d z%d"%(gt,z),144,top,wh,-91,gt))
worst={}
for name,src,top,wh,sync,off in modes:
    # screen line n of the window shows row floor(n*src/wh), fetched during the line before
    first={};last={}
    for n in range(wh):
        r=n*src//wh; t=top+n-1+1282/1661
        first.setdefault(r,t); last[r]=t+(1661-1282)/1661
    margin=min(first[r]-(sync+(off+r+1)*L) for r in range(src))   # written before read (HDMI lines)
    def ok(K):
        for r in range(src):
            if r+K<src and sync+(off+r+K)*L<=last[r]+L: return False      # one console line to spare
            j=r%K
            if sync+H+(off+j)*L<=last[r]+L: return False
        return True
    K=next((k for k in range(2,513) if ok(k)),None)
    print("%-14s min rows %3d   write ahead of first read: %.1f console lines"%(name,K,margin/L))
    g=name.split()[0]; worst[g]=max(worst.get(g,0),K)
print(worst)

print("--- with the console's start point chosen per mode (at least 4 console lines of lead)")
worst={}
for name,src,top,wh,sync0,off in modes:
    if off==40: continue
    first={};last={}
    for n in range(wh):
        r=n*src//wh; t=top+n-1+1282/1661
        first.setdefault(r,t); last[r]=t+(1661-1282)/1661
    best=None
    for sync in range(-600,0):
        if min(first[r]-(sync+(off+r+1)*L) for r in range(src))<4*L: continue
        def ok(K):
            for r in range(src):
                if r+K<src and sync+(off+r+K)*L<=last[r]+L: return False
                if sync+H+(off+r%K)*L<=last[r]+L: return False
            return True
        K=next((k for k in range(2,513) if ok(k)),None)
        if K and (best is None or K<best[0] or (K==best[0] and sync>best[1])): best=(K,sync)
    g=name.split()[0]; worst[g]=max(worst.get(g,0),best[0])
    print("%-14s rows %3d  start %d"%(name,*best))
print(worst)
