<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.gif">
    <img src="docs/hero-light.gif" width="100%" alt="car-assistant: Claude Code on an old iPhone, controlling the whole phone. The old iPhone's own dashboard, recorded on a real drive: asked to play the DJ on Spotify, it says 'Starting Spotify', answers the DJ's 'Welcome back, how you doing?', then shows its cartoon buddy with the song playing.">
  </picture>
</h1>

<p align="center">
  <img src="docs/demo-drive.gif" width="640" alt="Split screen: on the left the driver at night; on the right the old iPhone's screen. He asks it to play his DJ on Spotify, the screen shows 'Starting Spotify', then Spotify's DJ says 'Welcome back, how you doing?' and the iPhone answers it: 'I'm doing great, thanks for asking, and welcome back to the passenger seat.'">
  <br>
  <sub>Second drive of the day, with the two cuts marked. It started Spotify's DJ on the phone, then answered the DJ's "How you doing?" as if I'd asked. First real drive was Dec 30, and it was rough.</sub>
</p>

**Claude Code running on an old iPhone, controlling the whole phone, not a sandbox.** It lives on a jailbroken iPhone X with a real shell, handles calls and texts through your main phone over Bluetooth, starts Spotify, Audible and YouTube, and answers by voice. My car has no CarPlay, so I made it the car's computer.

<p align="center">
  <a href="#quickstart">Quickstart</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#install-as-a-claude-code-plugin">Install as a Claude Code plugin</a> ·
  <a href="#what-works-and-what-doesnt">What works and what doesn't</a> ·
  <a href="#how-this-differs">How this differs</a>
</p>

## What it does, in 30 seconds

- **Claude Code runs on the phone itself**, signed in with your own Claude subscription. No server, no Raspberry Pi, no SIM.
- **It has a shell over the whole device**, as the phone's normal user: it opens apps, plays music and audiobooks behind its own dashboard, and keeps its own services running.
- **The old phone acts as the car for your main iPhone** over Bluetooth: calls, texts, contacts and notifications, with no app on the main phone.
- **"Hey Claude" is heard on the phone.** A small speech model decodes 3 seconds of audio in about 0.25 s on a 2017 iPhone.
- **It gets its internet from your main phone,** by hotspot or over Bluetooth, and brings the Bluetooth link back by itself.
- **It can't send a text on its own say-so.** A draft goes out only after you speak again and say yes.

## Quickstart

