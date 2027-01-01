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
import re, signal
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
import http.client
import random
import hashlib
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
MEDIA = "/var/jb/usr/bin/media"   # what this phone's own apps are playing
BTPHONE = "/var/jb/usr/bin/btphone"
BTNOTES = "/var/jb/usr/bin/btnotes"
BTNET = "/var/jb/usr/bin/btnet"
LOUD = "/var/jb/usr/bin/loud"
PORT = int(os.environ.get("BRAIN_PORT", 8791))
PHONE_CLAUDE = CONF.get("PHONE_CLAUDE", "").strip()   # folder with node, compat.cjs and cli.js when this runs on the iPhone
IDLE_RESET = 1800   # a new drive starts a new conversation

# Claude Code's own shell and file tools describe themselves in 16 kB, sent along with every single request. Over Bluetooth that alone took a second or more.
# The brain offers one small command tool instead (see Commands), which does the same job in 300 bytes.
TOOLS, OWN = "WebSearch,WebFetch", "mcp__car__run"
# What Claude is told lives in driving/SKILL.md, so it can be read and changed without touching code.
# On the phone it also gets a shell, as the phone's normal user. On a computer it only gets the web, and the part about the phone is left out.
SKILL = (Path(__file__).resolve().parent / "driving" / "SKILL.md").read_text().split("---", 2)[2]
SYSTEM = (SKILL if PHONE_CLAUDE else SKILL.split("<!-- phone only -->")[0]).replace("<!-- phone only -->\n", "").strip()
# The version that runs on the iPhone is older and has no --restricted.
RUN = ([f"{PHONE_CLAUDE}/node", "-r", f"{PHONE_CLAUDE}/compat.cjs", f"{PHONE_CLAUDE}/cli.js"] if PHONE_CLAUDE
       else ["claude", "--restricted"])
