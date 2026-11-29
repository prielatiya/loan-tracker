"""Put the sha256 of index.html's inline <script> into its Content-Security-Policy.

Usage: python3 tools/csp_hash.py [path/to/index.html]   (default: index.html)
Run after editing the inline script. The deploy workflow also runs it, so the live site
always has a matching hash. Exits 1 if there is not exactly one inline script.
"""
import base64
import hashlib
import re
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "index.html"
html = open(path, encoding="utf-8").read()

inline = re.findall(r"<script>(.*?)</script>", html, flags=re.S)
if len(inline) != 1:
    sys.exit(f"expected exactly one inline <script>, found {len(inline)}")

digest = base64.b64encode(hashlib.sha256(inline[0].encode("utf-8")).digest()).decode()
new_html, n = re.subn(r"'sha256-[^']*'", f"'sha256-{digest}'", html, count=1)
if n != 1:
    sys.exit("no 'sha256-...' source found in the CSP meta tag")

if new_html != html:
    open(path, "w", encoding="utf-8").write(new_html)
    print(f"updated CSP hash: sha256-{digest}")
else:
    print("CSP hash already up to date")