**1. Try it on a computer, no phone needed.** You type the questions and get the same Claude, jokes and quick answers. You need Python 3.9 or newer and [Claude Code](https://claude.com/claude-code), signed in.

```bash
git clone https://github.com/logan-7743/car-assistant && cd car-assistant
printf 'BRAIN_TOKEN=%s\nBRAIN_HOST=127.0.0.1\n' "$(openssl rand -hex 24)" > .env
python3 brain/brain.py          # leave this running
python3 brain/try.py            # in a second terminal
python3 brain/try.py --humor r "what's in the news"     # pg, pg13 or r, which swears
```

Add `AZURE_SPEECH_KEY` and `AZURE_SPEECH_REGION` to `.env` to hear it out loud. Music, calls, texts and the dashboard need the phone.

**2. Hand the method to your own Claude.** Inside Claude Code (v2.1.275 or later):

```
/plugin install car-assistant --marketplace logan-7743/car-assistant
```

Then plug in a spare iPhone and ask "set up my old iPhone as a car assistant". More install options are [below](#install-as-a-claude-code-plugin).

**3. Build the whole thing.** You need a spare iPhone that [palera1n](https://palera.in) supports, a Mac and a Claude subscription. See [What you need](#what-you-need) and [Set it up](#set-it-up). The jailbreak and the sign-ins are yours to do by hand; Claude Code can do most of the rest from the skill.

## How this differs

Other people got here first on parts of this, and some of their projects are more polished. What's different here is the trade: a jailbreak, in exchange for Claude Code with the run of the whole phone.

- **[dsh-Go](https://github.com/ccch1mneyyy/dsh-Go) gets the credit first:** it's the polished, no-jailbreak way to put agents on a phone, on Android, iOS, HarmonyOS and desktop. Its own [iOS docs](https://github.com/ccch1mneyyy/dsh-Go/blob/main/app/ios/README.md) say the agent can't leave the app sandbox ("only `/workspace` and a private `/tmp` are mounted, and even `danger-full-access` can't break out of the iOS sandbox", translated) and that iOS pauses its engine soon after the app goes to the background. If you want agents on a stock phone, use dsh-Go.
- **car-assistant makes the opposite trade:** a jailbroken spare phone, where Claude Code runs on the phone itself as its normal user, controls the whole phone (the system Bluetooth stack, other apps, its own services) and stays on all day.
- **It never touches the car's controls.** It talks, plays media, and handles calls and texts through your main phone. Steering, brakes and everything else in the car stay yours.
- **[imcynic/claude-code-ios](https://github.com/imcynic/claude-code-ios)** (Jan 2026) packaged Claude Code for jailbroken iOS, in a terminal. That showed it could be done. This adds the voice front end, the dashboard, the Bluetooth car link and the always-on services.
- **Claude in CarPlay** (official) is voice chat for cars that have CarPlay. Mine doesn't.

**This is an R&D project, not a product.** It works on one iPhone X, in one car. Try it, take it apart, borrow the pieces you like. There is no promise of support, updates or compatibility with other phones, and it will sometimes mishear you or cut you off. Issues and pull requests are welcome, and so are stories of what broke ([templates](.github/ISSUE_TEMPLATE), [good first issues](docs/good-first-issues.md)). If you only want the method and the lessons, read [SKILL.md](SKILL.md). Changes are in [CHANGELOG.md](CHANGELOG.md).

<p align="center">
  <img src="docs/demo.gif" width="480" alt="A hand holds a jailbroken iPhone X. After 'Hey Claude, play Homecoming' the screen shows 'I'm listening', the transcribed request and 'Starting Spotify', then a cartoon car with the song playing.">
  <br>
  <sub>Desk test, real time, no cuts. It heard "Connie West" for Kanye West, so you get a different "Homecoming".</sub>
</p>

## What works and what doesn't

| | State |
|---|---|
| Claude answering on the phone, with no computer involved | Works. On Dec 30, through the main phone's **Wi-Fi hotspot**: first words in 2.5–3 s for things Claude knows, market prices and headlines, and 8–14 s when it has to search the web. Bluetooth internet, the fallback, was about 50 times slower than that hotspot in the same test (20–36 kB/s against 1,500–2,100) |
| Natural voice (Azure Speech, optional) | Works |
| Bluetooth internet reconnecting by itself | Worked on Dec 30 after cutting the link with both phones nearby (3–4 seconds). **Down since the evening of Dec 30**, found on Jan 1 from the phone's own logs: the car phone pages the main phone every minute and the radio link comes up, but the main phone no longer offers its hotspot over Bluetooth and hangs up at the authentication step (status 719), so nothing is connected. Not a fault in the reconnect code; it needs "Allow Others to Join" on, and possibly a fresh pairing, on the main phone. Not yet re-confirmed after that |
| The assistant restarting after a crash | Works |
| Dashboard: map, speed, clock, now playing | Built and running |
| Finding nearby places | Works |
| Turn-by-turn directions on the Car screen (spoken or muted) | Followed a simulated drive on the phone, in both layouts. **Not yet used in a moving car** |
| Upright and sideways layouts | Checked on the phone with pictures of every screen (the pictures leave out the map itself) |
| Seeing and controlling music on the main phone, any app, over Bluetooth | Play and pause work, even when no music app was open. The sound comes from the main phone, meant for the car's own Bluetooth |
| Spotify by name (`connect-spotify.sh`) | Works with a real Premium account. Create the app at developer.spotify.com/dashboard, and add your own account under its User Management tab or sign-in fails with "Something went wrong". Covers come from Spotify. Spotify has no documented way to start its AI DJ from outside; the code tries, and says so if it's refused |
| Spotify on the car phone itself, behind the dashboard | Works when the Spotify app is installed on the car phone: "play ..." starts it with the dashboard still on screen (2–3 seconds, about 8 from asleep), and pause, skip, back, the dashboard's buttons, covers and pausing while you talk all work. **The sound comes from the car phone's own speaker; sending it to the car is untested** |
| Spotify podcasts and DJ | "Find a Modern Wisdom episode about goals" lists matching episodes for Claude to choose from, and the DJ starts through the remote control. Picking the episode you left unfinished needs the `user-read-playback-position` permission |
| Audible on the car phone | "Play my Harry Potter book" resumes where you stopped, hidden behind the dashboard, in about 4 seconds. A book never played on this phone is found by opening catalog matches one at a time, which is slow and shows the app |
| YouTube on the car phone | "Play ... on YouTube" searches without a key, opens the video, skips an ad, and returns to the dashboard with the video in a small window in the top left corner, which every screen keeps free while it is there (12–40 seconds, depending on ads). The app is on screen while it starts. The video pauses while you talk to Claude and starts again after (about 4 seconds, by pressing the window's own play button; about half a minute if YouTube has closed the window and the video has to be opened again). The dashboard shows a card with the video's title and thumbnail. **Music videos don't work**: free YouTube refuses picture-in-picture for them, so songs go to Spotify. **The window has to stay in sight**: YouTube asks iOS to pause a video 30 seconds after its window is pushed off the edge, since sound alone is a YouTube Premium feature, and this project leaves that alone. Ads in the middle of a video are not skipped |
| Knowing when the driver has finished speaking | Waits about 1.5 s after the speech detector hears a pause (longer after words like "play" or "that"), and keeps waiting while the microphone still hears a voice. If you go on talking just after it has sent your question, it joins the two halves (tested with a recording, not yet in the car). Settings has a Patient choice for people who think out loud |
| Now-playing screen | Cover, centred title, progress bar with time left for anything that reports it (Spotify, Audible); wide thumbnail for YouTube. "Hey Claude" slides a pop-up over it that shows listening, looking or talking (used on a real drive) |
| Calls through the main phone, over Bluetooth | Calling by voice request and hanging up work, with a call screen that shows who and how long. During directions the call shrinks to a bar. **Answering an incoming call and the sound in a car are untested.** Calls and texts both go down whenever the main phone's hotspot isn't offered over Bluetooth (see the reconnect row above): the link only counts as connected once that profile holds it open |
| Texts through the main phone, over Bluetooth | Listing, reading and sending work, once "Show Message Notifications" is on for this phone. A new text shows a banner within about 15 seconds and Claude offers to read it. Names come from the contacts below |
| Contacts from the main phone, over Bluetooth | Connects, and asks for the list once a day, as a car stereo does. The list stays on the car phone and Claude sees only the matches it looks up. Needs **Sync Contacts** turned on for this phone in the main phone's Bluetooth settings. **Not yet tried with a real list**: the main phone still reports none |
| Wardrobe for the idle characters (in Settings) | Five hats, four pairs of glasses, four neck items, seven colors, and a choice to keep one character. Every item checked in pictures on all four characters. The page opens on the phone |
| Settings page (the gear, only while parked) | 11 voices to try and choose from, talking speed, humor (PG, PG-13 or R, which swears), chatting while it looks things up, and how long to wait when you pause. Checked on the phone; the choices are kept |
| WeChat messages | A new message on the main phone shows as an alert and can be read aloud. Sending and calling are turned off: one account can't be logged in on both phones, and going through Siri gave no way to tell whether a message was sent |
| Several things at once (call, message, turn, Claude's answer, music) | Checked on the phone with faked calls and messages: the call wins, and answers and messages wait and come back. **Not tested with real simultaneous calls** |
| Idle characters | Four little animated friends take turns when nothing else needs the screen. When stopped they fill it: one drives off and comes back, one climbs out of its box and walks around the edge, two play hide and seek. Small and calm when moving. Filmed on the phone in both orientations; drawing them costs iOS about an eighth of one core more than an empty screen |
| Own speech recognition | "Hey Claude" and requests are understood on the phone by [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) with a 110-million-parameter Parakeet model, not by Apple's dictation. Tested with computer voices, clean and with road noise added, and through the air. Not yet tested in a moving car |
| Sleeping when the car is off | Stops the microphone, GPS and screen 3 minutes after power goes. Checked with a faked charger; **battery life while parked isn't measured yet** |
| Staying awake by a chosen condition (`staywake`) | Keeps the screen lit under any app while on power, a listed Wi-Fi network or a listed Bluetooth device. The passive `PreventUserIdleDisplaySleep` assertion alone did **not** hold the backlight on iOS (the phone was seen to sleep with it held on Jan 1); adding an active `IOPMAssertionDeclareUserActivity` poke each loop fixed it — confirmed by screen capture staying lit on charger + home Wi-Fi on Jan 1. The Wi-Fi/Bluetooth conditions and the sleep-grace release are not yet confirmed by watching it actually sleep |
| Chosen Wi-Fi/Bluetooth also steering `btnet` | The stay-awake picks drive the reconnect service: won't leave a picked Wi-Fi, rejoins picked known networks when offline, reconnects only a picked phone for Bluetooth internet, never connects a picked car stereo. Builds and loads on the phone (Jan 1); **the reconnect behaviours are not yet confirmed by watching it drop and rejoin** |
| Opening things in the main phone's apps (Spotify, YouTube, Audible) | The dock starts Siri on the main phone over Bluetooth and says the request out loud. It played a named Spotify song once, then **failed in the next session**; the cause isn't known yet. YouTube and Audible are untested. Play, pause and skip work for whichever app played last |
| Web research (searching and opening pages) | Works, about 8 to 14 seconds in tests |
| Cheapest gas | Web search alone rarely finds fresh prices. Live prices need a `GOOGLE_PLACES_KEY`; **that code is untested** |
| Opening Maps with directions | Built, not confirmed on the phone |
| Saying "Hey Claude" | Wakes the phone, but needed repeating. The newer matching here hasn't been tried by voice yet |
| Surviving a full restart | **No.** The jailbreak must be loaded again from a computer. After a userspace restart (jailbreak still loaded) the brain and Bluetooth services came back by themselves |

## Where your words go

- "Hey Claude" is recognised on the phone. What is said without it isn't sent anywhere by this project, except a reply right after Claude asks you something.
- What you say after it goes to Claude, through your own account, with your location, area and connected Bluetooth device names.
- With an Azure Speech key, a recording of that sentence also goes to Microsoft to get names right, with a list of artists you played lately, and so does the text of every answer, to be spoken. Without a key, neither happens.
- Contacts stay on the phone. Claude sees the matches for a name it looks up, and Microsoft sees them only when an answer says them aloud.
- Market prices come from Yahoo Finance and headlines from BBC and NPR, fetched when you ask for them.
- The phone keeps your last 200 requests in `work/heard.jsonl`, to find out what it mishears. Delete it whenever you like.

## What you need

- An iPhone X or another phone that [palera1n](https://palera.in) supports, used for nothing else. This was built on an iPhone X with iOS 16.7.16 and palera1n **rootless** (files under `/var/jb`). Other models and versions are untested.
- A Mac with Xcode and Node, plus `brew install libimobiledevice libusbmuxd`.
- A Claude subscription that works with Claude Code.
- Optional: an Azure Speech key.

**Before you jailbreak:** it weakens the phone's security and can lose data. On the iPhone X the phone can't have a passcode, so keep nothing personal on it. [reference/jailbreak.md](reference/jailbreak.md) has the notes.

## Set it up

1. **Jailbreak the phone** and, from Sileo, install OpenSSH, Python 3 and sudo.
2. **Connect over USB.** Leave the first command running, and copy your SSH key so the scripts can log in:

   ```bash
   iproxy 2222:22
   ssh-copy-id -p 2222 mobile@localhost
   ```
3. **Fill in the settings:** `cp .env.example .env && chmod 600 .env`, then set `BRAIN_TOKEN` and `SSH_PASS`.
4. **Get Claude Code and Node for iOS.** This downloads both from their official sources (npm and the nodejs-mobile releases), checks them, and prepares them in `build/cc`:

   ```bash
   phone-claude/build.sh
   ```
5. **Sign in to Claude.** This needs Claude Code on the Mac. It opens the browser, then saves the token to `.env`:

   ```bash
   phone-claude/login.sh
   ```
6. **Install everything on the phone:**

   ```bash
   ./setup-phone.sh
   ```

   This script is **untested as a whole**. It repeats steps that worked when run by hand, so read it first. It also turns on Dictation, because Apple only delivers the offline speech model while Dictation is on.

   Recommended: `tools/build-ears.sh`, then `tools/build-ears.sh send`, then `./deploy.sh`. This builds the phone's own speech engine and downloads its models (about 140 MB). Without it the app falls back to Apple's dictation, which mishears more and uses about half a core all the time. The script repeats steps that worked by hand; it hasn't been run from start to finish.
7. **Pair the phone with your everyday phone** in Bluetooth settings, and keep Personal Hotspot's "Allow Others to Join" on there.

### Staying awake

- `staywake` (service `local.car.staywake`) keeps the phone from sleeping while a condition you choose holds, so it stays reachable and its hotspot/Bluetooth link stays up. It holds a system display-sleep assertion, so it works under **any** app, not only the Car dashboard. The policy is `~/assistant/awake-policy.json`, re-read every few seconds:

  ```json
  { "charging": true, "wifi": ["YourHomeNetwork"], "bluetooth": ["Car stereo"], "sleepDelaySeconds": 180 }
  ```

  Names match exactly, so a router with a separate 5 GHz name needs both names in the list. It stays awake when it's on power **or** on one of those Wi-Fi networks **or** connected to one of those Bluetooth devices, and lets iOS sleep normally otherwise (after a grace period, so a cable that slips out on the road doesn't count). Leaving `wifi`/`bluetooth` empty gives the old behaviour: awake only while charging. Keeping a home Wi-Fi in the list lets the phone stay up while you build, on your own network instead of the car's hotspot.
- You don't have to edit the file by hand: the app's **Settings** page (the gear on the dashboard) has a *Staying awake* section that shows what the phone is on right now and lets you switch each condition — the charger, a Wi-Fi network, a Bluetooth device — on or off. The ones you've chosen show first; an **Add a network** / **Add a device** row expands to the rest of the known networks and paired devices, so the lists stay short. It reads and writes the same `awake-policy.json` through the brain's `/awake` endpoint, and `staywake json` is what feeds it. `staywake now` prints the same thing on the command line.
- The same chosen networks and devices also steer **btnet** (the Bluetooth/Wi-Fi reconnect service): it won't leave a Wi-Fi network you picked (so home Wi-Fi holds while you build), it rejoins your chosen known networks when it's offline, and if you pick your main phone it reconnects only that one for Bluetooth internet. A picked car stereo is left to the main phone; btnet doesn't connect it, to keep the reconnect queue fast.

### Dock mode

- `openapp keep` (service `local.car.open`) brings the Car app back within a couple of seconds whenever the home screen or another app shows while charging. Maps is allowed. iOS's own kiosk mode also works (`tools/supervise.sh on`, then `tools/dockmode`), and it blocks everything else completely, but it is hard to leave: turn both off and restart the userspace. To use the phone normally, unplug it or create `~/dock-off` on it.
- `tools/strip.sh` empties the home screen and stops background programs a dock doesn't need. `undo` reverses it. `tools/local.car.strip.plist` stops them again after every restart.
- `tools/removeapps.m` uninstalls Apple's own apps. Undoing that needs the App Store.

### What Claude can do on the phone

It has a shell as the phone's normal user, plus web search. It is told to ask aloud before sending, buying, deleting or changing settings, but that is an instruction, not a lock: a hostile web page could try to talk it into something, and your tokens are on the same phone. To limit it to the web, shorten `TOOLS` in `brain/brain.py`.

After changing the app, run `./deploy.sh`. After changing `brain/brain.py`, copy it to `~/assistant/brain/` on the phone and restart the `local.car.brain` service.

## Test it

```bash
./phone.sh 'cd ~/assistant && python3 brain/try.py'     # four questions, with times
./phone.sh 'tail ~/btnet.log ~/brain.log'               # what the two services have been doing
./phone.sh --root /var/jb/var/mobile/setup/usage 10              # CPU and memory by process
```

You can also run the brain on a computer with `python3 brain/brain.py`. Point `BRAIN_URL` at that computer and rebuild the app.

`DEV=1 ./deploy.sh` builds a version that takes `car://ask?text=...` links, for testing without speaking. Others pretend a call (`car://call?s=incoming`), a text, a place or a drive, and `car://shot` saves a picture of the screen; see `DevTools` in `app/CarApp.swift`. Any app on the phone can use those links, so go back to a normal build afterwards.

## Keep the token safe

The token from `login.sh` lets whoever holds it use your Claude subscription, and it sits on a phone with no passcode. If the phone is lost, revoke the token in your Claude account settings. The token is meant for Claude Code, so this project only ever hands it to Claude Code and never calls the API with it. Use your own subscription, and don't share the token.

The project also uses an older Claude Code, 2.1.112, with a small local change so it can run on iOS. That is unofficial and unsupported, and could stop working at any time.

## How it works

```mermaid
flowchart LR
    you(["You: 'Hey Claude, ...'"])
    reply(["Spoken reply"])
    subgraph X["Spare iPhone X, jailbroken"]
        direction TB
        ears["Hears 'Hey Claude'<br/>small speech model, on the phone"]
        cc["<b>Claude Code</b><br/>on the phone itself<br/>shell over the whole phone"]
        speak["Speaks the answer"]
        apps["This phone's apps<br/>Spotify · Audible · YouTube<br/>+ its own dashboard"]
        ok{"Text or call?<br/>read back, wait for 'yes'"}
    end
    main["Main iPhone, over Bluetooth<br/>calls · texts · contacts · notifications"]
    net["Internet via the main phone<br/>hotspot, or Bluetooth"]
    car["Car controls<br/>never touched"]

    you --> ears --> cc
    cc --> speak --> reply
    cc --> apps
    cc -- draft --> ok -- "yes" --> main
    main -. "new texts, contacts" .-> cc
    cc <-- "Claude, web search" --> net

    classDef core stroke:#c2410c,stroke-width:3px
    classDef gate stroke:#d97706,stroke-width:3px
    classDef off stroke:#b42318,stroke-dasharray:6 4,color:#b42318
    class cc core
    class ok gate
    class car off
```

Claude Code runs on the phone itself, signed in with your subscription, with web search and one small tool of its own: a bash shell as the phone's normal user. Through it, Claude starts and controls the phone's own apps and talks to the main iPhone over Bluetooth. Anything that reaches another person (a text, a call) is only a draft until you answer yes. A typical phone agent lives sandboxed inside one app; this one has the whole phone, at the price of a jailbreak. It never touches the car's controls. A PNG of this diagram is at [docs/architecture.png](docs/architecture.png).

The pieces in more detail:

```
Car app (Swift) -- question --> brain.py -- text --> Claude Code on Node for iOS --> Anthropic
      ^                            |
      +---- sentences + audio -----+---- text --> Azure Speech (optional)
btnet reconnects your main phone over Bluetooth while this one is charging (the phone and Wi-Fi it prefers come from the stay-awake policy): at once with no Wi-Fi, once a minute with it
```

| Path here | On the phone | What it is |
|---|---|---|
| `app/` | `/var/jb/Applications/Car.app` | Dashboard, listening, speaking, maps |
| `brain/` | `~/assistant/` | Keeps one Claude process warm and streams answers sentence by sentence. Service: `local.car.brain` |
| `phone-claude/` | `~/cc/` | Node launcher, iOS fixes for Claude Code, download and sign-in scripts |
| `tools/btnet.m` | `/var/jb/usr/bin/btnet` | Bluetooth reconnect. Service: `local.car.btnet` |
| `tools/roomy.c` | `/var/jb/usr/bin/roomy` | Starts the brain without the 18 MB limit iOS puts on background services |
| `tools/btmusic.m`, `btphone.m`, `btnotes.m` | `/var/jb/usr/bin/` | Music, calls and texts, and WeChat alerts from the main phone. The brain keeps all three running |
| `tools/loud.m` | `/var/jb/usr/bin/loud` | Says a request to Siri on the main phone at a clear volume, then restores the volume |
| `tools/screen.m` | `~/screen` | For testing: pictures of the phone's real screen, map and running animations included |
| `tools/speechmodel.m`, `usage.c` | `~/setup/` | Offline speech model download; CPU and memory per process |
| `phone.sh`, `claude-phone` | | Run a command on the phone; open Claude Code on the computer with control of the phone |

`~` on the phone is `/var/jb/var/mobile`.

## Install as a Claude Code plugin

The repo is its own plugin marketplace, so the skill installs in one line. Inside Claude Code (v2.1.275 or later):

```
/plugin install car-assistant --marketplace logan-7743/car-assistant
```

From a terminal, the same in two steps (works on older versions too):

```bash
claude plugin marketplace add logan-7743/car-assistant
claude plugin install car-assistant@logan-7743
```

Or without the plugin system:

```bash
git clone https://github.com/logan-7743/car-assistant ~/.claude/skills/car-assistant
```

Then ask Claude Code something like "set up my old iPhone as a car assistant". The skill tells it to read the state table first and to ask before taking over the phone's screen.

## License

[MIT](LICENSE) for the code in this repo. Claude Code belongs to Anthropic and has its own terms; Node for iOS comes from [nodejs-mobile](https://github.com/nodejs-mobile/nodejs-mobile). Neither is included here. Not affiliated with Anthropic or Apple.
