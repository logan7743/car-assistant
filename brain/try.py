#!/usr/bin/env python3
"""Ask a running brain a few questions and time the first spoken words. Usage: try.py [port] [question ...]
Set AT="lat,lon" and AREA="Town, ST, zip" to pretend to be somewhere."""
import json, os, sys, time, urllib.request
from pathlib import Path
conf = dict(l.split("=", 1) for l in (Path(__file__).resolve().parent.parent / ".env").read_text().splitlines() if "=" in l and not l.startswith("#"))
port = sys.argv[1] if len(sys.argv) > 1 else "8791"
near = "Shell, 100 Main St, 0.4 mi\nBP, 220 Oak Ave, 1.1 mi"
for q in sys.argv[2:] or ["Hey, how are you?", "Where is the closest gas?", "Yes please.", "Take me back to the car screen."]:
    began, first, got = time.time(), None, []
    request = urllib.request.Request(f"http://127.0.0.1:{port}/ask", json.dumps({"text": q, "nearby": near if "gas" in q else "",
                                                 "location": os.environ.get("AT", ""), "area": os.environ.get("AREA", "")}).encode(),
                                     {"Authorization": "Bearer " + conf["BRAIN_TOKEN"].strip()})
    for line in urllib.request.urlopen(request, timeout=60):
        e = json.loads(line)
        if e["t"] == "say" and first is None: first = time.time() - began
        got.append(e["t"] + ": " + e["v"] + ("" if e.get("audio") or e["t"] != "say" else " (no Azure voice)"))
    print(f"{q}\n   first words {first or 0:.1f}s, done {time.time() - began:.1f}s | " + " | ".join(got), flush=True)