CMD = [*RUN, "-p", "--model", MODEL, "--effort", "low", "--strict-mcp-config",
       *(["--mcp-config", str(env_file.parent / "tools.json")] if PHONE_CLAUDE else []),
       "--tools", TOOLS, "--allowedTools", TOOLS + ("," + OWN if PHONE_CLAUDE else ""), "--disable-slash-commands",
       "--no-session-persistence", "--system-prompt", SYSTEM, "--input-format", "stream-json",
       "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
# A second, tiny Claude without any tools. It says the first friendly line while the real one works.
QUICK_LINE = [*RUN, "-p", "--model", os.environ.get("QUIP_MODEL") or MODEL, "--effort", "low", "--strict-mcp-config", "--tools", "", "--disable-slash-commands", "--no-session-persistence",
              "--system-prompt", (Path(__file__).resolve().parent / "driving" / "quick.md").read_text().strip(), "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
ENV = {**os.environ, "MAX_THINKING_TOKENS": "0"}   # thinking adds seconds of silence before the first word
if PHONE_CLAUDE:
    os.makedirs(f"{PHONE_CLAUDE}/tmp", exist_ok=True)
    zone = os.path.realpath("/var/db/timezone/localtime")   # follow the phone's time zone on trips
    if "zoneinfo/" in zone:
        ENV["TZ"] = zone.split("zoneinfo/")[1]
    ENV.update(HOME=PHONE_CLAUDE, SHELL="/var/jb/bin/bash", TMPDIR=f"{PHONE_CLAUDE}/tmp", CLAUDE_CODE_TMPDIR=f"{PHONE_CLAUDE}/tmp", DISABLE_AUTOUPDATER="1", CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1",
               CLAUDE_CODE_OAUTH_TOKEN=CONF["CLAUDE_CODE_OAUTH_TOKEN"].strip())


class Commands:
    """The command tool Claude gets on the phone, spoken to over MCP at /mcp. It runs as the phone's normal user, without the sign-in token in its environment."""
    TOOL = {"name": "run", "description": "Run a bash command on the car phone and get its output. Starts in your notes folder.",
            "inputSchema": {"type": "object", "properties": {"command": {"type": "string"}}, "required": ["command"]}}
    # Once one of these has worked, the music itself is the answer.
    PLAYS = re.compile(r"^\s*python3 \.\./brain/music\.py (any|podcast|link|book|youtube|dj)\b[^;&|\n]*$")

    def __init__(self):
        self.proc, self.started = None, 0.0   # started: when something last began to play this way
        file = env_file.parent / "tools.json"
        file.touch(mode=0o600)
        file.write_text(json.dumps({"mcpServers": {"car": {"type": "http", "url": f"http://127.0.0.1:{PORT}/mcp", "headers": {"Authorization": "Bearer " + TOKEN}}}}))

    def stop(self):
        proc = self.proc
        if proc and proc.poll() is None:
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except OSError:
                pass

    def run(self, command):
        env = {k: v for k, v in ENV.items() if "TOKEN" not in k}
        try:
            self.proc = proc = subprocess.Popen(["/var/jb/bin/bash", "-c", command], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
                                                cwd=str(env_file.parent / "work"), env=env, start_new_session=True)
        except OSError as error:
            return str(error), True
        late = threading.Timer(100, self.stop)
        late.start()
        try:
            said = proc.communicate()[0]
        finally:
            late.cancel()
        if proc.returncode == 0 and self.PLAYS.match(command):
            self.started = time.time()
        return said[:12000] + (f"\n(exit code {proc.returncode})" if proc.returncode else "") or "(no output)", bool(proc.returncode)

    def answer(self, ask):
        """One MCP message in, one out. None for messages that want no answer."""
        what, about = ask.get("method"), ask.get("params") or {}
        if "id" not in ask:
            if what == "notifications/cancelled":
                self.stop()
            return None
        if what == "initialize":
            result = {"protocolVersion": about.get("protocolVersion", "2025-03-26"), "capabilities": {"tools": {}}, "serverInfo": {"name": "car", "version": "1"}}
        elif what == "tools/list":
            result = {"tools": [self.TOOL]}
        elif what == "tools/call":
            said, failed = self.run(str((about.get("arguments") or {}).get("command", "")))
            result = {"content": [{"type": "text", "text": said}], "isError": failed}
        elif what == "ping":
            result = {}
        else:
            return {"jsonrpc": "2.0", "id": ask["id"], "error": {"code": -32601, "message": "unknown"}}
        return {"jsonrpc": "2.0", "id": ask["id"], "result": result}


def steps(event, asked):
    """One log line per thing Claude does, with the seconds since the question, to find out what makes an answer slow.
    Names, numbers and messages stay out of it: of the phone's own commands only the first word is kept."""
    for part in event.get("message", {}).get("content") or []:
        if isinstance(part, dict) and part.get("type") == "tool_use":
            ask = part.get("input") or {}
            what = str(ask.get("query") or ask.get("url") or ask.get("command") or "")
            what = re.sub(r"(phone\.py \S+).*", r"\1", what, flags=re.S)
            print(f"  {time.time() - asked:.1f}s {part.get('name')}: {what[:140]}", flush=True)
        elif isinstance(part, dict) and part.get("type") == "tool_result":
            print(f"  {time.time() - asked:.1f}s back{', failed' if part.get('is_error') else ''}", flush=True)


class Replaced(Exception):
    """A newer question took over."""


class Claude:
    def __init__(self, cmd=CMD):
        self.cmd, self.humor = cmd, None
        self.lock, self.proc, self.used, self.dropped = threading.Lock(), None, 0.0, False
        self.workdir = str(env_file.parent / "work") if PHONE_CLAUDE else tempfile.mkdtemp(prefix="car-brain-")
        os.makedirs(self.workdir, exist_ok=True)

    def warm(self):
        if self.proc and (self.proc.poll() is not None or time.time() - self.used > IDLE_RESET or self.humor != settings.now["humor"]):
            self.stop()
        if not self.proc:
            self.humor, cmd = settings.now["humor"], list(self.cmd)
            if HUMOR.get(self.humor, {}).get("rules"):
                cmd[cmd.index("--system-prompt") + 1] += "\n\n" + HUMOR[self.humor]["rules"]
            self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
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
        if PHONE_CLAUDE and self is claude:
            commands.stop()
        try:
            proc.stdin.write(json.dumps({"type": "control_request", "request_id": str(time.time()), "request": {"subtype": "interrupt"}}) + "\n")
            proc.stdin.flush()
        except (OSError, ValueError, AttributeError):
            pass

    def ask(self, prompt):
        """Yield ("text", chunk) and ("search", "") events for one question."""
        self.warm()
        proc, finished, self.dropped = self.proc, False, False
        asked = time.time()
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
                elif event["type"] in ("assistant", "user"):
                    steps(event, asked)
                    if event["type"] == "user":
                        yield "ran", ""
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


class Settings:
    """What the driver chose on the settings page. Kept on the phone, next to .env."""
    VOICES = {"en-US-AvaMultilingualNeural": "Ava, bright and friendly", "en-US-EmmaMultilingualNeural": "Emma, warm and calm", "en-US-JennyNeural": "Jenny, cheerful", "en-US-AriaNeural": "Aria, lively",
              "en-US-AndrewMultilingualNeural": "Andrew, relaxed", "en-US-BrianMultilingualNeural": "Brian, easygoing", "en-US-GuyNeural": "Guy, newsreader",
              "en-GB-SoniaNeural": "Sonia, British", "en-GB-RyanNeural": "Ryan, British", "en-AU-NatashaNeural": "Natasha, Australian", "en-IE-ConnorNeural": "Connor, Irish"}
    PACES = {"relaxed": "-4%", "normal": "+6%", "quick": "+18%"}

    def __init__(self):
        self.file = env_file.parent / "settings.json"
        self.now = {"voice": CONF.get("AZURE_SPEECH_VOICE", "").strip() or next(iter(self.VOICES)), "pace": "normal", "quips": True, "humor": "pg"}
        try:
            self.now.update({k: v for k, v in json.loads(self.file.read_text()).items() if k in self.now})
        except (OSError, ValueError, AttributeError):
            pass

    def change(self, new):
        checks = {"voice": lambda v: v in self.VOICES, "pace": lambda v: v in self.PACES, "quips": lambda v: isinstance(v, bool), "humor": lambda v: v in HUMOR}
        new = {k: v for k, v in new.items() if k in checks and checks[k](v)}
        if new:
            self.now.update(new)
            self.file.write_text(json.dumps(self.now))
        return new

    def shown(self):
        named = dict(self.VOICES)
        named.setdefault(self.now["voice"], self.now["voice"])
        return {**self.now, "voices": [{"id": k, "name": v} for k, v in named.items()], "paces": list(self.PACES), "humors": list(HUMOR)}


settings = Settings()
SAVED = Path(__file__).resolve().parent / "voice"   # lines spoken often, made ahead of time by "brain.py voices", so they need no internet
HUMOR = json.loads((Path(__file__).resolve().parent / "driving" / "humor.json").read_text())   # the tones to choose from: a reminder sent with each question, and for the stronger ones extra rules and their own ready-made lines
LINES = json.loads((Path(__file__).resolve().parent / "driving" / "lines.json").read_text())


LINES_SERIOUS = re.compile(LINES["serious"]["when"], re.I)


def saved(text):
    return SAVED / (hashlib.sha1((settings.now["voice"] + ("" if settings.now["pace"] == "normal" else "|" + settings.now["pace"]) + "|" + text).encode()).hexdigest()[:16] + ".mp3")


class VoiceLine:
    """One connection to the speech service, kept open: a new one costs two extra round trips, over a second on Bluetooth."""
    def __init__(self, host, timeout):
        self.host, self.timeout = host, timeout
        self.lock, self.link, self.used = threading.Lock(), None, 0.0

    def warm(self):
        if CONF.get("AZURE_SPEECH_KEY", "").strip() and self.lock.acquire(timeout=0.1):
            try:
                self.open()
            except (OSError, http.client.HTTPException):
                self.link = None
            finally:
                self.lock.release()

    def open(self):
        if self.link is None or time.time() - self.used > 50:
            self.link = http.client.HTTPSConnection(CONF["AZURE_SPEECH_REGION"].strip() + self.host, timeout=self.timeout)
            self.link.connect()
        self.used = time.time()

    def ask(self, body, headers, path="/cognitiveservices/v1"):
        with self.lock:
            try:
                self.open()
                self.link.request("POST", path, body, headers)
                answer = self.link.getresponse()
                sound = answer.read()
                if answer.status != 200:
                    raise OSError(f"speech {answer.status}")
                self.used = time.time()
                return sound
            except (OSError, http.client.HTTPException):
                self.link = None
                raise


voice_line = VoiceLine(".tts.speech.microsoft.com", 8)
hearing_line = VoiceLine(".api.cognitive.microsoft.com", 3)


def names():
    """Names worth listening for: the ones in driving/names.json and the artists played lately. Never the driver's contacts."""
    try:
        known = json.loads((Path(__file__).resolve().parent / "driving" / "names.json").read_text())
        own = env_file.parent / "work" / "names.json"   # places and names near the driver, kept on the phone only
        known += json.loads(own.read_text()) if own.exists() else []
        for row in reversed((env_file.parent / "work" / "listening.jsonl").read_text().splitlines()[-120:]):
            known += [a.strip() for a in json.loads(row).get("artist", "").split(",")]
    except (OSError, ValueError):
        pass
    return list(dict.fromkeys(n for n in known if 2 < len(n) < 40))[:120]


def hear_better(sound):
    """The driver's sentence as text, from Azure's larger model, which gets names right. Raises when it is slow or offline; the phone's own text is used then."""
    edge = os.urandom(12).hex()
    ask = json.dumps({"locales": ["en-US"], "phraseList": {"phrases": names()}}).encode()
    body = b"".join(f'--{edge}\r\nContent-Disposition: form-data; name="{n}"{extra}\r\n\r\n'.encode() + part + b"\r\n"
                    for n, extra, part in (("audio", '; filename="a.aac"', sound), ("definition", "", ask))) + f"--{edge}--\r\n".encode()
    got = json.loads(hearing_line.ask(body, {"Ocp-Apim-Subscription-Key": CONF["AZURE_SPEECH_KEY"].strip(), "Content-Type": "multipart/form-data; boundary=" + edge},
                                      "/speechtotext/transcriptions:transcribe?api-version=2025-10-15"))
    return (got.get("combinedPhrases") or [{}])[0].get("text", "")


def speech(text):
    """Azure neural speech as MP3 bytes, in the voice chosen on the settings page."""
    return saved(text).read_bytes() if saved(text).exists() else said_by(settings.now["voice"], settings.now["pace"], text)


@lru_cache(maxsize=64)
def said_by(voice, pace, text):
    ssml = (f'<speak version="1.0" xml:lang="en-US"><voice name={quoteattr(voice)}>'
            f'<prosody rate="{Settings.PACES[pace]}">{escape(text[:1000])}</prosody></voice></speak>')
    return voice_line.ask(ssml.encode(), {
        "Ocp-Apim-Subscription-Key": CONF["AZURE_SPEECH_KEY"].strip(), "Content-Type": "application/ssml+xml",
        "X-Microsoft-OutputFormat": "audio-24khz-48kbitrate-mono-mp3", "User-Agent": "car-assistant"})


def spoken(text):
    """A say event. The phone falls back to its own voice when audio is null."""
    audio = None
    for _ in range(2 if CONF.get("AZURE_SPEECH_KEY", "").strip() else 0):
        try:
            audio = base64.b64encode(speech(text)).decode()
            break
        except (OSError, KeyError, http.client.HTTPException) as error:   # the last one: the connection broke off halfway. It must never cost the driver the answer
            print("voice error:", type(error).__name__, getattr(error, "code", ""), flush=True)
            if isinstance(error, TimeoutError) or "timed out" in str(error):
                break   # too slow for a second try
    return {"t": "say", "v": text, "audio": audio}


ACTION = re.compile(r"\[\[\s*(navigate|home|end|mute|unmute|ignore)\b:?\s*(.*?)\s*\]\]\s*", re.I | re.S)
CHECKING = "Let me check."
SLOW_WAIT = "The connection's slow out here, but I'm still on it."
PATIENCE = 50   # seconds; after that it is kinder to say so than to stay silent
LOST = "Sorry, I couldn't find that on the map."
SENTENCE = re.compile(r"(.{24,}?(?<!\b[ap]\.m\.)(?<!\b(?:Mr|Ms|Dr|St|vs|No)\.)(?<!\bMrs\.)(?<!\b[A-Z]\.)(?<=[.!?])[\"')]*)\s+", re.S)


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


NO_PHONE = "I've lost your phone, and my internet went with it. Is it in the car, with Bluetooth on?"
OFFLINE = "Your phone's right here, but it isn't sharing its internet, so I'm just a pretty face. Check that Personal Hotspot is on."


def online():
    """Whether there is any way out to the internet. Nothing is sent, so it takes no time."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("1.1.1.1", 443))
            return True
        except OSError:
            return False


class Link:
    """How good the internet is right now, measured each time the driver says "Hey Claude": how long a new connection takes."""
    def __init__(self):
        self.took, self.at, self.joked, self.paired, self.seen = 0.0, 0.0, 0.0, [], 0.0

    def look(self):
        """Which Bluetooth devices are connected, and whether the main phone shares its internet."""
        try:
            text = subprocess.run([BTNET, "list"], capture_output=True, text=True, timeout=6).stdout
        except (OSError, subprocess.TimeoutExpired):
            return
        self.paired = [(m[1], m[2] == "1", bool(m[3])) for m in re.finditer(r"^paired: (.+), connected ([01])(, phone)?$", text, re.M)]
        self.shared, self.seen = "link: up" in text, time.time()

    def phone_here(self):
        return any(on for _, on, is_phone in self.paired if is_phone)

    def facts(self):
        """One line for Claude, so it can say what is wrong instead of guessing. Empty when nothing is known."""
        if time.time() - self.seen > 300:
            return "Internet right now: slow" if self.slow() else ""
        others = [name for name, on, is_phone in self.paired if on and not is_phone]
        away = [name for name, on, is_phone in self.paired if not on and not is_phone]
        said = [f"main phone {'connected' if self.phone_here() else 'NOT connected'} over Bluetooth",
                f"its shared internet is {'on' if self.shared else 'off'}",
                f"internet speed {'slow' if self.slow() else 'normal'}"]
        if others:
            said.append("also connected: " + ", ".join(others))
        if away:
            said.append("paired but not connected: " + ", ".join(away))
        return "Connections right now: " + "; ".join(said)

    def measure(self):
        took = []
        for _ in range(3):   # the first one also wakes the link, so it says little
            began = time.time()
            try:
                socket.create_connection(("api.anthropic.com", 443), 4).close()
            except OSError:
                pass
            took.append(time.time() - began)
        self.took, self.at = sum(took[1:]) / 2, time.time()

    def slow(self):
        return time.time() - self.at < 180 and self.took > 0.7

    def joke(self):
        """True when a line about the slow internet is fair: it is slow, and the last one was a while ago."""
        if not self.slow() or time.time() - self.joked < 300:
            return False
        self.joked = time.time()
        return True


link = Link()


def wake_link():
    """The shared internet dozes off when nobody uses it, and the first request then waits several seconds. Wake it while the driver is still talking."""
    try:
        hearing_line.warm()   # first: it is needed as soon as the driver stops talking
        voice_line.warm()
        link.look()
        link.measure()
    except OSError:
        pass


THAT = re.compile(r"\b(play|put on|find|search( for)?|look up|pull up|shuffle|watch)( up)?( me)? (that|this|those|these|it|the (same|original|first|last|other|new) one|(that|the|this) (original|same|first|last|other)?\s*(song|track|video|episode|podcast|album|playlist|one))( (again|please|now))?( (on|in|from) .*)?\W*$", re.I)


def for_siri(words):
    """"play X on Spotify" and the like, as words for Siri on the main phone. None when Claude should think about it."""
    said = re.sub(r"[.!?,]+(\s|$)", r"\1", words).strip()
    if THAT.search(said):   # which one? Only Claude remembers the conversation. Taken literally, "play that song" played a song called "That Song"
        return None
    said = re.sub(r"( for me| please| now| real quick)+$", "", re.sub(POLITE, "", said, flags=re.I), flags=re.I)
    if re.fullmatch(r"(play|start|open|put on|turn on)( up)? (my |the )?(spotify )?(ai )?(dj|d\.?j\.?|deejay)( x)?( (on|in|from) (my )?spotify)?", said, re.I):
        return "Play my DJ on Spotify"
    if re.fullmatch(r"(play|put on|start) (me )?((some|any) (music|songs|tunes)|something|anything|music on spotify)( (on|in|from) (my )?spotify)?", said, re.I):
        return "Play my DJ on Spotify"   # their own taste, without a name to search for
    if re.fullmatch(r"(play|resume|continue|start|put on) (back )?(my |the |that )?(audio ?)?book( (that )?i was( just)?( listening to| on| playing)?)?( (on|in|from) (my )?audible)?( again)?", said, re.I):
        return "Play my book in Audible"
    book = re.fullmatch(r"(?:play|read|continue|resume|start|put on) (?:me )?(?:the |my )?(?:audio ?)?book (?:called |named )?(.+?)(?: (?:on|in|from) (?:my )?audible)?", said, re.I)
    if book:
        return f"Play {book[1]} on audible"
    if re.fullmatch(rf"open (up )?(my )?{APPS}", said, re.I):
        return "Open " + re.sub(r"^open (up )?(my )?", "", said, flags=re.I)
    hit = re.fullmatch(rf"(search|look)( up)? (on )?{APPS} for (.+)", said, re.I)
    if hit:
        return f"Search {hit[5]} on {hit[4]}"
    hit = re.fullmatch(rf"(play|put on|shuffle|search up|search for|search|look up|find me|find|pull up) (.+?) (on|in|from) (my )?{APPS}", said, re.I)
    if hit and not re.search(r"\b(and|then)\b.*\b(call|text|send|tell|navigate|take|play|put|start)\b|\b(are|is|was|were) (listening|playing|popular|trending)\b", hit[2], re.I):
        verb = "Search" if re.match(r"search|look|find|pull", hit[1], re.I) else "Shuffle" if hit[1].lower() == "shuffle" else "Play"
        return f"{verb} {hit[2]} on {hit[5]}"
    hit = re.fullmatch(r"(play|put on|shuffle) (?:me )?(?:some )?(.+)", said, re.I)   # no app named: music
    if hit and len(hit[2].split()) < 9 and not re.search(r"\b(podcasts?|audio ?books?|game|video|quiz|trivia|radio|news|interviews?|advice|tutorials?|reviews?|trailers?|highlights|lectures?|speech|documentary|explained|how|why|something|anything|that|it|this|music|again|back|next|previous|last|message|voicemail|and (call|text|send|tell|navigate|take))\b", hit[2], re.I):
        return f"{'Shuffle' if hit[1].lower() == 'shuffle' else 'Play'} {hit[2]} on Spotify"
    return None


def mend(words):
    """The speech model writes "on YouTube" as "on you too" now and then. Only mended where someone asks to play or find something,
    never in a message they are dictating."""
    if not re.match(r"\W*((can|could|would|will) you |please |just |now |i want to |let's )*(play|put on|find|search|pull up|look up|watch|open|shuffle)\b", words, re.I) or re.search(r"\b(text|message|tell|send|reply)\b", words, re.I):
        return words
    words = re.sub(r"\b(on|in|from|open|search) (?:you|u) ?(?:too|to|two|2|tubes?|tub)\b", r"\1 YouTube", words, flags=re.I)
    return re.sub(r"\bon you(\W*)$", r"on YouTube\1", words, flags=re.I)


def hear(words):
    """Keep the last 200 requests as the phone understood them, on the phone only, to find out what it mishears."""
    try:
        file = env_file.parent / "work" / "heard.jsonl"
        old = file.read_text().splitlines()[-199:] if file.exists() else []
        file.write_text("\n".join(old + [json.dumps({"at": int(time.time()), "heard": words[:300]}, ensure_ascii=False)]) + "\n")
        file.chmod(0o600)
    except OSError:
        pass


def on_this_phone(wish):
    """YouTube and Audible, when those apps are on the car phone itself. None means: not possible here, ask Siri on the main phone."""
    if not os.path.exists("/var/jb/usr/bin/look"):
        return None
    book = re.fullmatch(r"Play my book in Audible|(?:Play|Search) (.+) on audible", wish, re.I)
    video = re.fullmatch(r"(?:Play|Search|Shuffle) (.+) on (?:youtube music|youtube)", wish, re.I)
    if not book and not video:
        return None
    ask = ["book", book[1] or ""] if book else ["youtube", video[1]]
    if not __import__("glob").glob(f"/var/containers/Bundle/Application/*/{'Audible' if book else 'YouTube'}.app"):
        return None
    try:
        done = subprocess.run([sys.executable, str(Path(__file__).with_name("music.py")), *[a for a in ask if a]], capture_output=True, text=True, timeout=75)
    except (OSError, subprocess.TimeoutExpired):
        return {"problem": f"{'Audible' if book else 'YouTube'} took too long"}
    print("here:", (done.stdout or done.stderr).strip()[-160:], flush=True)
    if done.returncode == 0:
        music.on_here = True
        title = re.search(r"Playing (.+)", done.stdout)
        if book and title:
            threading.Thread(target=banter.write, args=(re.sub(r", \d+: .*|, Chapter .*", "", title[1]).strip(),), daemon=True).start()
        board.bump()
        return {"now": {"state": "playing"}}
    return {"problem": (done.stderr.strip().splitlines() or ["it didn't start"])[-1].rstrip(".")}


def spotify(wish):
    """Play it straight through Spotify's own remote control, when the account is connected. None means: ask Siri instead."""
    hit = re.fullmatch(r"(?:Play|Shuffle|Search) (.+) on spotify", wish, re.I)
    if not hit:
        return None
    if not (env_file.parent / "spotify.json").exists():   # Siri takes "my DJ" for the name of a song
        return {"problem": "Siri can't start Spotify's DJ. Tap DJ on your phone, and I can control it from there"} if hit[1] == "my DJ" else None
    ask = ["dj"] if hit[1] == "my DJ" else ["any", hit[1]]
    try:
        done = subprocess.run([sys.executable, str(Path(__file__).with_name("music.py")), *ask], capture_output=True, text=True, timeout=45)
    except (OSError, subprocess.TimeoutExpired):
        return {"problem": "Spotify didn't answer"}
    print("spotify:", (done.stdout or done.stderr).strip()[-160:], flush=True)
    if done.returncode == 0:
        music.on_here = "on the car phone" in done.stdout
        board.bump()
        return {"now": {"state": "playing"}}
    why = done.stderr.strip().splitlines()[-1] if done.stderr.strip() else ""
    if why.startswith("Not sure"):
        return {"unsure": True}
    if "asleep" in why and hit[1] != "my DJ":   # Spotify's remote control can't wake its own app; Siri can, even on a locked phone
        return None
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


CUES = ("Looking it up.", "Give me a few seconds.", "Checking now.", "Digging into it now.")
WORKING = re.compile(r"\b(looking|checking|finding|hunting|digging|searching|pulling|scouting|let me|let's (see|find|look)|give me|hold on|hang on|bear with|one (second|sec|moment)|on it|i'm trying)\b", re.I)


def working(line):
    """A joke alone leaves the driver wondering whether anything is still happening, so every first line also says that Claude is looking."""
    return line if WORKING.search(line) else f"{line} {CUES[len(line) % len(CUES)]}"


def lines_for(topic):
    lines = HUMOR.get(settings.now["humor"], {}).get("say", {}).get(topic) or LINES[topic]["say"]
    return lines if "plain" in LINES[topic] else [working(line) for line in lines]   # "plain" marks lines that need no "looking it up"


def aside(topic, about="", wish=""):
    """What goes with something the car does itself, such as starting a book: in the chosen humor, or plainly when jokes are off or it is serious."""
    if not settings.now["quips"] or LINES_SERIOUS.search(about):
        return spoken(LINES[topic]["plain"])
    own = banter.lines(wish) if topic == "start_book" else []
    return fresh_line(own) if own else line_about("", topic)


class Mouth:
    """Whether the car is still saying something, so that a book or song starts after the sentence and not under it. The app reports when it
    has finished; the length of the recording is only the fallback for a report that never comes."""
    def __init__(self):
        self.done, self.until = threading.Event(), 0.0
        self.done.set()

    def says(self, event):
        if PHONE_CLAUDE and event["t"] in ("say", "wait", "start"):
            sound = event.get("audio")
            self.until = max(self.until, time.time()) + (len(sound) * 0.75 / 6000 if sound else len(event["v"]) * 0.08) + 2.8   # 6000 bytes of this MP3 last a second
            self.done.clear()

    def quiet(self):
        self.until = 0.0
        self.done.set()

    def wait(self):
        while not self.done.is_set() and time.time() < self.until:
            self.done.wait(0.2)


mouth = Mouth()


class Banter:
    """Jokes about the very book they are on. Written after it starts, for the next time, because a joke that has to be thought up first holds up the book."""
    ASK = ("(This is not the driver. The car needs lines for later, so the rules about a dash and about one line don't apply now.) The driver is in the middle of the audiobook \"{}\". "
           "Write 6 different lines, one per line without numbers, to say right before it carries on playing. At most 12 words each. Tease the driver for listening to exactly this book: "
           "its world, its famous characters, its reputation, what it says about them. For Dune: \"Sand, worms and daddy issues. Let's go.\" For Atomic Habits: \"Day one of fixing your life. Again.\" "
           "Short, blunt, a real punchline, in the full strength of the humor you were given. No numbers, no made-up facts, nothing about what happens later in the story, no names for the driver, and nothing that assumes they are a man or a woman.")

    def __init__(self):
        self.file = env_file.parent / "work" / "book-lines.json"

    def lines(self, wish):
        try:
            kept = json.loads(self.file.read_text())
        except (OSError, ValueError):
            return []
        named = re.sub(r"^Play | (on|in) audible$", "", wish, flags=re.I).lower()
        same = named == "my book" or named in kept["book"].lower()
        return kept["lines"] if same and kept["humor"] == settings.now["humor"] else []

    def write(self, book, again=True):
        humor = settings.now["humor"]
        if not settings.now["quips"] or not quipper.lock.acquire(timeout=20):
            return
        try:
            text = "".join(chunk for kind, chunk in quipper.ask(self.ASK.format(book)) if kind == "text")
        except (RuntimeError, Replaced, OSError, ValueError) as error:
            return print("banter error:", type(error).__name__, flush=True)
        finally:
            quipper.lock.release()
        lines = [re.sub(r"^[\W\d]+", "", line).strip().strip('"') for line in text.splitlines()]
        lines = [line for line in lines if 2 < len(line.split()) < 17 and "[[" not in line]
        if len(lines) > 2:
            self.file.write_text(json.dumps({"book": book, "humor": humor, "lines": lines}, ensure_ascii=False))
            print(len(lines), "book jokes ready", flush=True)
            make_voices()
        elif again:   # now and then it answers with only a dash
            self.write(book, False)


banter = Banter()


told = []   # lines used lately, so the same joke doesn't come back


def line_about(words, topic=None):
    """A friendly line for a common topic, with its voice already on the phone, so it plays at once. None when no topic fits."""
    topic = topic or next((k for k, v in LINES.items() if v["when"] and re.search(rf"\b(?:{v['when']})(?:s|es|'s|ing|y)?\b", words, re.I)), None)
    if topic != "serious" and "plain" not in LINES.get(topic, {}) and (topic or not words) and link.joke():
        topic = "slow"
    if not topic:
        return None
    return fresh_line(lines_for(topic))


def fresh_line(ready):
    fresh = [s for s in ready if s not in told] or ready
    line = random.choice(fresh)
    told.append(line)
    del told[:-25]
    return spoken(line)


def quip(words):
    """The first line, said while the answer is being worked out. None when silence is better."""
    if not quipper.lock.acquire(timeout=0.05):
        return None
    try:
        line = "".join(chunk for kind, chunk in quipper.ask(words) if kind == "text").strip().strip('"')
    except (RuntimeError, Replaced, OSError, ValueError) as error:
        print("quip error:", type(error).__name__, str(error)[:120], flush=True)
        return None
    finally:
        quipper.lock.release()
    return spoken(working(line)) if len(line) > 3 and len(line.split()) < 25 and "[[" not in line else None


def events(prompt, asked=""):
    """Turn Claude's text stream into ordered events. Values may be futures so speech is made ahead of time."""
    buffer, searched, said, acted, note, began, over = "", False, False, False, "", time.time(), False
    more = re.search(r"\b(and|then|also)\b.*\b(call|text|send|tell|navigate|take me|directions|what|who|when|how|look up)\b", asked, re.I)
    for kind, chunk in claude.ask(prompt):
        if over:
            continue   # let Claude finish its turn unheard, so the conversation stays whole
        if kind == "ran":
            if PHONE_CLAUDE and commands.started > began and not more:   # the music is the answer; words now would only hold it back
                over = True
                yield {"t": "done", "v": "playing"}
            continue
        if kind == "search":
            if chunk.startswith("Web") and not searched and not said:   # quick jobs on the phone need no filler
                yield {"t": "status", "v": "Searching the web"}
                yield pool.submit(spoken, CHECKING)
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


MARKETS = {r"s ?(&|and|n) ?p|s ?p ?500": ("S&P 500", "^GSPC"), r"dow( jones)?": ("Dow Jones", "^DJI"), r"nasdaq": ("Nasdaq", "^IXIC"), r"gold": ("Gold, per ounce", "GC=F"),
           r"silver": ("Silver, per ounce", "SI=F"), r"(crude )?oil": ("Crude oil, per barrel", "CL=F"), r"bitcoin|b ?t ?c": ("Bitcoin", "BTC-USD"), r"ethereum": ("Ethereum", "ETH-USD")}


@lru_cache(maxsize=32)
def _market(symbol, _slot):
    page = f"https://query1.finance.yahoo.com/v8/finance/chart/{urllib.request.quote(symbol)}?range=ytd&interval=1d"
    with urllib.request.urlopen(urllib.request.Request(page, headers={"User-Agent": "Mozilla/5.0"}), timeout=2.5) as answer:
        got = json.load(answer)["chart"]["result"][0]
    now, days = got["meta"], [c for c in got["indicators"]["quote"][0]["close"] if c]
    price, before = now["regularMarketPrice"], days[-2]
    start = now.get("chartPreviousClose") or days[0]
    ends = ((now.get("currentTradingPeriod") or {}).get("regular") or {}).get("end", 0)
    closed = now.get("instrumentType") in ("INDEX", "EQUITY", "ETF") and ends and (time.time() > ends + 1200 or time.time() < ends - 23400)
    return (f"{price:,.2f}, {'the official close on' if closed else 'at'} {time.strftime('%A' if closed else '%A %I:%M %p', time.localtime(now['regularMarketTime']))}, {(price / before - 1) * 100:+.2f}% from the close before, "
            f"{(price / start - 1) * 100:+.1f}% since the year began")


def market_prices(text):
    """Prices people ask for by name, fetched before Claude starts, which saves it a search of eight seconds. Empty when nothing was asked or found."""
    if not re.search(r"\b(price|worth|cost|stocks?|markets?|close[ds]?|doing|trading|up|down|points|at|much|year)\b", text, re.I):
        return ""
    found = [v for k, v in MARKETS.items() if re.search(rf"\b(?:{k})\b", text, re.I)] or ([v for v in MARKETS.values() if v[1][0] == "^"] if re.search(r"\bstock market\b", text, re.I) else [])
    def one(item):
        try:
            return f"{item[0]}: {_market(item[1], int(time.time() // 60))}"
        except (OSError, ValueError, KeyError, IndexError, TypeError) as error:
            print("market price error:", type(error).__name__, flush=True)
    return "\n".join(row for row in pool.map(one, found[:4]) if row) if found else ""


@lru_cache(maxsize=2)
def _headlines(_slot):
    import xml.etree.ElementTree as tree
    def one(page):
        with urllib.request.urlopen(urllib.request.Request(page, headers={"User-Agent": "Mozilla/5.0"}), timeout=2.5) as answer:
            return [(i.findtext("title") or "").strip() + ": " + re.sub(r"<[^>]+>", "", i.findtext("description") or "").strip()[:160] for i in tree.fromstring(answer.read(400000)).iter("item")][:8]
    return "\n".join(row for page in pool.map(one, ("https://feeds.bbci.co.uk/news/world/rss.xml", "https://feeds.npr.org/1001/rss.xml")) for row in page)


def headlines(text):
    """Today's headlines, for "what's in the news" without a subject. A question about one story still needs a search."""
    said = re.sub(r"\W*\b(every(one|body)('s| is)|people are|they're) talking about\W*$", "", text.strip(), flags=re.I)
    if re.search(r"\b(about|on|for|from|with|of) (?!in\b|the world|the news|today|online|the (day|(big(gest)? |top |main |latest )?headlines))", said, re.I) or not re.search(
            r"\b(news|headlines|trending)( (today|this morning|right now|now|tonight|online))?\W*$|\bwhat('?s| is| has been) (happening|going on|new) (in|around) the world|\bhow('?s| is) the world( doing)?\b", said, re.I):
        return ""
    try:
        return _headlines(int(time.time() // 900))
    except (OSError, ValueError, SyntaxError) as error:   # SyntaxError: broken XML
        print("headlines error:", type(error).__name__, flush=True)
        return ""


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
        self.warmed = 0.0
        self.hushed_here = False   # the same, for Spotify on this phone
        self.video_at, self.video_now, self.starting = 0, {}, threading.Lock()
        self.on_here = False   # the music last started on this phone, so the dashboard shows that and not the main phone's paused song
        self.asked = None
        self.cover = (None, "")   # (app, title, artist) and its album picture, which Bluetooth can't carry
        self.log = env_file.parent / "work" / "listening.jsonl"
        if PHONE_CLAUDE and os.path.exists(BTMUSIC):
            threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while True:
            try:
                self.proc = subprocess.Popen([BTMUSIC, "watch"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
                for line in self.proc.stdout:
                    self.now = {**json.loads(line), "seen": time.time()}
                    key = (self.now.get("app"), self.now.get("title"), self.now.get("artist"))
                    if key[1] and key != self.asked:
                        self.asked = key
                        threading.Thread(target=self.picture, args=(key,), daemon=True).start()
                    self.changed.set()
                    board.bump()
                    self.remember()
            except (OSError, ValueError) as error:
                print("music link:", type(error).__name__, flush=True)
            self.now = {}
            board.bump()
            time.sleep(10)

    def picture(self, key):
        """Ask Spotify for the cover of what its app is playing. Other apps get none: a search by title could show the wrong one."""
        if "spotify" not in (key[0] or "").lower() or not (env_file.parent / "spotify.json").exists():
            return
        try:
            import music as spotify_api
            for wait in (0.5, 2):   # Spotify's servers hear about a new song a moment after Bluetooth does
                time.sleep(wait)
                item = (spotify_api.api("GET", "/me/player/currently-playing", additional_types="episode") or {}).get("item") or {}
                if item.get("name") == key[1]:
                    break
            else:
                found = spotify_api.api("GET", "/search", q=f"{key[1]} {key[2] or ''}".strip(), type="track", limit=1)
                item = next((i for i in found.get("tracks", {}).get("items", []) if i and i.get("name") == key[1]), {})
            images = (item.get("album") or {}).get("images") or item.get("images") or []
            if images:
                self.cover = (key, images[0]["url"])
                board.bump()
        except (SystemExit, Exception) as error:
            print("cover:", str(error)[:120] or type(error).__name__, flush=True)

    def remember(self):
        n = self.now
        key = (n.get("app"), n.get("title"), n.get("artist"))
        if n.get("state") != "playing" or not n.get("title") or key == self.last:
            return
        self.last = key
        with open(self.log, "a") as f:
            f.write(json.dumps({"at": int(time.time()), "app": key[0], "title": key[1], "artist": key[2]}, ensure_ascii=False) + "\n")

    def mine(self):
        """What an app on this phone is playing. Empty when nothing is, or when this isn't the car phone."""
        if not os.path.exists(MEDIA):
            return {}
        try:
            return json.loads(subprocess.run([MEDIA, "now"], capture_output=True, text=True, timeout=4).stdout or "{}")
        except (OSError, ValueError, subprocess.TimeoutExpired):
            return {}

    def here(self, what, mine=None):
        """Send play, pause, next or previous to this phone's own Spotify. None when the music is on the main phone instead."""
        mine = mine or self.mine()
        if "spotify" not in mine.get("app", "") or not mine.get("title"):
            return None
        if self.now.get("state") == "playing" and not mine.get("playing"):
            return None
        try:
            import music as spotify_api
            ask = {"play": ("PUT", "/me/player/play"), "pause": ("PUT", "/me/player/pause"), "next": ("POST", "/me/player/next"), "previous": ("POST", "/me/player/previous")}[what]
            spot = spotify_api.HERE.read_text().strip() if spotify_api.HERE.exists() else ""
            spotify_api.api(*ask, **({"device_id": spot} if spot else {}))
        except (SystemExit, Exception) as error:
            print("spotify here:", str(error)[:120] or type(error).__name__, flush=True)
            return {"problem": "Spotify on the car phone didn't answer"}
        time.sleep(0.7)
        now = self.mine()
        self.on_here = bool(now.get("playing")) or self.hushed_here or what == "pause"
        board.bump()
        return {"app": "Spotify", "where": "the car phone", "title": now.get("title"), "artist": now.get("artist"), "state": "playing" if now.get("playing") else "paused"}

    def press(self, what):
        self.changed.clear()
        self.proc.stdin.write(what + "\n")
        self.proc.stdin.flush()

    def shown(self):
        video = self.video()
        if self.now.get("state") != "playing" or not self.now.get("title"):   # Instagram on the main phone plays without a title
            if self.on_here or video:
                return video   # the Car app then reads this phone's own player, cover included
        now = {**self.now, "state": "playing"} if self.hushed and self.now else self.now
        key = (now.get("app"), now.get("title"), now.get("artist"))
        return {**now, **video, **({"cover": self.cover[1]} if self.cover[0] == key else {})} if now else now   # with a video too, whose window needs its place on the screen

    def video(self):
        """YouTube on this phone names no title or picture to iOS, so pass on the video music.py started."""
        if time.time() - self.video_at > 6:
            self.video_at, self.video_now = time.time(), {}
            try:
                if "youtube" in self.mine().get("app", ""):
                    v = json.loads((env_file.parent / "work" / "youtube-now.json").read_text())
                    self.video_now = {"videoTitle": v["title"], "videoCover": f"https://i.ytimg.com/vi/{v['id']}/hq720.jpg",
                                      "videoLength": v.get("length", 0), "videoAt": v.get("at", 0), "videoSince": v.get("since", 0)}
            except (OSError, ValueError, KeyError):
                pass
        return self.video_now

    def video_play(self):
        """A paused YouTube video starts again from its window's own play button; music.py knows where that is."""
        if not self.starting.acquire(blocking=False):
            return   # a second tap on play while the first is still at it
        try:
            subprocess.run([sys.executable, str(Path(__file__).with_name("music.py")), "youtube-resume"], capture_output=True, timeout=75)
        except (OSError, subprocess.TimeoutExpired):
            pass
        finally:
            self.starting.release()
        self.video_at = 0

    def hush(self, on):
        """Pause while the driver and Claude talk, and carry on afterwards. Any music command in between wins."""
        if on and time.time() - self.warmed > 20:
            self.warmed = time.time()
            threading.Thread(target=wake_link, daemon=True).start()
        before = self.hushed_here
        if on and not self.hushed_here:
            mine = self.mine()
            if mine.get("playing") and "spotify" in mine.get("app", ""):
                # The phone's own pause key first: at once and without internet. Spotify's remote control took a second, and when it failed
                # after all but stopping the podcast, nobody started it again.
                subprocess.run([MEDIA, "pause"], timeout=5)
                stopped = not self.mine().get("playing") or not (self.here("pause", mine) or {"problem": 1}).get("problem")
                self.hushed_here = ("talk" if float(mine.get("duration") or 0) > 900 else True) if stopped else False   # anything over 15 minutes is a podcast: people talking
            elif mine.get("playing") and "audible" in mine.get("app", ""):
                subprocess.run([MEDIA, "pause"], timeout=5)
                self.hushed_here = "key"
            elif mine.get("playing") and "youtube" in mine.get("app", ""):   # or the microphone takes the video's talk for the driver's
                subprocess.run([MEDIA, "pause"], timeout=5)
                self.hushed_here = "video"
        elif not on and self.hushed_here:
            if self.hushed_here == "video":
                self.video_play()
            elif self.hushed_here == "key":
                subprocess.run([MEDIA, "play"], timeout=5)
            elif (self.here("play") or {"problem": 1}).get("problem"):
                subprocess.run([MEDIA, "wake", "com.spotify.client"], timeout=7, stdout=subprocess.DEVNULL)
            self.hushed_here = False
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
        # Something that talks was paused just now: the app throws away what the microphone heard of it.
        return {"paused": self.hushed_here} if on and not before and self.hushed_here in ("video", "key", "talk") else {}

    def only_here(self):
        """Something starts on this phone: the main phone's music stops, and unhush mustn't bring it back."""
        playing, self.hushed, self.hushed_here = self.now.get("state") == "playing", False, False
        if playing and "pause" in self.now.get("accepts", []):
            try:
                self.press("pause")
            except (OSError, ValueError, AttributeError):
                pass
        self.on_here = True
        board.bump()
        return {}

    def stop_starting(self):
        """The driver said something else while YouTube or Audible was still being opened: give that up."""
        try:
            pid = int((env_file.parent / "work" / "starting.pid").read_text())
            args = subprocess.run(["ps", "-p", str(pid), "-o", "args="], capture_output=True, text=True, timeout=3).stdout
            if "music.py" in args:   # the number may belong to something else by now
                os.kill(pid, signal.SIGTERM)
                self.hushed_here = False
                print("stopped what was starting", flush=True)
        except (OSError, ValueError, subprocess.TimeoutExpired):
            pass
        return {}

    def do(self, what):
        if what == "only-here":
            return self.only_here()
        if what in ("held:up", "held:left", "held:right"):   # where YouTube's small window lies depends on it
            try:
                (env_file.parent / "work" / "phone-held").write_text(what[5:])
            except OSError:
                pass
            return {}
        if what == "stop-starting":
            return self.stop_starting()
        if what == "quiet":
            mouth.quiet()
            return {}
        if what == "hold":
            mouth.wait()
            return {}
        if what in ("hush", "unhush"):
            return self.hush(what == "hush")
        if what == "status":
            return self.shown() or {"problem": "the main phone's music link isn't connected"}
        if what.startswith("mine:"):   # a button in the Car app, for music that plays on this phone
            what = what[5:]
            if what not in ("play", "pause", "next", "previous"):
                return {"problem": "unknown"}
            self.hushed_here = False
            if what == "play" and "youtube" in self.mine().get("app", ""):
                threading.Thread(target=self.video_play, daemon=True).start()   # takes several seconds, longer when it has to open the video again
                return {}
            done = self.here(what)
            if not done:   # another app than Spotify: the ordinary media keys
                subprocess.run([MEDIA, what], timeout=5)
            return done or {}
        if self.hushed_here and what in ("play", "pause"):
            self.hushed_here = what == "play"
            return {"app": "Spotify", "where": "the car phone", "state": "playing" if what == "play" else "paused"}
        if what in ("play", "pause", "next", "previous"):
            done = self.here(what)
            if done:
                return done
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
            threading.Thread(target=self.keep_book, daemon=True).start()
        self.people = {}   # name -> numbers, from the main phone's contacts
        try:
            self.people = json.loads(self.BOOK.read_text())
        except (OSError, ValueError):
            pass
        self.wechat = []   # messages from WeChat's notifications, kept in memory only
        if PHONE_CLAUDE and os.path.exists(BTNOTES):
            threading.Thread(target=self.watch_wechat, daemon=True).start()

    BOOK = env_file.parent / "contacts.json"   # outside Claude's own folder; it gets to see only the matches it asks for

    def sync(self):
        """Fetch the main phone's contacts over Bluetooth, as a car does. They stay on this phone."""
        got = self.run("contacts")
        if got.get("problem"):
            return got
        people = {}
        for card in re.sub(r"\r?\n[ \t]", "", got.get("cards", "")).split("BEGIN:VCARD")[1:]:
            name = re.search(r"^(?:\w+\.)?FN[^:\n]*:(.*)$", card, re.M)
            name = re.sub(r"\\(.)", r"\1", name[1]).strip() if name else ""
            numbers = []
            for about, number in re.findall(r"^(?:\w+\.)?TEL([^:\n]*):(.*)$", card, re.M):
                kind, number = re.search(r"CELL|IPHONE|HOME|WORK|MAIN", about, re.I), re.sub(r"[^\d+]", "", number)
                if number:
                    numbers.append(f"{kind[0].lower() if kind else 'other'}: {number}")
            if name and numbers:
                people[name] = list(dict.fromkeys(people.get(name, []) + numbers))
        if people:
            self.people = people
            self.BOOK.touch(mode=0o600)
            self.BOOK.write_text(json.dumps(people, ensure_ascii=False))
        print("contacts:", len(people), flush=True)
        return {"contacts": len(people)}

    def keep_book(self):
        """Fresh contacts once a day; while the main phone shares none, look again every few minutes."""
        while True:
            time.sleep(20)
            fresh = self.people and self.BOOK.exists() and time.time() - self.BOOK.stat().st_mtime < 86400
            if self.linked and not fresh and self.call["state"] == "no call" and self.sync().get("problem"):
                time.sleep(160)

    def find(self, who):
        """Contacts whose name matches or sounds alike, best first."""
        import difflib
        if not self.people:
            problem = self.sync().get("problem")
            if problem:
                return {"problem": problem}
        plain = lambda t: re.sub(r"[^\w ]", "", t.lower()).strip()
        want = plain(who)
        def score(name):
            has = plain(name)
            if want == has:
                return 1.0
            words = [difflib.SequenceMatcher(None, w, h).ratio() for w in want.split() for h in has.split()]
            each = [max(words[i:i + len(has.split())], default=0) for i in range(0, len(words), max(1, len(has.split())))]
            return max(sum(each) / len(each) * 0.95 if each else 0, difflib.SequenceMatcher(None, want, has).ratio())
        best = sorted(((score(n), n) for n in self.people), reverse=True)[:5]
        return {"matches": [{"name": n, "numbers": self.people[n]} for points, n in best if points > 0.72]} if want else {"problem": "say who"}

    def heard(self, words):
        self.turn, self.words, self.dialed = self.turn + 1, words, False
        # A draft only waits for the very next thing the driver says. One that lingered sent every later "play ..." the slow way, through Claude.
        if self.draft and (self.turn - self.draft["turn"] > 2 or time.time() - self.draft["at"] > 180 or for_siri(words)):
            self.draft = None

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
        return {"call": "", "text": "Sent.", "siri": "I asked Siri on your phone, but I can't see whether it went through."}[d["kind"]]

    def stay(self):
        """Keep the hands-free link to the main phone, and start it again whenever it drops."""
        while True:
            began = time.time()
            try:
                self.proc = subprocess.Popen([BTPHONE, "serve"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                                             start_new_session=True)   # outlives a restart of the brain just long enough to hang up its line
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

    def person(self, number):
        """The name for a number, from the contacts or from people.md, which holds lines like "Sam: 555 010 0199"."""
        digits = re.sub(r"\D", "", number)[-10:]
        for name, numbers in self.people.items() if len(digits) >= 7 else ():
            if any(re.sub(r"\D", "", n).endswith(digits) for n in numbers):
                return name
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
        if what == "draft-siri" and re.search(r"\b(we ?chat|weixin)\b", " ".join(args), re.I):
            return {"problem": "sending and calling on WeChat is turned off here; offer a normal text or call instead"}
        if what == "draft-siri" and args:
            self.draft = {"kind": "siri", "message": " ".join(args).strip(), "turn": self.turn, "at": time.time()}
            return {"draft": {"to_siri": self.draft["message"]}, "next": "say who it is for and the message, ask, and stop"}
        if what == "find":
            return self.find(" ".join(args))
        if what == "sync":
            return self.sync()
        if what == "wechat":
            return {"messages": self.wechat, "note": "only what arrived since this phone connected; replying from the car is turned off; offer a normal text instead"}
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


# The Car app's settings page reads and edits the stay-awake policy through here; the staywake daemon reads the same file.
AWAKE_POLICY = str(env_file.parent / "awake-policy.json")

def awake_policy(body):
    try:
        policy = json.loads(Path(AWAKE_POLICY).read_text())
        assert isinstance(policy, dict)
    except (OSError, ValueError, AssertionError):
        policy = {}
    policy.setdefault("charging", True); policy.setdefault("wifi", []); policy.setdefault("bluetooth", []); policy.setdefault("sleepDelaySeconds", 180)
    changed = False
    if isinstance(body, dict):
        if "charging" in body:
            policy["charging"] = bool(body["charging"]); changed = True
        for key, field in (("addWifi", "wifi"), ("addBluetooth", "bluetooth")):
            v = body.get(key)
            if isinstance(v, str) and v and v not in policy[field]:
                policy[field].append(v); changed = True
        for key, field in (("removeWifi", "wifi"), ("removeBluetooth", "bluetooth")):
            v = body.get(key)
            if isinstance(v, str) and v in policy[field]:
                policy[field].remove(v); changed = True
    if changed:
        keep = {k: policy[k] for k in ("charging", "wifi", "bluetooth", "sleepDelaySeconds")}
        tmp = AWAKE_POLICY + ".tmp"
        Path(tmp).write_text(json.dumps(keep, indent=2) + "\n"); os.replace(tmp, AWAKE_POLICY)
    try:
        out = subprocess.run(["/var/jb/usr/bin/staywake", "json"], capture_output=True, timeout=8, text=True).stdout.strip()
        status = json.loads(out) if out else {}
    except (OSError, ValueError, subprocess.SubprocessError):
        status = {"charging": False, "wifi": "", "bluetooth": [], "awake": False, "reason": "can't read"}
    status["policy"] = {"charging": policy["charging"], "wifi": policy["wifi"], "bluetooth": policy["bluetooth"]}
    return status


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):   # Claude Code asks whether /mcp also streams; it doesn't
        self.send_error(405)

    def do_POST(self):
        sent = self.headers.get("Authorization", "")
        if not hmac.compare_digest(sent.encode(), f"Bearer {TOKEN}".encode()):
            return self.send_error(401)
        try:
            size = int(self.headers.get("Content-Length", 0))
            if self.path not in ("/ask", "/speak", "/hear", "/music", "/phone", "/state", "/settings", "/awake", "/mcp") or not 0 < size < (300000 if self.path in ("/hear", "/mcp") else 20000):
                return self.send_error(400)
            body = json.loads(self.rfile.read(size))
            if self.path == "/mcp":
                reply = commands.answer(body) if PHONE_CLAUDE and isinstance(body, dict) else None
                answer = json.dumps(reply).encode() if reply else b""
                self.send_response(200 if reply else 202)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(answer)))
                self.end_headers()
                self.wfile.write(answer)
                return
            if self.path == "/awake":
                answer = json.dumps(awake_policy(body)).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(answer)))
                self.end_headers()
                self.wfile.write(answer)
                return
            if self.path in ("/music", "/phone", "/state", "/settings"):
                changed = settings.change(body).keys() if self.path == "/settings" else ()
                if {"voice", "pace", "humor"} & set(changed):
                    threading.Thread(target=make_voices, daemon=True).start()
                if "humor" in changed:   # start Claude again with the new tone now, not when the driver asks something
                    threading.Thread(target=rewarm, daemon=True).start()
                answer = json.dumps(settings.shown() if self.path == "/settings" else
                                    board.wait(body.get("seen")) if self.path == "/state" else
                                    music.do(str(body.get("do", "status"))) if self.path == "/music" else
                                    phone.do(str(body.get("do", "")), [str(a) for a in body.get("args", [])])).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(answer)))
                self.end_headers()
                self.wfile.write(answer)
                return
            if self.path == "/hear":
                began, text = time.time(), ""
                try:
                    text = hear_better(base64.b64decode(body["audio"]))
                except (OSError, KeyError, ValueError, http.client.HTTPException) as error:
                    print("hearing error:", type(error).__name__, str(error)[:80], flush=True)
                print(f"heard online in {time.time() - began:.2f}s", flush=True)
                answer = json.dumps({"text": text}).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(answer)))
                self.end_headers()
                self.wfile.write(answer)
                return
            if self.path == "/speak":   # a spoken turn, or a voice being tried out on the settings page: no Claude
                try:
                    voice, pace = body.get("voice"), body.get("pace", settings.now["pace"])
                    audio = said_by(voice, pace, str(body["text"])[:300]) if voice in Settings.VOICES and pace in Settings.PACES else speech(str(body["text"])[:300])
                except OSError:
                    return self.send_error(502)
                self.send_response(200)
                self.send_header("Content-Length", str(len(audio)))
                self.end_headers()
                self.wfile.write(audio)
                return
            if PHONE_CLAUDE:
                hear(str(body["text"]))
            body["text"] = mend(str(body["text"]))
            prompt = str(body["text"])[:1000]
            phone.heard(prompt)
            if not LINES_SERIOUS.search(prompt):
                prompt = f"{HUMOR[settings.now['humor']]['nudge']}\n{prompt}"
            if body.get("during"):
                prompt = f"(They asked this while you were still working on: {str(body['during'])[:200]}. Answer this first, then finish that if it still matters.)\n{prompt}"
            if phone.did and not phone.draft:
                prompt, phone.did = f"(Already done just before this: {phone.did})\n{prompt}", ""
            prompt = f"(Now: {time.strftime('%A %B %d %Y, %I:%M %p')})\n{prompt}"
            if link.facts():
                prompt = f"({link.facts()})\n{prompt}"
            if body.get("reply"):
                prompt = f"(Heard right after your question, without the wake word)\n{prompt}"
            if body.get("trip"):
                prompt = f"(Driving now: {str(body['trip'])[:300]})\n{prompt}"
            if body.get("location"):
                prompt = f"(Car location lat,lon: {str(body['location'])[:60]}; area: {str(body.get('area') or 'unknown')[:80]})\n{prompt}"
            pumps = pump_prices(str(body["text"]), body.get("location"))
            if pumps:
                prompt = f"(Live pump prices near the car, cheapest first:\n{pumps})\n{prompt}"
            prices = market_prices(str(body["text"]))
            if prices:
                prompt = f"(Market prices just fetched, answer from these and add no other market facts:\n{prices})\n{prompt}"
            news = headlines(str(body["text"]))
            if news:
                prompt = f"(Today's headlines, just fetched from BBC and NPR. Pick the two or three that matter most and tell them in your own words; no search needed:\n{news})\n{prompt}"
            if body.get("nearby"):
                prompt = f"(Nearby now, from the phone's map, straight-line distance:\n{str(body['nearby'])[:1500]})\n{prompt}"
        except (ValueError, KeyError, TypeError):
            return self.send_error(400)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        if PHONE_CLAUDE:
            music.stop_starting()
        wish = for_siri(str(body["text"])) if PHONE_CLAUDE and not phone.draft else None
        if wish:
            try:
                direct_first = re.search(r" on spotify$", wish, re.I) and (env_file.parent / "spotify.json").exists()
                here_first = os.path.exists("/var/jb/usr/bin/look") and re.search(r"(youtube|audible)$", wish, re.I)
                label = "Starting Spotify" if direct_first else f"Starting {'YouTube' if 'youtube' in wish.lower() else 'your book'}" if here_first else "Asking your phone"
                self.wfile.write(json.dumps({"t": "status", "v": label}).encode() + b"\n")
                self.wfile.flush()
                if here_first or direct_first:   # starting takes a while, and silence made the driver ask again, which stopped the first try
                    kind = "start_dj" if "my DJ" in wish else "start_song" if direct_first else "start_book" if here_first[1].lower() == "audible" else "start_video"
                    line = aside(kind, wish=wish)
                    line["t"] = "start"
                    mouth.says(line)
                    self.wfile.write(json.dumps(line).encode() + b"\n")
                    self.wfile.flush()
                print("asked:", wish[:120], flush=True)   # which words reached the music apps, for when the wrong thing plays
                direct = on_this_phone(wish) or spotify(wish)
                unsure = (direct or {}).get("unsure")   # no good match there: Claude picks the app, or asks
                got = direct or phone.siri(wish)
                phone.did = f"{'started on the car phone' if direct else 'asked Siri on the main phone'}: {wish}"
                now, answer = got.get("now") or {}, ""
                if got.get("problem"):
                    answer = got["problem"][0].upper() + got["problem"][1:] + "."
                elif not direct and wish.startswith(("Play", "Shuffle")) and now.get("state") != "playing":
                    answer = "Your phone didn't start it. Check that it's unlocked and close by."
                if unsure:
                    phone.did = ""
                for event in [] if unsure else ([spoken(answer)] if answer else []) + [{"t": "done", "v": "siri"}]:
                    self.wfile.write(json.dumps(event).encode() + b"\n")
            except OSError:
                return print("the driver moved on", flush=True)
            if not unsure:
                return print("started directly" if direct else "asked siri", flush=True)
            print("no good match, over to Claude", flush=True)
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
                link.look()
                for event in (spoken(OFFLINE if link.phone_here() else NO_PHONE), {"t": "done", "v": "offline"}):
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
                for event in events(prompt, str(body["text"])):
                    out.put(event)
                out.put({"t": "done", "v": ""})   # nobody reads this one when the answer was already over
            except Replaced:
                out.put({"t": "replaced", "v": ""})
            except (RuntimeError, OSError, ValueError) as error:
                if claude.dropped:
                    return out.put({"t": "replaced", "v": ""})
                print("brain error:", type(error).__name__, str(error)[:200], flush=True)
                out.put({"t": "error", "v": "Claude did not answer"})
            finally:
                claude.lock.release()

        command = re.search(r"\b(call|text|message|send|tell|navigate|directions|take me|remind|stop|cancel|thanks?|thank you)\b", str(body["text"]), re.I)

        def first_line():
            words = str(body["text"])[:300]
            if command and not re.search(LINES["serious"]["when"], words, re.I):
                return
            line = line_about(words) or quip(words)
            if line:
                out.put({**line, "t": "wait", "quip": True})

        threading.Thread(target=produce, daemon=True).start()
        if not body.get("reply") and settings.now["quips"] and not (prices or news or pumps):   # with the facts at hand the answer comes just as fast
            threading.Thread(target=first_line, daemon=True).start()
        quipped = updated = False
        try:
            while True:
                try:
                    event = out.get(timeout=2.5 if not (first or waits or quipped) else 12)
                except queue.Empty:
                    # One friendly line, one update, then quiet: the same words every few seconds sound like a machine that is stuck.
                    if first:
                        continue
                    if time.time() - began > PATIENCE:
                        print(f"  gave up after {time.time() - began:.0f}s", flush=True)
                        claude.interrupt()
                        for event in (aside("late", str(body["text"])), {"t": "done", "v": "late"}):
                            self.wfile.write(json.dumps(event).encode() + b"\n")
                        return
                    if not (waits or quipped):
                        event = {**(spoken(CHECKING) if command or not settings.now["quips"] or LINES_SERIOUS.search(str(body["text"])) else line_about("", "anything")), "t": "wait"}   # "that's a shower thought" is no reply to "take me to Walmart"
                    elif not updated:
                        updated, event = True, {**(spoken(SLOW_WAIT) if link.slow() else aside("waiting", str(body["text"]))), "t": "wait"}
                    else:
                        continue
                    waits += 1
                event = event if isinstance(event, dict) else event.result()
                if event.pop("quip", False):
                    if first or waits or quipped:   # the answer was quicker
                        continue
                    quipped = True
                    print(f"  {time.time() - began:.1f}s first line", flush=True)
                elif event["t"] == "say" and event["v"] == CHECKING:   # only when nothing friendlier is on its way
                    continue
                if phone.dialed and event["t"] in ("say", "wait"):   # the call screen says it; words now would talk over the call or come after it
                    event = {"t": "calling", "v": ""}
                mouth.says(event)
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


