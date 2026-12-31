#!/usr/bin/env python3
"""Talk to a running brain by typing, on the phone or on any computer, and time the first words.
Usage: try.py [--humor pg|pg13|r] [--quiet] [port] [question ...]      without a question it keeps asking; an empty line ends it
Set AT="lat,lon" and AREA="Town, ST, zip" to pretend to be somewhere."""
import base64, json, os, shutil, subprocess, sys, tempfile, time, urllib.error, urllib.request
from pathlib import Path
args = sys.argv[1:]
if "-h" in args or "--help" in args: sys.exit(__doc__)
humor = args.pop(args.index("--humor") + 1) if "--humor" in args[:-1] else ""
quiet = "--quiet" in args
args = [a for a in args if a not in ("--humor", "--quiet")]
port = args.pop(0) if args and args[0].isdigit() else "8791"
conf = dict(l.split("=", 1) for l in (Path(__file__).resolve().parent.parent / ".env").read_text().splitlines() if "=" in l and not l.startswith("#"))
player = None if quiet else shutil.which("afplay") or shutil.which("mpg123")
near = "Shell, 100 Main St, 0.4 mi\nBP, 220 Oak Ave, 1.1 mi"

def post(path, body):
    return urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{port}{path}", json.dumps(body).encode(), {"Authorization": "Bearer " + conf["BRAIN_TOKEN"].strip()}), timeout=100)

def say(sound):
    if player and sound:
        with tempfile.NamedTemporaryFile(suffix=".mp3") as f:
            f.write(base64.b64decode(sound)); f.flush()
            subprocess.run([player, f.name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def ask(q):
    began = time.time()
    for line in post("/ask", {"text": q, "nearby": near if "gas" in q else "", "location": os.environ.get("AT", ""), "area": os.environ.get("AREA", "")}):
        e = json.loads(line)
        if e["t"] != "done": print(f"  {time.time() - began:4.1f}s  {e['v'] if e['t'] in ('say', 'wait', 'start') else e['t'] + ': ' + e['v']}", flush=True)
        say(e.get("audio"))

try:
    if humor: print("humor:", json.load(post("/settings", {"humor": humor}))["humor"])
    for q in args: print(q); ask(q)
    while not args and (q := input("\nHey Claude, ").strip()): ask(q)
except (EOFError, KeyboardInterrupt): pass
except urllib.error.HTTPError as error: sys.exit(f"The brain refused ({error.code}). Is BRAIN_TOKEN the same in both places?")
except OSError: sys.exit("No answer. Start the brain first: python3 brain/brain.py")
