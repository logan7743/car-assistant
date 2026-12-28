#!/usr/bin/env python3
"""Music on the main phone, from the command line. Claude uses this in the car.

Any app, over Bluetooth:  music.py now | resume | pause | next | previous | volume_up | volume_down | history [days]
Spotify, by name:         music.py any "whatever the driver said" (picks a playlist, artist, album or song) | dj (Spotify's AI DJ)
                          music.py song "title artist" | album "..." | artist "..." | playlist "..." | queue "title artist"
                          music.py recent | top [short|medium|long] | playlists | devices
Setup, on a computer:     music.py login
"""
import base64, hashlib, http.server, json, os, re, secrets, sys, time, urllib.error, urllib.parse, urllib.request, webbrowser
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CONF = dict(l.split("=", 1) for l in (ROOT / ".env").read_text().splitlines() if "=" in l and not l.startswith("#"))
CLIENT = CONF.get("SPOTIFY_CLIENT_ID", "").strip()
SAVED, HISTORY = ROOT / "spotify.json", ROOT / "work" / "listening.jsonl"
DJ = "spotify:playlist:37i9dQZF1EYkqdzj48dyYq"
RETURN_TO = "http://127.0.0.1:8793/callback"
SCOPES = ("user-read-playback-state user-modify-playback-state user-read-currently-playing user-read-recently-played "
          "user-top-read user-library-read playlist-read-private")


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


def api(method, path, body=None, **query):
    url = "https://api.spotify.com/v1" + path + ("?" + urllib.parse.urlencode(query) if query else "")
    data = json.dumps(body).encode() if body is not None else (b"" if method != "GET" else None)
    request = urllib.request.Request(url, data, {"Authorization": "Bearer " + access(), "Content-Type": "application/json"}, method=method)
    try:
        with urllib.request.urlopen(request, timeout=10) as r:
            text = r.read()
            return json.loads(text) if text.strip()[:1] in (b"{", b"[") else {}
    except urllib.error.HTTPError as e:
        try:
            why = json.load(e)["error"]
        except (ValueError, KeyError):
            why = {}
        sys.exit(f"Spotify said no ({e.code}): {why.get('reason') or why.get('message') or 'unknown'}")


def device(wake=True):
    """The main phone, or whatever is already playing."""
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
    body = {"uris": [hit["uri"]]} if kind == "track" else {"context_uri": hit["uri"]}
    api("PUT", "/me/player/play", body, device_id=where["id"])
    print("Playing", name(hit), "on", where["name"])


def start(body, label):
    where = device()
    api("PUT", "/me/player/play", body, device_id=where["id"])
    print("Playing", label, "on", where["name"])


def plain(text):
    return re.sub(r"[^\w ]", "", re.sub(r"^(the|my|some) ", "", text.lower())).strip()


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
    return first["track"] or first["playlist"] or sys.exit(f"Nothing found for {words}")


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
        start({"uris": [hit["uri"]]} if ":track:" in hit["uri"] else {"context_uri": hit["uri"]}, name(hit))
    elif do == "dj":
        dj()
    elif do == "queue" and words:
        hit = find("track", words)
        api("POST", "/me/player/queue", uri=hit["uri"], device_id=device()["id"])
        print("Queued", name(hit))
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
