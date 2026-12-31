#!/usr/bin/env python3
"""Music on the main phone, from the command line. Claude uses this in the car.

Any app, over Bluetooth:  music.py now | resume | pause | next | previous | volume_up | volume_down | history [days]
Spotify, by name:         music.py any "whatever the driver said" (picks a playlist, artist, album or song) | dj (Spotify's AI DJ)
                          music.py song "title artist" | album "..." | artist "..." | playlist "..." | queue "title artist"
                          music.py podcast "show" ["what it's about"]   the episode they were in the middle of, or the newest, or the best match
                          music.py episodes "show" ["what it's about"]  only lists them, with a link for each; then: music.py link <spotify:...>
YouTube, on the car phone: music.py youtube "what to watch"   plays the best match in a small window over the dashboard
Audible, on the car phone: music.py book "harry potter"   a book they own, from where they stopped | music.py book   the last one again
                          music.py recent | top [short|medium|long] | playlists | shows | devices
Setup, on a computer:     music.py login
"""
import base64, difflib, glob, gzip, hashlib, http.server, json, os, re, secrets, signal, subprocess, sys, time, urllib.error, urllib.parse, urllib.request, webbrowser
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CONF = dict(l.split("=", 1) for l in (ROOT / ".env").read_text().splitlines() if "=" in l and not l.startswith("#"))
CLIENT = CONF.get("SPOTIFY_CLIENT_ID", "").strip()
SAVED, HISTORY = ROOT / "spotify.json", ROOT / "work" / "listening.jsonl"
DJ = "spotify:playlist:37i9dQZF1EYkqdzj48dyYq"
TOOLS = "/var/jb/usr/bin/"                   # openapp and awake, on a jailbroken car phone
HERE = ROOT / "work" / "spotify-here"        # the Spotify device id of the car phone's own app, learned the first time it wakes
STARTING = ROOT / "work" / "starting.pid"    # the script that is opening YouTube or Audible right now
RETURN_TO = "http://127.0.0.1:8793/callback"
SCOPES = ("user-read-playback-state user-modify-playback-state user-read-currently-playing user-read-recently-played "
          "user-top-read user-library-read playlist-read-private user-read-playback-position")   # the last one: how far into each podcast episode


