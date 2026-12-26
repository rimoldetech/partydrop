import hashlib,base64,json,urllib.request,sys
base,name,data,replace=sys.argv[1],sys.argv[2],sys.argv[3].encode(),sys.argv[4]
import os
cred=base64.b64encode(os.environ["CRED"].encode()).decode()
def req(url,body,hd):
    r=urllib.request.Request(url,body,dict(hd,Authorization="Basic "+cred),method="POST")
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(r) as f: return f.status,f.read().decode()
    except urllib.error.HTTPError as e: return e.code,e.read().decode()[:300]
h=base64.urlsafe_b64encode(hashlib.sha512(data).digest()[:33]).decode()
b={"name":name,"size":len(data),"lmod":1700000000,"life":0,"hash":[h]}
if replace!="no": b["replace"]=replace
s,t=req(base,json.dumps(b).encode(),{"Content-Type":"text/plain"})
print("handshake",s,t[:400])
if s==200:
    j=json.loads(t)
    s,t=req(base,data,{"X-Up2k-Hash":h,"X-Up2k-Wark":j["wark"],"Content-Type":"application/octet-stream"})
    print("chunk",s,t[:200])
    print("final",req(base,json.dumps(b).encode(),{"Content-Type":"text/plain"})[0])
