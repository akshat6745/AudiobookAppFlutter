# Every change of playback state for <secs>, with the time it lasted.
import re,sys,time; from ui import *
t0=last=time.time(); cur=None
while time.time()-t0<float(sys.argv[1]):
    o=sh(f'dumpsys media_session | grep -A8 "{P}/"'); m=re.search(r'state=([A-Z]+)\(\d+\), position=(\d+).*?speed=([\d.]+)',o); s=(m[1],m[3]) if m else None
    if s!=cur:
        if cur: print(f'{cur} {time.time()-last:.1f}s',flush=True)
        cur,last=s,time.time()
print(cur,f'{time.time()-last:.1f}s (still)')