def save(token):
    token["until"] = time.time() + token["expires_in"] - 60
    fresh = SAVED.with_suffix(".new")
    fd = os.open(fresh, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(token, f)
    fresh.replace(SAVED)
    return token


def token_request(**form):
    data = urllib.parse.urlencode({**form, "client_id": CLIENT}).encode()
    with urllib.request.urlopen("https://accounts.spotify.com/api/token", data, timeout=10) as r:
        return json.load(r)


def access():
    if not CLIENT or not SAVED.exists():
        sys.exit("Spotify isn't connected yet. Only the any-app controls work.")
    token = json.loads(SAVED.read_text())
    if token["until"] < time.time():
        # Spotify may replace the refresh token, and then the old one stops working.
        token = save({**token, **token_request(grant_type="refresh_token", refresh_token=token["refresh_token"])})
    return token["access_token"]


def unpacked(r):
    """The internet comes over Bluetooth, which is slow. Compressed, 50 podcast episodes take 1 second instead of 14."""
    data = r.read()
    return gzip.decompress(data) if r.headers.get("Content-Encoding") == "gzip" else data


def api(method, path, body=None, **query):
    url = "https://api.spotify.com/v1" + path + ("?" + urllib.parse.urlencode(query) if query else "")
    data = json.dumps(body).encode() if body is not None else (b"" if method != "GET" else None)
    request = urllib.request.Request(url, data, {"Authorization": "Bearer " + access(), "Content-Type": "application/json", "Accept-Encoding": "gzip"}, method=method)
    try:
        with urllib.request.urlopen(request, timeout=10) as r:
            text = unpacked(r)
            return json.loads(text) if text.strip()[:1] in (b"{", b"[") else {}
    except urllib.error.HTTPError as e:
        try:
            why = json.loads(unpacked(e))["error"]
        except (OSError, ValueError, KeyError, TypeError):
            why = {}
        sys.exit(f"Spotify said no ({e.code}): {why.get('reason') or why.get('message') or 'unknown'}")


def installed():
    return os.path.exists(TOOLS + "awake") and bool(glob.glob("/var/containers/Bundle/Application/*/Spotify.app"))


def here():
    """Spotify on the car phone itself, running behind the dashboard. None when this phone has no Spotify app or isn't jailbroken.

    iOS freezes a background app and refuses to let one start sound. `awake` asks iOS to treat Spotify as visible, which lifts both."""
    if not installed():
        return None
    known = HERE.read_text().strip() if HERE.exists() else ""
    listed = lambda: [d for d in api("GET", "/me/player/devices")["devices"] if d.get("id")]
    before = listed()
    hit = next((d for d in before if d["id"] == known), None)
    if hit:
        return hit
    quiet = {"stdout": subprocess.DEVNULL, "stderr": subprocess.DEVNULL}
    seen = {d["id"] for d in before}
    running = "/Spotify.app/Spotify" in subprocess.run(["ps", "-ax", "-o", "args"], capture_output=True, text=True).stdout   # no shell: this phone has none at /bin/sh
    for fresh in ((True,) if running and known else (False, True)):
        if fresh:   # it runs but Spotify's servers have lost it, for example after the internet moved from Wi-Fi to Bluetooth: start it again
            subprocess.run(["killall", "Spotify"], **quiet)
            time.sleep(0.5)
        subprocess.run([TOOLS + "openapp", "behind", "com.spotify.client"], timeout=12, **quiet)
        time.sleep(0.8)
        subprocess.run(["killall", "awake"], **quiet)   # one left from an earlier run may hold a Spotify that has since quit
        subprocess.Popen([TOOLS + "awake", "com.spotify.client"], start_new_session=True, **quiet)
        for _ in range(16 if fresh else 5):
            time.sleep(0.7)
            now = listed()
            hit = next((d for d in now if d["id"] == known), None) or (None if known else next((d for d in now if d["id"] not in seen), None))
            if hit:
                if not known:
                    HERE.parent.mkdir(exist_ok=True)
                    HERE.write_text(hit["id"])
                return hit
    return None


def only_here():
    """Sound is about to start on the car phone, so the main phone's stops, and doesn't come back when the talking ends."""
    try:
        bluetooth("only-here")
    except (OSError, ValueError):
        pass


def let_it_finish():
    """Called right before anything starts to sound: Claude may still be in the middle of a sentence. Everything slow is done before this."""
    if os.path.exists(TOOLS + "media"):
        try:
            bluetooth("hold")
        except (OSError, ValueError):
            pass


def stoppable():
    """YouTube and Audible take a while to start. The brain stops this script when the driver says something else meanwhile."""
    def stop(*_):
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        tool("media", "pause")   # a paused video doesn't follow the dashboard as a small window
        sys.exit("Stopped, the driver asked for something else.")
    signal.signal(signal.SIGTERM, stop)
    STARTING.parent.mkdir(exist_ok=True)
    STARTING.write_text(str(os.getpid()))


def device(wake=True):
    """The car phone's own Spotify when it has one, else the main phone, or whatever is already playing."""
    mine = here() if wake else None
    if mine:
        only_here()
        return {**mine, "name": "the car phone"}
    if wake and installed():   # never start it on the main phone instead: the sound would come out of the wrong phone
        sys.exit("Spotify on the car phone isn't answering. Try again in a moment.")
    found = [d for d in api("GET", "/me/player/devices")["devices"] if d.get("id") and not d.get("is_restricted")]
    best = sorted(found, key=lambda d: (d["type"] != "Smartphone", not d["is_active"]))
    if not best and wake:   # Spotify forgets a phone whose app has gone to sleep; pressing play over Bluetooth wakes the last music app
        try:
            bluetooth("play")
            time.sleep(1.5)
        except OSError:
            pass
        return device(wake=False)
    if not best:
        sys.exit("Spotify is asleep on the main phone. Open it there once, then try again.")
    return best[0]


def what(hit):
    """A song plays inside its album, so "next" and "previous" have somewhere to go."""
    if ":track:" not in hit["uri"]:
        return {"context_uri": hit["uri"]}
    album = (hit.get("album") or {}).get("uri")
    return {"context_uri": album, "offset": {"uri": hit["uri"]}} if album else {"uris": [hit["uri"]]}


def name(item):
    return item["name"] + (" by " + ", ".join(a["name"] for a in item["artists"]) if item.get("artists") else "")


def find(kind, words):
    items = [i for i in api("GET", "/search", q=words, type=kind, limit=5)[kind + "s"]["items"] if i]
    return items[0] if items else sys.exit(f"No {kind} found for {words}")


def play(kind, words):
    if kind == "playlist":   # the driver's own playlists first
        mine = [p for p in api("GET", "/me/playlists", limit=50)["items"] if p]
        hit = next((p for p in mine if words.lower() in p["name"].lower()), None) or find(kind, words)
    else:
        hit = find(kind, words)
    where = device()
    let_it_finish()
    api("PUT", "/me/player/play", what(hit), device_id=where["id"])
    print("Playing", name(hit), "on", where["name"])


def start(body, label):
    where = device()
    let_it_finish()
    api("PUT", "/me/player/play", body, device_id=where["id"])
    print("Playing", label, "on", where["name"])


def plain(text):
    return re.sub(r"[^\w ]", "", re.sub(r"^(the|my|some) ", "", text.lower())).strip()


def close(words, item):
    """Whether a search result has at least half the words that were asked for, give or take a letter or two."""
    small = {"the", "a", "an", "by", "of", "and", "my", "song", "album", "playlist", "songs", "music", "from", "to", "in", "on", "feat"}
    want = [w for w in plain(words).split() if w not in small]
    has = plain(" ".join([item.get("name", ""), *(a["name"] for a in item.get("artists") or []), (item.get("album") or {}).get("name", "")])).split()
    return not want or sum(bool(difflib.get_close_matches(w, has, 1, 0.75)) for w in want) * 2 >= len(want)


def pick(words):
    """What someone most likely means by "play X": their own playlist, an artist, an album they called an album, or a song."""
    want = plain(words)
    for p in api("GET", "/me/playlists", limit=50)["items"]:
        if p and plain(p["name"]) and plain(p["name"]) in (want, re.sub(r" playlist$", "", want)):
            return p
    found = api("GET", "/search", q=re.sub(r"\b(album|playlist)\b", "", words).strip() or words, type="track,artist,album,playlist", limit=5)
    first = {k: next((i for i in found.get(k + "s", {}).get("items", []) if i), None) for k in ("track", "artist", "album", "playlist")}
    for kind in ("album", "playlist"):
        if re.search(rf"\b{kind}\b", want) and first[kind]:
            return first[kind]
    if first["artist"] and plain(first["artist"]["name"]) == want:
        return first["artist"]
    hit = next((first[k] for k in ("track", "playlist") if first[k] and close(words, first[k])), None)
    return hit or sys.exit(f"Not sure: Spotify has nothing that matches {words}")


def episodes(show_words, about=""):
    """A show's episodes, best first: the ones that match `about`, else the one left unfinished, else the newest."""
    want = plain(re.sub(r"\b(podcast|show)\b", "", show_words.lower()))
    with ThreadPoolExecutor(2) as pool:   # both at once: each round trip over Bluetooth costs a second
        followed, best = pool.submit(api, "GET", "/me/shows", limit=50), pool.submit(find, "show", show_words)
        show = next((i["show"] for i in followed.result()["items"] if i and i.get("show") and want and want in plain(i["show"]["name"])), None) or best.result()
    def page(n, size=50):
        return [e for e in api("GET", f"/shows/{show['id']}/episodes", limit=size, offset=n * size)["items"] if e]
    if about:   # look through the 150 newest, all at once
        with ThreadPoolExecutor(3) as pool:
            found = [e for batch in pool.map(page, range(3)) for e in batch]
    else:
        found = page(0, 20)
    words = [w for w in plain(about).split() if len(w) > 2 and w not in ("the", "for", "and", "about", "with", "from", "episode", "podcast", "one", "talking")]
    def score(e):
        title, text = plain(e["name"]), plain(e.get("description") or "")
        return sum(3 * (w in title) + (w in text) for w in words)
    def unfinished(e):
        at = e.get("resume_point") or {}
        return at.get("resume_position_ms", 0) > 30000 and not at.get("fully_played")
    if words:
        found = sorted([e for e in found if score(e)], key=score, reverse=True)
    else:
        found = sorted(found, key=unfinished, reverse=True)   # stable: newest first within each group
    return show, found


def heard(e):
    at = e.get("resume_point") or {}
    if at.get("fully_played"):
        return "finished"
    part = at.get("resume_position_ms", 0) / max(e.get("duration_ms") or 1, 1)
    return f"{round(part * 100)}% heard" if part > 0.01 else "not started"


CAR, AUDIBLE = "local.car.assistant", "com.audible.iphone"
HELD = ROOT / "work" / "phone-held"          # up, right or left, kept by the brain
VIDEO = ROOT / "work" / "youtube-now.json"   # the video this started last
BOOKS = ROOT / "work" / "audible-books.json"   # which books turned out to be theirs, so the next time is quick


def tool(name, *args, wait=20):
    return subprocess.run([TOOLS + name, *args], capture_output=True, text=True, timeout=wait).stdout


def playing_here():
    try:
        return json.loads(tool("media", "now") or "{}")
    except ValueError:
        return {}


def on_screen():
    """What the car phone's screen says: (x, y, text) for each piece of text."""
    return [(float(p[0]), float(p[1]), p[2]) for p in (line.split(" ", 2) for line in tool("look").splitlines()) if len(p) == 3]


def wait_for_book(seconds=12):
    for _ in range(int(seconds * 2)):
        now = playing_here()
        if now.get("playing") and AUDIBLE in now.get("app", ""):
            return now
        time.sleep(0.5)
    return None


def last_book():
    """Carry on with whatever Audible had loaded. Its small player at the bottom shows "2h 8m left" with a play button beside it."""
    now = playing_here()
    if AUDIBLE in now.get("app", "") and now.get("title"):
        let_it_finish()
        tool("media", "play")
        return wait_for_book(6)
    # Hidden first: start it behind the dashboard, let it run there, and send the play key straight to it.
    quiet = {"stdout": subprocess.DEVNULL, "stderr": subprocess.DEVNULL}
    tool("openapp", "behind", AUDIBLE)
    time.sleep(1)
    subprocess.Popen([TOOLS + "awake", AUDIBLE, "900"], start_new_session=True, **quiet)
    for _ in range(3):
        time.sleep(2)
        let_it_finish()
        tool("media", "wake", AUDIBLE)
        now = wait_for_book(2.5)
        if now:
            return now
    tool("openapp", AUDIBLE)   # else on screen, pressing its own button
    for _ in range(6):
        time.sleep(1)
        seen = on_screen()
        later = next(((x, y) for x, y, t in seen if t.strip().lower() == "not now"), None)
        if later:   # Audible asking to send notifications, in front of everything
            tool("tap", str(later[0]), str(later[1]))
            continue
        bar = next((y for _, y, t in seen if re.search(r"\d+[hm] .*left$|^\d+[hms] left$", t.strip()) and y > 0.6), None)
        if bar:
            tool("tap", "0.904", str(round(bar - 0.013, 3)))
            return wait_for_book()
    return None


def book(words):
    """Audible has no remote control and its library screen crashes on older phones. So: carry on with the loaded book when it is the
    one they mean; else look the name up in Audible's public catalog, open each match's own page in the app, and press Play on the
    first one that is theirs ("View in Library" shows). Never presses anything else there: other books' pages have buttons that buy."""
    if not os.path.exists(TOOLS + "look") or not glob.glob("/var/containers/Bundle/Application/*/Audible.app"):
        sys.exit("Audible isn't on the car phone.")
    known = json.loads(BOOKS.read_text()) if BOOKS.exists() else {}
    want = plain(words).split()
    fits = lambda title: all(w in plain(title) for w in want)
    said = lambda now: print(f"Playing {now.get('album') or 'the book'}, {now.get('title', '')}".rstrip(", "))
    try:
        mine = [{"asin": a, "title": b["title"]} for a, b in known.items() if b.get("mine") and want and fits(b["title"])]
        if not mine:
            now = last_book()
            if now and (not want or fits(now.get("album", "") + " " + now.get("title", ""))):
                return said(now)
            if now:
                tool("media", "pause")
            if not want:
                sys.exit("Audible has no book loaded. Say which one.")
            url = "https://api.audible.com/1.0/catalog/products?" + urllib.parse.urlencode({"keywords": words, "num_results": 25, "response_groups": "product_desc"})
            with urllib.request.urlopen(url, timeout=12) as r:
                found = [m for m in json.load(r).get("products", []) if m.get("asin") and m.get("title")]
            mine = sorted((m for m in found if known.get(m["asin"], {}).get("mine") is not False), key=lambda m: not fits(m["title"]))[:8]
        for m in mine:
            tool("openapp", AUDIBLE, "audible://view?section=current&pageType=pdp&asin=" + m["asin"])
            theirs, misses = None, 0
            while theirs is None and misses < 6:
                time.sleep(0.7)
                seen = on_screen()
                text = " ".join(t for _, _, t in seen)
                if re.search(r"in Librar", text):
                    theirs = True
                elif "Audiobook" in text or "NARRATED" in text:   # the page is up, and after a second look still offers no library link
                    misses += 2
                    theirs = False if misses >= 4 else None
                else:
                    misses += 1
            if theirs is None:
                continue
            known[m["asin"]] = {"title": m["title"], "mine": theirs}
            if not theirs:
                continue
            button = next(((x, y) for x, y, t in seen if re.sub(r"[^a-z]", "", t.lower()) == "play"), None)
            if button:
                let_it_finish()
                tool("tap", str(button[0]), str(button[1]))
            now = wait_for_book()
            if now:
                return said(now)
            sys.exit(f"{m['title']} is theirs but didn't start. The internet link may be slow.")
        sys.exit(f"No book matching {words} turned up in their Audible library. They can start it once by hand; after that it is found.")
    finally:
        BOOKS.parent.mkdir(exist_ok=True)
        BOOKS.write_text(json.dumps(known))
        tool("openapp", CAR)


YOUTUBE = "com.google.ios.youtube"


def youtube_search(words):
    """YouTube's own results page carries the list as JSON, so no Google key is needed."""
    request = urllib.request.Request("https://www.youtube.com/results?" + urllib.parse.urlencode({"search_query": words}),
                                     headers={"User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", "Accept-Language": "en-US", "Accept-Encoding": "gzip"})
    with urllib.request.urlopen(request, timeout=25) as r:
        page = unpacked(r).decode("utf8", "ignore")
    found = []
    for m in re.finditer(r'"videoRenderer":\{"videoId":"([\w-]{11})".{0,1500}?"title":\{"runs":\[\{"text":"((?:[^"\\\\]|\\\\.)*)"', page):
        if m[1] not in [f[0] for f in found]:
            length = re.search(r'"lengthText":.{0,200}?"simpleText":"([\d:]+)"', page[m.start():m.start() + 6000])
            found.append((m[1], json.loads('"' + m[2] + '"'), seconds(length[1]) if length else 0))
    return found


def seconds(clock):   # "1:02:03" -> 3723
    return sum(int(n) * 60 ** i for i, n in enumerate(reversed(clock.split(":"))))


def video_position():
    """How far in the open video is, read off YouTube's own "0:04 / 3:24", since it tells iOS nothing. It often resumes an old one midway."""
    for again in (True, False):
        for _, _, t in on_screen():
            m = re.search(r"(\d+(?::\d\d)+)\s*/\s*\d+(?::\d\d)+", t)
            if m:
                return seconds(m[1])
        if again:
            tool("tap", "0.2", "0.13")   # a corner of the picture without a button: shows the time and can't pause anything
            time.sleep(0.6)
    return 0


# Where the small window can lie on an upright screen's scale, by how the phone is held: the edge that brings it back if a finger pushed
# it off the screen, and its middle, where the play button is. The top left comes first: the Car app keeps that corner free for it.
WINDOW = {"up": [("0.015 0.14", "0.373 0.145"), ("0.985 0.14", "0.627 0.145")],
          "right": [("0.72 0.015", "0.76 0.2"), ("0.72 0.985", "0.76 0.815")],
          "left": [("0.24 0.985", "0.24 0.815"), ("0.24 0.015", "0.24 0.2")]}


def turned():
    """How the phone is held: up, or which way it lies on its side. The Car app says so whenever that changes."""
    way = HELD.read_text().strip() if HELD.exists() else "up"
    return way if way in WINDOW else "up"


def youtube_resume():
    """The small window's own play button always works; the play key may not. If the window is gone (YouTube gives up after a long
    pause), open the video again."""
    running = "/YouTube.app/YouTube" in subprocess.run(["ps", "-ax", "-o", "args"], capture_output=True, text=True).stdout
    for edge, button in WINDOW[turned()] if running else []:   # no YouTube, no window to feel for
        tool("tap", *edge.split())
        for _ in range(2):   # the first tap may only bring up the buttons
            time.sleep(1.2)
            tool("tap", *button.split())
            time.sleep(0.9)
            if playing_here().get("playing"):
                return print("Playing")
    try:
        v = json.loads(VIDEO.read_text())
    except (OSError, ValueError):
        sys.exit("The video didn't start again.")
    show(v["id"], v["title"], v.get("length", 0))


def youtube(words):
    """YouTube pauses itself when it leaves the screen, unless the video is in its picture-in-picture window. So: open the video in
    front, get past any ad, make sure it plays, then bring the dashboard back, which turns the video into that small window."""
    if not os.path.exists(TOOLS + "look") or not glob.glob("/var/containers/Bundle/Application/*/YouTube.app"):
        sys.exit("YouTube isn't on the car phone.")
    only_here()   # first, so that nothing is switched back on while the video opens
    found = youtube_search(words)
    if not found:
        sys.exit(f"YouTube found nothing for {words}")
    show(*found[0])


def show(video, title, length):
    only_here()
    ad = False
    let_it_finish()   # the video plays as soon as it opens
    try:
        tool("openapp", YOUTUBE, "https://www.youtube.com/watch?v=" + video)
        clear = idle = 0
        until = time.time() + 45   # some ads can't be skipped for half a minute
        while time.time() < until:
            time.sleep(1)
            seen = on_screen()
            skip = next(((x, y) for x, y, t in seen if t.strip().lower().startswith("skip") and len(t) < 14 and y < 0.45), None)
            asks = next(((x, y) for x, y, t in seen if t.strip().lower() in ("don't allow", "dont allow", "not now", "no thanks")), None)
            if asks or skip:
                tool("tap", *map(str, asks or skip))
                clear = 0
                continue
            # Only the player's own words count: the page under it has advertisements of its own.
            ad = any(re.search(r"^Sponsored|Visit advertiser|^Ad [·•]", t) for _, y, t in seen if y < 0.4)
            if ad:
                clear = 0
                continue   # an ad that can't be skipped yet
            if playing_here().get("playing"):
                clear += 1
                if clear >= 2:
                    break
            else:
                # The player's middle: the first tap shows its buttons, the second lands on play. Then give it two seconds,
                # because a third tap on a video that has just started would pause it again.
                if idle % 4 < 2:
                    tool("tap", "0.5", "0.184")
                idle += 1
        else:
            if not ad:
                sys.exit(f"{title} opened in YouTube but didn't start playing.")
        at, since = video_position(), time.time()
    finally:
        tool("openapp", CAR)
    time.sleep(2.5)
    if not playing_here().get("playing"):
        sys.exit("YouTube won't keep a music video playing behind the dashboard. I can play the song on Spotify instead.")
    # iOS puts the window in whichever top corner it was last left. Draw it over to the left one; slowly, or it flies off the edge.
    time.sleep(1)
    (_, left), (_, right) = WINDOW[turned()]
    tool("tap", *right.split(), *left.split(), "600")
    # The window stays in sight on purpose: YouTube asks iOS to pause a video half a minute after its window is hidden, because playing
    # only the sound is what YouTube Premium sells.
    VIDEO.write_text(json.dumps({"id": video, "title": title, "length": length, "at": at, "since": since}))   # the dashboard's card: YouTube itself tells iOS nothing
    print("Playing on YouTube:", title)


def dj():
    """Spotify offers no documented way to start its AI DJ. Asking for its playlist may work; say so plainly when it doesn't."""
    start({"context_uri": DJ}, "the DJ")
    time.sleep(2.5)
    now = api("GET", "/me/player") or {}
    if not now.get("is_playing") or (now.get("context") or {}).get("uri") != DJ:
        sys.exit("Spotify doesn't let other devices start its DJ. Tap DJ on the main phone; the controls here work after that.")


def bluetooth(do):
    request = urllib.request.Request("http://127.0.0.1:%s/music" % os.environ.get("BRAIN_PORT", "8791"), json.dumps({"do": do}).encode(),
                                     {"Authorization": "Bearer " + CONF["BRAIN_TOKEN"].strip()})
    with urllib.request.urlopen(request, timeout=20) as r:
        return json.load(r)


def history(days):
    if not HISTORY.exists():
        return print("Nothing recorded yet. This list starts from when the car assistant first saw music playing.")
    since = time.time() - days * 86400
    for line in HISTORY.read_text().splitlines()[-300:]:
        e = json.loads(line)
        if e["at"] >= since:
            print(datetime.fromtimestamp(e["at"]).strftime("%a %b %d %I:%M %p"), "|", e.get("app", ""), "|", e.get("title", ""), "|", e.get("artist", ""))


def login():
    if not CLIENT:
        sys.exit("Put SPOTIFY_CLIENT_ID in .env first. Create the app at https://developer.spotify.com/dashboard with redirect URI " + RETURN_TO)
    verifier, state, got = secrets.token_urlsafe(64), secrets.token_urlsafe(16), {}
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()

    class Back(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            got.update(urllib.parse.parse_qsl(urllib.parse.urlparse(self.path).query))
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"Done. You can close this tab.")

        def log_message(self, *a):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 8793), Back)
    webbrowser.open("https://accounts.spotify.com/authorize?" + urllib.parse.urlencode({
        "client_id": CLIENT, "response_type": "code", "redirect_uri": RETURN_TO, "scope": SCOPES, "state": state,
        "code_challenge_method": "S256", "code_challenge": challenge}))
    while "state" not in got:
        server.handle_request()
    if got.get("state") != state or "code" not in got:
        sys.exit("Sign-in was refused: " + got.get("error", "wrong reply"))
    save(token_request(grant_type="authorization_code", code=got["code"], redirect_uri=RETURN_TO, code_verifier=verifier))
    print("Spotify connected.")


