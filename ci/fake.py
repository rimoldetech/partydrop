# odd GitHub API answers. /repos/<case>/x/releases/latest
import http.server,json,sys,time,hashlib
port=int(sys.argv[1]); B="http://127.0.0.1:%d"%port
exe=b"EXE"*1000
D="sha256:"+hashlib.sha256(exe).hexdigest()
def a(**k):
    d={"name":"copyparty.exe","digest":D,"browser_download_url":B+"/dl/copyparty.exe"}; d.update(k); return {x:y for x,y in d.items() if y!="DEL"}
C={
 "ok":{"tag_name":"v1.2.3","assets":[a(name="copyparty.exe.sig"),a()]},
 "noassets":{"tag_name":"v1.2.3"},
 "nullassets":{"tag_name":"v1.2.3","assets":None},
 "emptyassets":{"tag_name":"v1.2.3","assets":[]},
 "nodigest":{"tag_name":"v1.2.3","assets":[a(digest="DEL")]},
 "nulldigest":{"tag_name":"v1.2.3","assets":[a(digest=None)]},
 "upper":{"tag_name":"v1.2.3","assets":[a(digest="sha256:"+D[7:].upper())]},
 "sha512":{"tag_name":"v1.2.3","assets":[a(digest="sha512:abcd")]},
 "baddigest":{"tag_name":"v1.2.3","assets":[a(digest="sha256:"+"0"*64)]},
 "emptydigest":{"tag_name":"v1.2.3","assets":[a(digest="sha256:")]},
 "nullurl":{"tag_name":"v1.2.3","assets":[a(browser_download_url=None)]},
 "nourl":{"tag_name":"v1.2.3","assets":[a(browser_download_url="DEL")]},
 "nulltag":{"tag_name":None,"assets":[a()]},
 "notag":{"assets":[a()]},
 "case":{"tag_name":"v1.2.3","assets":[a(name="CopyParty.EXE")]},
 "nameless":{"tag_name":"v1.2.3","assets":[{"id":1},a()]},
 "array":[{"tag_name":"v1.2.3","assets":[a()]}],
 "hugetag":{"tag_name":"v99999999999999999999999999999999.1.1","assets":[a()]},
}
class H(http.server.BaseHTTPRequestHandler):
    protocol_version="HTTP/1.1"
    def log_message(self,*a): pass
    def out(self,code,body,ct,n=None,h=()):
        self.send_response(code); self.send_header("Content-Type",ct); self.send_header("Content-Length",str(n or len(body)))
        for k,v in h: self.send_header(k,v)
        self.end_headers(); self.wfile.write(body); self.wfile.flush()
    def do_GET(self):
        p=self.path
        if p.startswith("/hdr"): return self.out(200,json.dumps(dict(self.headers)).encode(),"application/json")
        if p.startswith("/dl/stall"): self.out(200,b"x"*1000,"application/octet-stream",n=5000); time.sleep(100000); return
        if p.startswith("/dl/short"): self.out(200,b"x"*1000,"application/octet-stream",n=5000); self.close_connection=True; return
        if p.startswith("/dl/"): return self.out(200,exe,"application/octet-stream")
        c=p.split("/")[2] if p.startswith("/repos/") else ""
        if c in C: return self.out(200,json.dumps(C[c]).encode(),"application/json; charset=utf-8")
        if c=="html": return self.out(200,b"<html><body>log in to wifi</body></html>","text/html")
        if c=="empty": return self.out(200,b"","application/json",n=0)
        if c=="limit": return self.out(403,b'{"message":"API rate limit exceeded"}',"application/json")
        if c=="redir": return self.out(302,b"","text/plain",h=[("Location",B.replace("127.0.0.1","localhost")+"/hdr")])
        self.out(404,b"{}","application/json")
http.server.ThreadingHTTPServer(("127.0.0.1",port),H).serve_forever()
