#!/usr/bin/env python3
"""Calls and texts through the main phone, from the command line. Claude uses this in the car.

phone.py find <name>                     that person's numbers, from the main phone's contacts; also finds names that sound alike
phone.py sync                            fetch the contacts again
phone.py messages [inbox|sent] [count]   newest first, long ones cut short
phone.py read <handle>                   one whole message
phone.py draft-text <number> <message>   prepares a text; read it back to the driver
phone.py draft-call <number>             prepares a call; say who you are about to call
phone.py siri "Play Jazz on Spotify"     says it to Siri on the main phone: play, open, search or show something
phone.py draft-siri "..."                the same for anything that reaches another person
phone.py confirm                         sends the text or places the call. Works only after the driver has answered yes
phone.py wechat                          WeChat messages that arrived since the phone connected
phone.py cancel | status | answer | hangup | swap
"""
import json, os, sys, urllib.request
from pathlib import Path

CONF = dict(l.split("=", 1) for l in (Path(__file__).resolve().parent.parent / ".env").read_text().splitlines() if "=" in l and not l.startswith("#"))
do, args = (sys.argv[1] if len(sys.argv) > 1 else ""), sys.argv[2:]
if not do or do.startswith("-"):
    sys.exit(__doc__)
request = urllib.request.Request("http://127.0.0.1:%s/phone" % os.environ.get("BRAIN_PORT", "8791"), json.dumps({"do": do, "args": args}).encode(),
                                 {"Authorization": "Bearer " + CONF["BRAIN_TOKEN"].strip()})
with urllib.request.urlopen(request, timeout=60) as r:
    print(json.dumps(json.load(r), ensure_ascii=False, indent=1))
