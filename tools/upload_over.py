"""Uploads text to copyparty the way its web page does, over an existing file.

usage: upload_over.py URL USER:PASS NAME TEXT

Asks copyparty to replace NAME in the folder at URL. For the smoke test, which
checks that partydrop's own files can't be replaced like that. Exit code 0 when
copyparty took the upload, 1 when it refused.
"""

import base64
import hashlib
import json
import sys
import urllib.error
import urllib.request


def post(url, login, body, headers):
    auth = base64.b64encode(login.encode()).decode()
    req = urllib.request.Request(url, body, {"Authorization": "Basic " + auth, **headers})
    try:
        with urllib.request.urlopen(req, timeout=30) as res:
            return res.status, res.read()
    except urllib.error.HTTPError as err:
        return err.code, err.read()


def main():
    url, login, name, text = sys.argv[1:]
    data = text.encode()
    # copyparty names a chunk by the first 33 bytes of its SHA-512.
    chunk = base64.urlsafe_b64encode(hashlib.sha512(data).digest()[:33]).decode()
    plan = {"name": name, "size": len(data), "lmod": 1700000000, "life": 0, "hash": [chunk], "replace": True}
    plan = json.dumps(plan).encode()
    status, answer = post(url, login, plan, {"Content-Type": "text/plain"})
    if status == 200:
        headers = {
            "Content-Type": "application/octet-stream",
            "X-Up2k-Hash": chunk,
            "X-Up2k-Wark": json.loads(answer)["wark"],
        }
        status, answer = post(url, login, data, headers)
    if status == 200:
        status, answer = post(url, login, plan, {"Content-Type": "text/plain"})
    print(name, status)
    return 0 if status == 200 else 1


sys.exit(main())
