#!/usr/bin/env python3
"""Serves a folder as a stand-in for the GitHub API, for testing partydrop.

Point PARTYDROP_API_BASE at it. A file at repos/<owner>/<repo>/releases/latest
is sent as JSON, which PowerShell's Invoke-RestMethod needs in order to parse
it; everything else is sent as a plain download.

    python3 tools/fake_github_api.py FOLDER [PORT]

Only listens on 127.0.0.1. Used by the self-update steps of the smoke test.
"""

import functools
import http.server
import sys


class Handler(http.server.SimpleHTTPRequestHandler):
    def guess_type(self, path):
        if str(path).replace("\\", "/").endswith("/releases/latest"):
            return "application/json"
        return "application/octet-stream"

    def log_message(self, format, *args):
        sys.stderr.write("fake-github: " + (format % args) + "\n")


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    port = int(sys.argv[2]) if len(sys.argv) == 3 else 8765
    handler = functools.partial(Handler, directory=sys.argv[1])
    http.server.ThreadingHTTPServer(("127.0.0.1", port), handler).serve_forever()


if __name__ == "__main__":
    main()
