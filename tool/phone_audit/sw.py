import sys,time,re; from ui import *
def cur():
    o=sh('dumpsys media_session | grep -A8 "speakingbooks.app.dev/"'); s=re.search(r'state=([A-Z]+)\(',o); d=re.search(r'description=([^,\n]*)',o); return (s and s[1], d and d[1][:50])
old=cur(); print('before',old); 
if not taptext(sys.argv[1]): sys.exit(1)
t=time.time()
while time.time()-t<25:
    c=cur()
    if c[0]=='PLAYING' and c[1]!=old[1]: print(f'playing after {time.time()-t:.1f}s',c); break
    time.sleep(.15)
else: print('NOT PLAYING after 25s',c)
