# delay/fail proxy 8001->8000. mode file: "<delay_ms> <ok|fail>"; logs path+time
import http.server,urllib.request,urllib.error,time,socketserver,os
D=os.path.dirname(os.path.abspath(__file__)); L=open(D+'/proxy.log','a',buffering=1)
class H(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def go(s):
        n=int(s.headers.get('Content-Length') or 0); body=s.rfile.read(n) if n else None
        d,m=open(D+'/mode').read().split(); t=time.time(); L.write(f"{t:.2f} {s.command} {s.path}\n")
        time.sleep(int(d)/1000)
        if m=='fail': code,data,ct=503,b'{"detail":"down"}','application/json'
        else:
            h={k:v for k,v in s.headers.items() if k.lower() not in('host','content-length','accept-encoding','connection')}
            try: r=urllib.request.urlopen(urllib.request.Request('http://127.0.0.1:8000'+s.path,body,h,method=s.command),timeout=60)
            except urllib.error.HTTPError as e: r=e
            code,data,ct=r.status,r.read(),r.headers.get('Content-Type','')
        s.send_response(code); s.send_header('Content-Type',ct); s.send_header('Content-Length',str(len(data))); s.end_headers(); s.wfile.write(data)
    do_GET=do_POST=do_PUT=do_DELETE=go
    def log_message(s,*a): pass
class T(socketserver.ThreadingMixIn,http.server.HTTPServer): daemon_threads=True
T(('127.0.0.1',8001),H).serve_forever()