def main(args):
    do, words = (args[0] if args else "help"), " ".join(args[1:])
    if do in ("now", "resume", "pause", "next", "previous", "volume_up", "volume_down"):
        print(json.dumps(bluetooth({"now": "status", "resume": "play"}.get(do, do)), ensure_ascii=False))
    elif do == "history":
        history(float(words or 7))
    elif do in ("song", "album", "artist", "playlist") and words:
        play("track" if do == "song" else do, words)
    elif do == "any" and words:
        hit = pick(words)
        start(what(hit), name(hit))
    elif do == "dj":
        dj()
    elif do == "queue" and words:
        hit = find("track", words)
        api("POST", "/me/player/queue", uri=hit["uri"], device_id=device()["id"])
        print("Queued", name(hit))
    elif do in ("podcast", "episodes") and args[1:]:
        show, found = episodes(args[1], " ".join(args[2:]))
        if not found:
            sys.exit(f"Nothing in {show['name']} matches that. Try other words, or leave them out for the newest.")
        if do == "episodes":
            print(show["name"])
            for e in found[:8]:
                print(e["release_date"], "|", e["name"], "|", heard(e), "|", e["uri"])
        else:
            e, where = found[0], device()
            at = (e.get("resume_point") or {})
            let_it_finish()
            api("PUT", "/me/player/play", {"uris": [e["uri"]], "position_ms": 0 if at.get("fully_played") else at.get("resume_position_ms", 0)}, device_id=where["id"])
            print(f"Playing {show['name']}: {e['name']} ({e['release_date']}, {heard(e)}) on {where['name']}")
    elif do == "link" and words.startswith("spotify:"):
        start({"uris": [words]} if re.match(r"spotify:(track|episode):", words) else {"context_uri": words}, "it")
    elif do == "shows":
        print("; ".join(i["show"]["name"] for i in api("GET", "/me/shows", limit=50)["items"] if i and i.get("show")) or "none followed")
    elif do == "youtube" and words:
        stoppable()
        youtube(words)
    elif do == "youtube-resume":
        stoppable()
        youtube_resume()
    elif do == "open" and words.lower() in ("youtube", "spotify", "audible", "dashboard"):
        tool("openapp", {"youtube": YOUTUBE, "spotify": "com.spotify.client", "audible": AUDIBLE, "dashboard": CAR}[words.lower()])
        print("Opened", words)
    elif do == "book":
        stoppable()
        only_here()
        book(words)
    elif do == "recent":
        for i in api("GET", "/me/player/recently-played", limit=30)["items"]:
            print(i["played_at"][:16].replace("T", " "), "UTC |", name(i["track"]))
    elif do == "top":
        for kind in ("tracks", "artists"):
            print(kind + ":", "; ".join(name(i) for i in api("GET", "/me/top/" + kind, limit=10, time_range=(words or "short") + "_term")["items"]))
    elif do == "playlists":
        print("; ".join(p["name"] for p in api("GET", "/me/playlists", limit=50)["items"] if p))
    elif do == "devices":
        print("; ".join(f"{d['name']} ({d['type']}{', active' if d['is_active'] else ''})" for d in api("GET", "/me/player/devices")["devices"]) or "none")
    elif do == "login":
        login()
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
