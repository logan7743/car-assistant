#!/usr/bin/env python3
"""Voice brain. Keeps one Claude Code process warm, streams its answer sentence by sentence with speech.

POST /ask {"text", "location", "area", "nearby", "reply"} -> one JSON object per line:
  {"t":"status"|"say"|"navigate"|"home"|"end"|"mute"|"unmute"|"ignore"|"wait"|"replaced"|"calling"|"error"|"done", "v":..., "audio": base64 mp3 or null}
"""
import base64
import hmac
import json
import math
import os
import queue
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from functools import lru_cache
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

env_file = Path(__file__).resolve().parent.parent / ".env"
CONF = dict(l.split("=", 1) for l in env_file.read_text().splitlines() if "=" in l and not l.startswith("#"))
TOKEN = CONF["BRAIN_TOKEN"].strip()
if len(TOKEN) < 24:
    raise SystemExit("Set BRAIN_TOKEN in .env to a long random string")
MODEL = os.environ.get("BRAIN_MODEL") or CONF.get("BRAIN_MODEL", "").strip() or "haiku"
HOST = CONF.get("BRAIN_HOST", "").strip() or "0.0.0.0"
BTMUSIC = "/var/jb/usr/bin/btmusic"
BTPHONE = "/var/jb/usr/bin/btphone"
BTNOTES = "/var/jb/usr/bin/btnotes"
LOUD = "/var/jb/usr/bin/loud"
PORT = int(os.environ.get("BRAIN_PORT", 8791))
PHONE_CLAUDE = CONF.get("PHONE_CLAUDE", "").strip()   # folder with node, compat.cjs and cli.js when this runs on the iPhone
IDLE_RESET = 1800   # a new drive starts a new conversation

TOOLS = "WebSearch,WebFetch" + (",Bash,Read,Write,Edit" if PHONE_CLAUDE else "")
# What Claude is told lives in driving/SKILL.md, so it can be read and changed without touching code.
# On the phone it also gets a shell, as the phone's normal user. On a computer it only gets the web, and the part about the phone is left out.
SKILL = (Path(__file__).resolve().parent / "driving" / "SKILL.md").read_text().split("---", 2)[2]
SYSTEM = (SKILL if PHONE_CLAUDE else SKILL.split("<!-- phone only -->")[0]).replace("<!-- phone only -->\n", "").strip()
# The version that runs on the iPhone is older and has no --restricted.
RUN = ([f"{PHONE_CLAUDE}/node", "-r", f"{PHONE_CLAUDE}/compat.cjs", f"{PHONE_CLAUDE}/cli.js"] if PHONE_CLAUDE
       else ["claude", "--restricted"])
