# Tap the dock's Pause (also while the voice is still working), then print CPU.
import re,time; from ui import *
def st():
    m=re.search(r'state=([A-Z]+)\(',sh(f'dumpsys media_session | grep -A8 "{P}/"')); return m and m[1]
n=find('Pause'); b=n[1]; print('before',cpu(1.5),'%',st())
tap((b[0]+b[2])//2,(b[1]+b[3])//2); t=time.time()
while time.time()-t<16: c=cpu(1.5); print(f'{time.time()-t:.0f}s:{c}%',end=' ',flush=True)
print(st())
