# Watches playback for <secs> and prints every stop longer than 0.3 s.
import re,sys,time; from ui import *
end=time.time()+float(sys.argv[1]); off=None; last=None; n=0
while time.time()<end:
    o=sh(f'dumpsys media_session | grep -A8 "{P}/"'); s=re.search(r'state=([A-Z]+)\(',o); s=s and s[1]; d=re.search(r'description=[^,]*, (.{0,40})',o); d=d and d[1]
    now=time.time(); n+=1
    if s!='PLAYING': off=off or now
    elif off:
        if now-off>.3: print(f'gap {now-off:.1f}s',"| new paragraph" if d!=last else "| MID-PARAGRAPH",flush=True)
        off=None
    if s=='PLAYING': last=d
print('samples',n,'ended',s, f'stopped for {time.time()-off:.1f}s' if off else '')
