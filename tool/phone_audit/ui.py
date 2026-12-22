import subprocess,sys,re,time,xml.etree.ElementTree as T
A='/Users/akshatthegreat/Library/Android/sdk/platform-tools/adb'
P='com.speakingbooks.app.dev'
def sh(*a): return subprocess.run([A,'shell',*a],capture_output=True,text=True).stdout
def nodes():
    for _ in range(3):
        sh('uiautomator','dump','/sdcard/ui_audit.xml'); x=sh('cat','/sdcard/ui_audit.xml')
        try: r=T.fromstring(x); break
        except Exception: time.sleep(.5)
    else: return []
    o=[]
    for n in r.iter('node'):
        t=(n.get('text') or n.get('content-desc') or n.get('hint') or '').replace('\n',' | ')
        b=list(map(int,re.findall(r'-?\d+',n.get('bounds'))))
        if t and n.get('package')==P: o.append((t,b,n.get('clickable')))
    return o
def guard():
    # Never send input to another app: a call or popup may have taken over.
    # Heads-up banners don't take focus, so a ringing call is checked too.
    f=sh('dumpsys window | grep mCurrentFocus')
    if P+'/' not in f: sys.exit('STOPPED: another app is in front: '+f.strip()[-90:])
    if re.search(r'mCallState=[12]',sh('dumpsys telephony.registry')): sys.exit('STOPPED: phone call')
def tap(x,y): guard(); sh('input','tap',str(x),str(y))
def swipe(*a): guard(); sh('input','swipe',*map(str,a))
def find(t,ns=None):
    ns=ns or nodes()
    for n in ns:
        if t.lower()==n[0].lower(): return n
    for n in ns or nodes():
        if t.lower() in n[0].lower(): return n
def taptext(t):
    n=find(t)
    if not n: print('NOT FOUND',t); return False
    b=n[1]; tap((b[0]+b[2])//2,(b[1]+b[3])//2); return True
def ticks():
    p=sh('pidof',P).strip(); f=sh('cat',f'/proc/{p}/stat').split(); return int(f[13])+int(f[14])
def cpu(s=5):
    a=ticks();t=time.time();time.sleep(s);return round((ticks()-a)/(time.time()-t))
if __name__=='__main__':
    c=sys.argv[1]
    if c=='ls':
        for t,b,k in nodes(): print(b,k[0],t[:110])
    elif c=='tap': print(taptext(sys.argv[2]))
    elif c=='swipe': swipe(*sys.argv[2:])
    elif c=='cpu': print(cpu(float(sys.argv[2])),'% of one core')
