# Real sound output: how long the app's audio track runs and stops, for <secs>.
import re,sys,time; from ui import *
pid=sh(f'pidof {P}').strip(); t0=last=time.time(); cur=None; off=0
while time.time()-t0<float(sys.argv[1]):
    o=sh(f"dumpsys audio | grep 'AudioPlaybackConfiguration' | grep '/{pid} '"); s='sound' if 'state:started' in o else 'silent'
    if s!=cur:
        if cur:
            d=time.time()-last; off+=d*(cur=='silent'); print(f'{cur} {d:.1f}s',flush=True)
        cur,last=s,time.time()
d=time.time()-last; off+=d*(cur=='silent'); print(f'{cur} {d:.1f}s (still) | silent {off:.0f}s of {sys.argv[1]}')
