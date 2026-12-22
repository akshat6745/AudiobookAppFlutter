# Installs the profile APK. If the phone shows its installer screen, taps
# Install (then Open) only for our app and only once its check has passed.
import re,subprocess,time; from ui import A,sh
APK='build/app/outputs/flutter-apk/app-profile.apk'
p=subprocess.Popen([A,'install','-r','--user','0',APK],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
BAD=re.compile(r'virus|malware|malicious|harmful|dangerous|blocked|fail|not safe|unsafe|high.risk|risks? (found|detected)',re.I)
OK=re.compile(r'no (risks?|threats?|virus\w*|issues?)|passed|check complete|verified|\bsafe\b|secure',re.I)
def screen():
    sh('uiautomator','dump','/sdcard/ui_audit.xml'); x=sh('cat','/sdcard/ui_audit.xml'); o=[]
    for n in re.findall(r'<node [^>]*>',x):
        g=lambda k:(re.search(r'\b'+k+r'="([^"]*)"',n) or ['',''])[1]
        t=g('text') or g('content-desc')
        if t and re.search('install|stdsp|security|safecenter',g('package')): o.append((t,list(map(int,re.findall(r'\d+',g('bounds')))),g('enabled')))
    return o
def press(n): b=n[1]; sh('input','tap',str((b[0]+b[2])//2),str((b[1]+b[3])//2))
seen='';tapped=False;end=time.time()+90
while time.time()<end:
    s=screen(); txt=' | '.join(n[0] for n in s)
    if txt and txt!=seen: print('SCREEN:',txt[:500],flush=True); seen=txt
    if s and 'Speaking Books Dev' in txt:
        clean=OK.sub('',txt)
        if BAD.search(clean): print('STOPPED: the check flagged something'); p.terminate(); break
        op=[n for n in s if n[0]=='Open']
        if op and p.poll() is not None: press(op[0]); print('tapped Open'); break
        b=[n for n in s if n[0] in('Install','Update','Continue') and n[2]=='true']
        if b and not tapped and OK.search(txt): press(b[0]); tapped=True; print('tapped',b[0][0],flush=True)
    elif p.poll() is not None and not s: break
    time.sleep(.6)
print('adb:',(p.stdout.read() if p.poll() is not None else 'still waiting').strip()[-200:])