def rewarm():
    for one in (claude, quipper):
        with one.lock:
            one.warm()


def make_voices():
    """The lines said often, in the voice chosen now. On the phone it goes slowly and stops as soon as another voice is chosen, so it never holds up an answer."""
    if not CONF.get("AZURE_SPEECH_KEY", "").strip():
        return
    chosen = lambda: tuple(settings.now[k] for k in ("voice", "pace", "humor"))
    mine, made = chosen(), 0
    SAVED.mkdir(exist_ok=True)
    for text in [CHECKING, *(v["plain"] for v in LINES.values() if "plain" in v), *banter.lines("Play my book"), "Directions are off.", SLOW_WAIT, LOST, OFFLINE, NO_PHONE, "Starting directions.", *(s for topic in LINES for s in lines_for(topic))]:
        if saved(text).exists():
            continue
        while PHONE_CLAUDE and claude.lock.locked():
            time.sleep(1)
        try:
            sound = said_by(*mine[:2], text)
        except (OSError, http.client.HTTPException):
            time.sleep(5)
            continue
        if mine != chosen():
            return
        part = saved(text).with_suffix(".part")
        part.write_bytes(sound)
        part.rename(saved(text))
        made += 1
    print(made, "voices made", flush=True)


if __name__ == "__main__" and sys.argv[1:] == ["voices"]:   # run once on a computer: makes the voice for every line said often
    make_voices()
    print(len(list(SAVED.glob("*.mp3"))), "voices ready")
elif __name__ == "__main__":
    pool, commands = ThreadPoolExecutor(6), Commands() if PHONE_CLAUDE else None
    claude, quipper = Claude(), Claude(QUICK_LINE)
    board = Board()
    music, phone = Music(), Phone()
    server = ThreadingHTTPServer((HOST, PORT), Handler)   # listening before Claude starts, which asks it for the command tool
    threading.Thread(target=lambda: (claude.warm(), quipper.warm()), daemon=True).start()
    threading.Thread(target=make_voices, daemon=True).start() if PHONE_CLAUDE else None
    pool.submit(spoken, CHECKING)
    pool.submit(spoken, LOST)
    server.serve_forever()
