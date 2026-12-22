# Delay from each touch to the first changed frame. Usage: latency.py x,y,pause_s ...
# Touch times come from logcat, frame times from screenrecord's own metadata.
import re,struct,subprocess,sys,time; from ui import *
import numpy as np
F='/sdcard/lat.mp4'; W=106; H=231
taps=[tuple(map(float,a.split(','))) for a in sys.argv[1:]]
guard(); subprocess.run([A,'logcat','-c'])
n=int(sum(t[2] for t in taps)+4)
r=subprocess.Popen([A,'shell','screenrecord','--time-limit',str(n),'--bit-rate','16M',F]); time.sleep(1.5)
for x,y,p in taps: tap(int(x),int(y)); time.sleep(p)
r.wait(); subprocess.run([A,'pull',F,'lat.mp4'],capture_output=True)
log=subprocess.run([A,'logcat','-d','-v','epoch','-s','OplusViewDragTouchViewHelper'],capture_output=True,text=True).stdout
ups=[float(l.split()[0]) for l in log.splitlines() if 'action = 1' in l]
d=open('lat.mp4','rb').read(); i=d.find(b'#VV1NSC0PET1ME2#'); assert i>0,'no timing metadata'
ver,off,cnt=struct.unpack_from('<IqI',d,i+16); ts=[(t+off)/1e9 for t in struct.unpack_from(f'<{cnt}q',d,i+32)]
raw=subprocess.run(['ffmpeg','-v','error','-i','lat.mp4','-fps_mode','passthrough','-vf',f'scale={W}:{H},format=gray','-f','rawvideo','-'],capture_output=True).stdout
fr=np.frombuffer(raw,np.uint8).reshape(-1,H,W).astype(int)[:,12:]
print('frames',len(fr),'timestamps',cnt,'touches',len(ups),'offset ok',abs(ts[0]-ups[0])<60 if ups else None)
for u in ups:
    k=[j for j,t in enumerate(ts[:len(fr)]) if u-.05<=t<u+1.2]
    base=[j for j,t in enumerate(ts[:len(fr)]) if u-.4<=t<u-.05]
    noise=max([np.abs(fr[a]-fr[b]).mean() for a,b in zip(base,base[1:])] or [0])
    ref=fr[base[-1]] if base else fr[k[0]]
    out=[(round((ts[j]-u)*1000),round(np.abs(fr[j]-ref).mean(),2)) for j in k]
    hit=next((m for m,v in out if v>max(.35,noise*3)),None)
    print('first change',hit,'ms after finger-up | noise',round(noise,2),'|',[(m,float(v)) for m,v in out[:40:3]])