CMD = [*RUN, "-p", "--model", MODEL, "--effort", "low", "--strict-mcp-config",
       "--tools", TOOLS, "--allowedTools", TOOLS, "--disable-slash-commands",
       "--no-session-persistence", "--system-prompt", SYSTEM, "--input-format", "stream-json",
       "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
ENV = {**os.environ, "MAX_THINKING_TOKENS": "0"}   # thinking adds seconds of silence before the first word
if PHONE_CLAUDE:
    os.makedirs(f"{PHONE_CLAUDE}/tmp", exist_ok=True)
    zone = os.path.realpath("/var/db/timezone/localtime")   # follow the phone's time zone on trips
    if "zoneinfo/" in zone:
        ENV["TZ"] = zone.split("zoneinfo/")[1]
    ENV.update(HOME=PHONE_CLAUDE, SHELL="/var/jb/bin/bash", TMPDIR=f"{PHONE_CLAUDE}/tmp", CLAUDE_CODE_TMPDIR=f"{PHONE_CLAUDE}/tmp", DISABLE_AUTOUPDATER="1", CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1",
               CLAUDE_CODE_OAUTH_TOKEN=CONF["CLAUDE_CODE_OAUTH_TOKEN"].strip())


class Replaced(Exception):
    """A newer question took over."""


class Claude:
    def __init__(self):
        self.lock, self.proc, self.used, self.dropped = threading.Lock(), None, 0.0, False
        self.workdir = str(env_file.parent / "work") if PHONE_CLAUDE else tempfile.mkdtemp(prefix="car-brain-")
        os.makedirs(self.workdir, exist_ok=True)

    def warm(self):
        if self.proc and (self.proc.poll() is not None or time.time() - self.used > IDLE_RESET):
            self.stop()
        if not self.proc:
            self.proc = subprocess.Popen(CMD, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.DEVNULL, text=True, cwd=self.workdir, env=ENV)
            self.used = time.time()

    def stop(self):
        proc, self.proc = self.proc, None
        if proc:
            proc.kill()
            proc.wait()

    def interrupt(self):
        """Stop the current answer but keep the conversation. The process is only killed if it doesn't listen."""
        proc, self.dropped = self.proc, True
        try:
            proc.stdin.write(json.dumps({"type": "control_request", "request_id": str(time.time()), "request": {"subtype": "interrupt"}}) + "\n")
            proc.stdin.flush()
        except (OSError, ValueError, AttributeError):
            pass

    def ask(self, prompt):
        """Yield ("text", chunk) and ("search", "") events for one question."""
        self.warm()
        proc, finished, self.dropped = self.proc, False, False
        watchdog = threading.Timer(240, proc.kill)
        watchdog.start()
        try:
            proc.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": prompt}}) + "\n")
            proc.stdin.flush()
            for line in proc.stdout:
                event = json.loads(line)
                if event["type"] == "stream_event":
                    inner = event["event"]
                    if inner.get("delta", {}).get("type") == "text_delta":
                        yield "text", inner["delta"]["text"]
                    elif inner.get("content_block", {}).get("type") == "tool_use":
                        yield "search", inner["content_block"].get("name", "")
                elif event["type"] == "result":
                    if self.dropped:
                        finished, self.used = True, time.time()
                        raise Replaced
                    if event.get("is_error"):
                        raise RuntimeError(str(event.get("result"))[:200])
                    finished, self.used = True, time.time()
                    return
            raise RuntimeError("Claude stopped early")
        finally:
            watchdog.cancel()
            if not finished and self.proc is proc:
                self.stop()


@lru_cache(maxsize=64)
def speech(text):
    """Azure neural speech as MP3 bytes."""
    voice = CONF.get("AZURE_SPEECH_VOICE", "").strip() or "en-US-AvaMultilingualNeural"
    ssml = (f'<speak version="1.0" xml:lang="en-US"><voice name={quoteattr(voice)}>'
            f'<prosody rate="+6%">{escape(text[:1000])}</prosody></voice></speak>')
    request = urllib.request.Request(
        f"https://{CONF['AZURE_SPEECH_REGION'].strip()}.tts.speech.microsoft.com/cognitiveservices/v1",
        data=ssml.encode(), headers={
            "Ocp-Apim-Subscription-Key": CONF["AZURE_SPEECH_KEY"].strip(), "Content-Type": "application/ssml+xml",
            "X-Microsoft-OutputFormat": "audio-24khz-48kbitrate-mono-mp3", "User-Agent": "car-assistant"})
    with urllib.request.urlopen(request, timeout=8) as answer:
        return answer.read()


def spoken(text):
    """A say event. The phone falls back to its own voice when audio is null."""
    try:
        audio = base64.b64encode(speech(text)).decode() if CONF.get("AZURE_SPEECH_KEY", "").strip() else None
    except (OSError, KeyError) as error:
        print("voice error:", type(error).__name__, getattr(error, "code", ""), flush=True)
        audio = None
    return {"t": "say", "v": text, "audio": audio}


ACTION = re.compile(r"\[\[\s*(navigate|home|end|mute|unmute|ignore)\b:?\s*(.*?)\s*\]\]\s*", re.I | re.S)
WAITING = ("Still working on it.", "This one is taking a little longer.")
LOST = "Sorry, I couldn't find that on the map."
SENTENCE = re.compile(r"(.{24,}?[.!?][\"')]*)\s+", re.S)


QUICK = [   # plain commands are done at once, without asking Claude
    (r"(hang up|end (the |this )?call|decline( it| the call)?|reject( it| the call)?|ignore the call)", lambda: phone.run("hangup"), "Call ended."),
    (r"(answer|pick up|answer (it|the (call|phone)))", lambda: phone.run("answer"), ""),
    (r"(switch|swap)( the)?( calls?)?", lambda: phone.run("swap"), ""),
    (r"(pause|stop)( (it|this|the))?( (music|song|podcast|book|video))?", lambda: music.do("pause"), ""),
    (r"(resume|unpause|play|keep playing)( (it|the|my))?( (music|podcast|book))?", lambda: music.do("play"), ""),
    (r"(next|skip)( (it|this|the|to the))?( next)?( (one|song|track))?", lambda: music.do("next"), ""),
    (r"(play )?(the )?(previous|last|go back a|go back one) (song|track)", lambda: music.do("previous"), ""),
    (r"(turn (it|the music|the volume) up|turn up the (music|volume)|louder|volume up)", lambda: music.do("volume_up"), ""),
    (r"(turn (it|the music|the volume) down|turn down the (music|volume)|quieter|volume down)", lambda: music.do("volume_down"), ""),
]


APPS = r"(spotify|youtube music|youtube|audible|apple music|apple podcasts|podcasts)"
POLITE = r"^(hey |ok |okay |so |um |uh |please |can you |could you |would you |will you |go ahead and |i want to |i want you to |let's )+"


OFFLINE = "I'm offline. Your phone isn't connected, so check that it's close by with Bluetooth and Personal Hotspot on."


def online():
    """Whether there is any way out to the internet. Nothing is sent, so it takes no time."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("1.1.1.1", 443))
            return True
        except OSError:
            return False


def for_siri(words):
    """"play X on Spotify" and the like, as words for Siri on the main phone. None when Claude should think about it."""
    said = re.sub(r"[.!?,]+(\s|$)", r"\1", words).strip()
    said = re.sub(r"( for me| please| now| real quick)+$", "", re.sub(POLITE, "", said, flags=re.I), flags=re.I)
    if re.fullmatch(r"(play|start|open|put on|turn on)( up)? (my |the )?(spotify )?(ai )?(dj|d\.?j\.?|deejay)( x)?( (on|in|from) (my )?spotify)?", said, re.I):
        return "Play my DJ on Spotify"
    if re.fullmatch(r"(play|resume|continue|start) (my |the )?(audio ?)?book( (on|in|from) (my )?audible)?", said, re.I):
        return "Play my book in Audible"
    if re.fullmatch(rf"open (up )?(my )?{APPS}", said, re.I):
        return "Open " + re.sub(r"^open (up )?(my )?", "", said, flags=re.I)
    hit = re.fullmatch(rf"(search|look)( up)? (on )?{APPS} for (.+)", said, re.I)
    if hit:
        return f"Search {hit[5]} on {hit[4]}"
    hit = re.fullmatch(rf"(play|put on|shuffle|search up|search for|search|look up|find me|find|pull up) (.+?) (on|in|from) (my )?{APPS}", said, re.I)
    if hit and not re.search(r"\b(and|then)\b.*\b(call|text|send|tell|navigate|take)\b", hit[2], re.I):
        verb = "Search" if re.match(r"search|look|find|pull", hit[1], re.I) else "Shuffle" if hit[1].lower() == "shuffle" else "Play"
        return f"{verb} {hit[2]} on {hit[5]}"
    hit = re.fullmatch(r"(play|put on|shuffle) (?:me )?(?:some )?(.+)", said, re.I)   # no app named: music
    if hit and len(hit[2].split()) < 9 and not re.search(r"\b(podcasts?|audio ?books?|game|video|quiz|trivia|radio|news|something|anything|that|it|this|music|again|back|next|previous|last|message|voicemail|and (call|text|send|tell|navigate|take))\b", hit[2], re.I):
        return f"{'Shuffle' if hit[1].lower() == 'shuffle' else 'Play'} {hit[2]} on Spotify"
    return None


def spotify(wish):
    """Play it straight through Spotify's own remote control, when the account is connected. None means: ask Siri instead."""
    hit = re.fullmatch(r"(?:Play|Shuffle) (.+) on spotify", wish, re.I)
    if not hit:
        return None
    if not (env_file.parent / "spotify.json").exists():   # Siri takes "my DJ" for the name of a song
        return {"problem": "Siri can't start Spotify's DJ. Tap DJ on your phone, and I can control it from there"} if hit[1] == "my DJ" else None
    ask = ["dj"] if hit[1] == "my DJ" else ["any", hit[1]]
    try:
        done = subprocess.run([sys.executable, str(Path(__file__).with_name("music.py")), *ask], capture_output=True, text=True, timeout=25)
    except (OSError, subprocess.TimeoutExpired):
        return {"problem": "Spotify didn't answer"}
    print("spotify:", (done.stdout or done.stderr).strip()[-160:], flush=True)
    if done.returncode == 0:
        return {"now": {"state": "playing"}}
    why = done.stderr.strip().splitlines()[-1] if done.stderr.strip() else ""
    return {"problem": why.rstrip(".")} if why.startswith(("Spotify", "Nothing")) else {"problem": "Spotify didn't answer"}


def quick(words):
    """The spoken answer for a plain command, or None when Claude should handle it."""
    said = re.sub(r"[^a-z ]", "", words.lower()).strip()
    said = re.sub(r"^(please|can you|could you) | (please|now)$", "", said).strip()
    for pattern, act, answer in QUICK:
        if re.fullmatch(pattern, said):
            result = act()
            return result["problem"][0].upper() + result["problem"][1:] + "." if result.get("problem") else answer
    return None


def events(prompt):
    """Turn Claude's text stream into ordered events. Values may be futures so speech is made ahead of time."""
    buffer, searched, said, acted, note = "", False, False, False, ""
    for kind, chunk in claude.ask(prompt):
        if kind == "search":
            if chunk.startswith("Web") and not searched and not said:   # quick jobs on the phone need no filler
                yield {"t": "status", "v": "searching"}
                yield pool.submit(spoken, "Let me check.")
                searched = True
            note, buffer = buffer.strip() or note, ""   # hold back working notes like "let me check that page"
            continue
        buffer += chunk
        while (hit := ACTION.search(buffer)):
            acted = True
            # A failed search is reported on the phone, so send the apology in the same voice.
            sorry = pool.submit(spoken, LOST).result()["audio"] if hit.group(1).lower() == "navigate" else None
            yield {"t": hit.group(1).lower(), "v": hit.group(2), "audio": sorry}
            buffer = buffer[:hit.start()] + buffer[hit.end():]
        if "[[" in buffer or buffer.endswith("["):
            continue
        while (hit := SENTENCE.match(buffer)):
            said = True
            yield pool.submit(spoken, hit.group(1).strip())
            buffer = buffer[hit.end():]
    if buffer.strip():
        yield pool.submit(spoken, buffer.strip())
    elif not said and not acted:   # sometimes the answer comes before the last command and nothing after it
        yield pool.submit(spoken, note or "Done.")


GAS = re.compile(r"\b(gas|fuel|diesel|petrol|fill up)\b", re.I)


@lru_cache(maxsize=8)
def _pumps(lat, lon, fuel, _slot):
    body = {"includedTypes": ["gas_station"], "maxResultCount": 20, "rankPreference": "DISTANCE",
            "locationRestriction": {"circle": {"center": {"latitude": lat, "longitude": lon}, "radius": 12000}}}
    request = urllib.request.Request("https://places.googleapis.com/v1/places:searchNearby", json.dumps(body).encode(), {
        "Content-Type": "application/json", "X-Goog-Api-Key": CONF["GOOGLE_PLACES_KEY"].strip(),
        "X-Goog-FieldMask": "places.displayName,places.shortFormattedAddress,places.location,places.fuelOptions"})
    with urllib.request.urlopen(request, timeout=6) as answer:
        found = json.load(answer).get("places", [])
    rows = []
    for place in found:
        for price in place.get("fuelOptions", {}).get("fuelPrices", []):
            if price.get("type") != fuel or "price" not in price:
                continue
            dollars = int(price["price"].get("units", 0)) + price["price"].get("nanos", 0) / 1e9
            north = (place["location"]["latitude"] - lat) * 69
            east = (place["location"]["longitude"] - lon) * 69 * math.cos(math.radians(lat))
            seen = datetime.strptime(price["updateTime"][:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)
            hours = (datetime.now(timezone.utc) - seen).total_seconds() / 3600
            rows.append((dollars, f"${dollars:.2f}, {place['displayName']['text']}, {place.get('shortFormattedAddress', '')}, "
                                  f"{math.hypot(north, east):.1f} miles, price seen {hours:.0f} hours ago"))
    return "\n".join(text for _, text in sorted(rows)[:8])


def pump_prices(text, location):
    """Live prices from Google Places, cheapest first. Empty without a key, so Claude researches instead."""
    if not (CONF.get("GOOGLE_PLACES_KEY", "").strip() and location and GAS.search(text)):
        return ""
    try:
        lat, lon = (round(float(part), 3) for part in str(location).split(","))
        fuel = "DIESEL" if "diesel" in text.lower() else "PREMIUM" if "premium" in text.lower() else "REGULAR_UNLEADED"
        return _pumps(lat, lon, fuel, int(time.time() // 900))   # reuse for 15 minutes: lookups are limited
    except (OSError, ValueError, KeyError) as error:
        print("gas price error:", type(error).__name__, getattr(error, "code", ""), flush=True)
        return ""


class Board:
    """What the screen shows about the main phone. The app asks with the version it has and is answered when something changes."""
    def __init__(self):
        self.version, self.news = 1, threading.Condition()

    def bump(self):
        with self.news:
            self.version += 1
            self.news.notify_all()

    def wait(self, seen, seconds=25):
        with self.news:
            self.news.wait_for(lambda: self.version != seen, seconds)
            version = self.version
        call = dict(phone.call)
        if call.get("since"):
            call["seconds"] = int(time.time() - call.pop("since"))
        return {"version": version, "music": music.shown(), "call": call, "texts": phone.texts, "names": phone.names(), "linked": phone.linked}


class Music:
    """What the main phone is playing, kept current by tools/btmusic, plus a listening history for every app."""
    def __init__(self):
        self.now, self.proc, self.last, self.changed = {}, None, None, threading.Event()
        self.hushed = False   # paused only while someone talks to Claude
        self.log = env_file.parent / "work" / "listening.jsonl"
        if PHONE_CLAUDE and os.path.exists(BTMUSIC):
            threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while True:
            try:
                self.proc = subprocess.Popen([BTMUSIC, "watch"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
                for line in self.proc.stdout:
                    self.now = {**json.loads(line), "seen": time.time()}
                    self.changed.set()
                    board.bump()
                    self.remember()
            except (OSError, ValueError) as error:
                print("music link:", type(error).__name__, flush=True)
            self.now = {}
            board.bump()
            time.sleep(10)

    def remember(self):
        n = self.now
        key = (n.get("app"), n.get("title"), n.get("artist"))
        if n.get("state") != "playing" or not n.get("title") or key == self.last:
            return
        self.last = key
        with open(self.log, "a") as f:
            f.write(json.dumps({"at": int(time.time()), "app": key[0], "title": key[1], "artist": key[2]}, ensure_ascii=False) + "\n")

    def press(self, what):
        self.changed.clear()
        self.proc.stdin.write(what + "\n")
        self.proc.stdin.flush()

    def shown(self):
        return {**self.now, "state": "playing"} if self.hushed and self.now else self.now

    def hush(self, on):
        """Pause while the driver and Claude talk, and carry on afterwards. Any music command in between wins."""
        try:
            if on and self.now.get("state") == "playing" and "pause" in self.now.get("accepts", []):
                self.hushed = True
                self.press("pause")
            elif not on and self.hushed:
                self.hushed = False
                if self.now.get("state") != "playing":
                    self.press("play")
        except (OSError, ValueError, AttributeError):
            self.hushed = False
        return {}

    def do(self, what):
        if what in ("hush", "unhush"):
            return self.hush(what == "hush")
        if what == "status":
            return self.shown() or {"problem": "the main phone's music link isn't connected"}
        if self.hushed and what in ("play", "pause"):   # "pause" is already done, and "play" happens when the talking stops
            self.hushed = what == "play"
            board.bump()
            return self.shown()
        if what != "status":
            if not self.proc or self.proc.poll() is not None or not self.now.get("connected"):
                return {"problem": "the main phone's music link isn't connected"}
            # "play" is worth sending even when it isn't offered: like a car's play button, it can wake the last music app.
            if what != "play" and what not in self.now.get("accepts", []):
                return {**self.now, "problem": f"nothing on the main phone accepts {what} right now; open a music app there first"}
            self.press(what)
            self.changed.wait(2)
            time.sleep(0.4)
            if what == "play":   # the first press may only wake the app; press again once it says it's ready
                until, pressed = time.time() + 10, 1
                while self.now.get("state") != "playing" and time.time() < until:
                    if "play" in self.now.get("accepts", []) and pressed < 4:
                        self.press(what)
                        pressed += 1
                        time.sleep(1)
                    time.sleep(0.25)
                if self.now.get("state") != "playing":
                    return {**self.now, "problem": "the main phone didn't start playing; open a music app there once"}
        return self.now or {"problem": "the main phone's music link isn't connected"}


class Phone:
    """Calls and texts through the main phone. A draft goes out only after the driver has spoken again and said yes."""
    YES = re.compile(r"\b(yes|yeah|yep|yup|sure|ok|okay|send|call|do it|go ahead|please do|correct|sounds good)\b", re.I)
    NO = re.compile(r"\b(no|nope|don't|do not|cancel|stop|wait|change|not)\b", re.I)

    def __init__(self):
        self.turn, self.words, self.draft, self.did, self.dialed = 0, "", None, "", False
        self.call, self.texts, self.linked, self.since = {"state": "no call"}, [], False, {}
        self.proc, self.waiting, self.count, self.lock = None, {}, 0, threading.Lock()
        if PHONE_CLAUDE and os.path.exists(BTPHONE):
            threading.Thread(target=self.stay, daemon=True).start()
            threading.Thread(target=self.watch_texts, daemon=True).start()
        self.wechat = []   # messages from WeChat's notifications, kept in memory only
        if PHONE_CLAUDE and os.path.exists(BTNOTES):
            threading.Thread(target=self.watch_wechat, daemon=True).start()

    def heard(self, words):
        self.turn, self.words, self.dialed = self.turn + 1, words, False

    def yes(self):
        """A plain yes to a draft acts at once, without asking Claude. Returns what to say, or None when Claude should handle it."""
        d = self.draft
        if not d or len(self.words.split()) > 5 or not self.YES.search(self.words) or self.NO.search(self.words):
            return None
        result = self.do("confirm", [])
        if result.get("problem"):
            return result["problem"][0].upper() + result["problem"][1:] + "."
        what = {"call": "called", "text": "texted", "siri": "asked Siri on the main phone:"}[d["kind"]]
        self.did = f"{what} {d.get('number', '')} {d.get('message', '')}".strip()
        return {"call": "", "text": "Sent.", "siri": "I asked your phone."}[d["kind"]]

    def stay(self):
        """Keep the hands-free link to the main phone, and start it again whenever it drops."""
        while True:
            began = time.time()
            try:
                self.proc = subprocess.Popen([BTPHONE, "serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
                for line in self.proc.stdout:
                    self.got(json.loads(line))
                code = self.proc.wait()
                if code:
                    print("phone link stopped with code", code, flush=True)
            except (OSError, ValueError) as error:
                print("phone link:", type(error).__name__, flush=True)
                if self.proc:
                    self.proc.kill()
                    self.proc.wait()
            self.linked, self.call = False, {"state": "no call"}
            for box in list(self.waiting.values()):
                box.put({"problem": "the link to the main phone dropped; try again"})
            board.bump()
            time.sleep(3 if time.time() - began > 60 else 12)

    def got(self, d):
        kind = d.pop("event", None)
        if kind == "link":
            self.linked = bool(d.get("connected"))
            print("phone link:", d.get("problem") or ("connected" if self.linked else "closed"), flush=True)
        elif kind == "call":
            if d["state"] == "no call":
                self.since = {}
            elif d["state"] in ("in a call", "on hold"):   # each call keeps its own clock while two are open
                d["since"] = self.since.setdefault(d.get("number", ""), time.time())
            if not d.get("name") or d["name"] == d.get("number"):
                d["name"] = self.person(d.get("number", ""))
            self.call = d
        else:
            box = self.waiting.get(d.pop("id", None))
            if box:
                box.put(d)
            return
        board.bump()

    @staticmethod
    def person(number):
        """The name saved for a number in people.md, which holds lines like "Sam: 555 010 0199"."""
        digits = re.sub(r"\D", "", number)[-10:]
        try:
            for line in (env_file.parent / "work" / "people.md").read_text().splitlines():
                if len(digits) >= 7 and digits in re.sub(r"\D", "", line):
                    return re.split(r"[:|(\d+]", line.strip("-* |"))[0].strip()
        except OSError:
            pass
        return ""

    def watch_texts(self):
        """Notice new texts. Only who sent it is shown; the words are read when the driver asks."""
        known = None
        while True:
            time.sleep(15)
            if not self.linked:
                continue
            found = self.run("messages", "inbox", "5").get("messages")
            if found is None:
                continue
            fresh = [m for m in found if known is not None and m.get("handle") not in known and m.get("read") != "yes"]
            known = (known or set()) | {m.get("handle") for m in found}
            for m in reversed(fresh):
                self.arrived(m.get("handle", ""), m.get("from") or self.person(m.get("from_number", "")) or m.get("from_number", "someone"))

    def watch_wechat(self):
        while True:
            try:
                proc = subprocess.Popen([BTNOTES, "com.tencent.xin"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
                for line in proc.stdout:
                    self.noted(json.loads(line))
                proc.wait()
            except (OSError, ValueError) as error:
                print("notifications:", type(error).__name__, flush=True)
            time.sleep(15)

    def noted(self, d):
        if "app" not in d:
            return print("notifications:", ", ".join(d), flush=True)
        who = d.get("title") or "someone"
        self.wechat = ([{"from": who, "text": d.get("message", ""), "at": time.strftime("%I:%M %p")}] + self.wechat)[:10]
        self.arrived(f"wechat {time.time()}", who, "WeChat")

    def arrived(self, handle, who, app=None):
        self.texts = (self.texts + [{"handle": handle, "from": who, "app": app}])[-10:]
        board.bump()

    @staticmethod
    def names():
        """Names for the speech recogniser, from people.md."""
        try:
            lines = (env_file.parent / "work" / "people.md").read_text().splitlines()
        except OSError:
            return []
        found = [re.split(r"[:|(\d+,]", line.strip("-* |"))[0].strip() for line in lines if not line.startswith("#")]
        return [n for n in found if 1 < len(n) < 40][:50]

    def siri(self, words):
        """Say something to Siri on the main phone: start it over Bluetooth, then speak from this phone's speaker."""
        words = " ".join(words.split())[:300]
        if not words or not os.path.exists(LOUD):
            return {"problem": "there is nothing to say" if not words else "Siri only works from the car phone"}
        if self.call["state"] != "no call":
            return {"problem": "Siri can't be used during a phone call; try again afterwards"}
        try:
            with tempfile.NamedTemporaryFile(suffix=".mp3") as sound:
                sound.write(speech(words))
                sound.flush()
                began = self.run("siri")
                if began.get("problem"):
                    return began
                time.sleep(1.3)   # Siri needs a moment before it hears anything
                music.hushed = False
                subprocess.run([LOUD, sound.name], timeout=30, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (OSError, KeyError, subprocess.TimeoutExpired):
            return {"problem": "the voice for speaking to Siri isn't available"}
        before = (music.now.get("app"), music.now.get("title"))
        until = time.time() + (7 if words.lower().startswith("play") else 2)
        while time.time() < until and not (music.now.get("state") == "playing" and (music.now.get("app"), music.now.get("title")) != before):
            time.sleep(0.3)
        time.sleep(0.5)
        return {"asked_siri": words, "now": {k: music.now.get(k) for k in ("app", "title", "artist", "state")}}

    def run(self, *args, text=None):
        if not self.linked:
            return {"problem": "the main phone isn't connected for calls and texts right now" if PHONE_CLAUDE else "calls and texts only work on the car phone"}
        with self.lock:
            self.count += 1
            mine, box = self.count, queue.Queue()
            self.waiting[mine] = box
            try:
                self.proc.stdin.write(json.dumps({"id": mine, "do": args[0], "args": list(args[1:]), "text": text or ""}) + "\n")
                self.proc.stdin.flush()
            except (OSError, ValueError):
                self.waiting.pop(mine)
                return {"problem": "the main phone didn't answer"}
        try:
            return box.get(timeout=30)
        except queue.Empty:
            self.proc.kill()   # stuck; stay() starts a new link
            return {"problem": "the main phone didn't answer"}
        finally:
            self.waiting.pop(mine, None)

    def do(self, what, args):
        if what in ("status", "answer", "hangup", "swap", "messages", "read"):
            return self.run(what, *args[:2])
        if what == "siri":   # harmless requests only; anything that reaches another person needs a draft and a yes
            words = " ".join(args).strip()
            if not re.match(r"(play|open|search|find|show|shuffle|resume|pause)\b", words, re.I) or re.search(r"\b(call|send|message|text|pay|buy|order|post|delete|email)\b", words, re.I):
                return {"problem": "use draft-siri for that, and confirm after the driver says yes"}
            return self.siri(words)
        if what == "draft-siri" and args:
            self.draft = {"kind": "siri", "message": " ".join(args).strip(), "turn": self.turn, "at": time.time()}
            return {"draft": {"to_siri": self.draft["message"]}, "next": "say who it is for and the message, ask, and stop"}
        if what == "wechat":
            return {"messages": self.wechat, "note": "only what arrived since this phone connected; replies must be sent on the main phone"}
        if what == "cancel":
            self.draft = None
            return {"cancelled": True}
        if what in ("draft-text", "draft-call") and args:
            number, message = re.sub(r"[ ().-]", "", args[0]), " ".join(args[1:]).strip()
            if not re.fullmatch(r"\+?\d{3,15}", number) or (what == "draft-text" and not message):
                return {"problem": "a draft needs a phone number, and a message if it is a text"}
            self.draft = {"kind": what[6:], "number": number, "message": message, "turn": self.turn, "at": time.time()}
            return {"draft": {"kind": what[6:], "number": number, "message": message}, "next": "read it to the driver, ask, and stop"}
        if what == "confirm":
            d = self.draft
            if not d or time.time() - d["at"] > 180:
                return {"problem": "there is no draft, or it is too old; make a new one"}
            if self.turn <= d["turn"]:
                return {"problem": "the driver hasn't answered yet; ask and stop"}
            if not self.YES.search(self.words) or self.NO.search(self.words):
                return {"problem": "the driver didn't clearly say yes; ask again"}
            self.draft = None
            if d["kind"] == "siri":
                return self.siri(d["message"])
            if d["kind"] == "text":
                return self.run("text", d["number"], text=d["message"])
            result = self.run("call", d["number"])
            self.dialed = not result.get("problem")
            return result
        return {"problem": "unknown command"}


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        sent = self.headers.get("Authorization", "")
        if not hmac.compare_digest(sent.encode(), f"Bearer {TOKEN}".encode()):
            return self.send_error(401)
        try:
            size = int(self.headers.get("Content-Length", 0))
            if self.path not in ("/ask", "/speak", "/music", "/phone", "/state") or not 0 < size < 20000:
                return self.send_error(400)
            body = json.loads(self.rfile.read(size))
            if self.path in ("/music", "/phone", "/state"):
                answer = json.dumps(board.wait(body.get("seen")) if self.path == "/state" else
                                    music.do(str(body.get("do", "status"))) if self.path == "/music" else
                                    phone.do(str(body.get("do", "")), [str(a) for a in body.get("args", [])])).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(answer)))
                self.end_headers()
                self.wfile.write(answer)
                return
            if self.path == "/speak":   # a spoken turn: just the voice, no Claude
                try:
                    audio = speech(str(body["text"])[:300])
                except OSError:
                    return self.send_error(502)
                self.send_response(200)
                self.send_header("Content-Length", str(len(audio)))
                self.end_headers()
                self.wfile.write(audio)
                return
            prompt = str(body["text"])[:1000]
            phone.heard(prompt)
            if body.get("during"):
                prompt = f"(They asked this while you were still working on: {str(body['during'])[:200]}. Answer this first, then finish that if it still matters.)\n{prompt}"
            if phone.did and not phone.draft:
                prompt, phone.did = f"(Already done just before this: {phone.did})\n{prompt}", ""
            prompt = f"(Now: {time.strftime('%A %B %d %Y, %I:%M %p')})\n{prompt}"
            if body.get("reply"):
                prompt = f"(Heard right after your question, without the wake word)\n{prompt}"
            if body.get("trip"):
                prompt = f"(Driving now: {str(body['trip'])[:300]})\n{prompt}"
            if body.get("location"):
                prompt = f"(Car location lat,lon: {str(body['location'])[:60]}; area: {str(body.get('area') or 'unknown')[:80]})\n{prompt}"
            pumps = pump_prices(str(body["text"]), body.get("location"))
            if pumps:
                prompt = f"(Live pump prices near the car, cheapest first:\n{pumps})\n{prompt}"
            if body.get("nearby"):
                prompt = f"(Nearby now, from the phone's map, straight-line distance:\n{str(body['nearby'])[:1500]})\n{prompt}"
        except (ValueError, KeyError, TypeError):
            return self.send_error(400)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        wish = for_siri(str(body["text"])) if PHONE_CLAUDE and not phone.draft else None
        if wish:
            try:
                self.wfile.write(json.dumps({"t": "status", "v": "Asking your phone"}).encode() + b"\n")
                self.wfile.flush()
                direct = spotify(wish)
                got = direct or phone.siri(wish)
                phone.did = f"{'started on Spotify' if direct else 'asked Siri on the main phone'}: {wish}"
                now, answer = got.get("now") or {}, ""
                if got.get("problem"):
                    answer = got["problem"][0].upper() + got["problem"][1:] + "."
                elif not direct and wish.startswith(("Play", "Shuffle")) and now.get("state") != "playing":
                    answer = "Your phone didn't start it. Check that it's unlocked and close by."
                for event in ([spoken(answer)] if answer else []) + [{"t": "done", "v": "siri"}]:
                    self.wfile.write(json.dumps(event).encode() + b"\n")
            except OSError:
                pass
            return print("asked siri", flush=True)
        fast = quick(str(body["text"])) if not phone.draft else phone.yes()   # with a draft waiting, "stop" or "call" is about the draft
        if fast is not None:   # never disturbs what Claude is working on
            try:
                for event in ([{"t": "calling", "v": ""}] if phone.dialed else []) + ([spoken(fast)] if fast else []) + [{"t": "done", "v": "quick"}]:
                    self.wfile.write(json.dumps(event).encode() + b"\n")
            except OSError:
                pass
            return print("quick command", flush=True)
        if PHONE_CLAUDE and not online():
            try:
                for event in (spoken(OFFLINE), {"t": "done", "v": "offline"}):
                    self.wfile.write(json.dumps(event).encode() + b"\n")
            except OSError:
                pass
            return print("no internet", flush=True)
        if not claude.lock.acquire(timeout=0.05):   # a newer question replaces an older one
            claude.interrupt()
            if not claude.lock.acquire(timeout=3):
                claude.stop()
                claude.lock.acquire()
        out, began, first, waits = queue.Queue(), time.time(), 0.0, 0

        def produce():
            try:
                for event in events(prompt):
                    out.put(event)
                out.put({"t": "done", "v": ""})
            except Replaced:
                out.put({"t": "replaced", "v": ""})
            except (RuntimeError, OSError, ValueError) as error:
                if claude.dropped:
                    return out.put({"t": "replaced", "v": ""})
                print("brain error:", type(error).__name__, str(error)[:200], flush=True)
                out.put({"t": "error", "v": "Claude did not answer"})
            finally:
                claude.lock.release()

        threading.Thread(target=produce, daemon=True).start()
        try:
            while True:
                try:
                    event = out.get(timeout=14)
                except queue.Empty:   # a long job: say so now and then, so the silence doesn't seem like a failure
                    event = {**spoken(WAITING[waits % 2]), "t": "wait"}
                    waits += 1
                event = event if isinstance(event, dict) else event.result()
                if phone.dialed and event["t"] in ("say", "wait"):   # the call screen says it; words now would talk over the call or come after it
                    event = {"t": "calling", "v": ""}
                self.wfile.write(json.dumps(event).encode() + b"\n")
                self.wfile.flush()
                if event["t"] == "say" and not first:
                    first = time.time() - began
                if event["t"] in ("done", "error", "replaced"):
                    print(f"{self.client_address[0]} {event['t']}: first words {first:.1f}s, finished {time.time() - began:.1f}s", flush=True)
                    return
        except OSError:   # the driver pressed stop
            claude.interrupt()

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    claude, pool = Claude(), ThreadPoolExecutor(4)
    board = Board()
    music, phone = Music(), Phone()
    claude.warm()
    pool.submit(spoken, "Let me check.")
    pool.submit(spoken, LOST)
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
