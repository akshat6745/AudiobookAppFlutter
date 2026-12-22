# Seconds from tapping "<label>" to sound: start_time.py "<label>"
import re,sys,time; from ui import *
def st():
    o=sh(f'dumpsys media_session | grep -A8 "{P}/"'); s=re.search(r'state=([A-Z]+)\(',o); return s and s[1]
if not taptext(sys.argv[1]): sys.exit(1)
t=time.time(); time.sleep(.3)
while time.time()-t<40 and st()!='PLAYING': time.sleep(.1)
print(f'{sys.argv[1]}: {time.time()-t:.1f}s {st()}')
