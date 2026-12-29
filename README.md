# Car assistant on an old iPhone

Turns a spare, jailbroken iPhone X into a dashboard computer: a CarPlay-style screen, spoken answers from Claude, and maps. [Claude Code](https://claude.com/claude-code) runs **on the phone itself**, on your own Claude subscription. The phone gets its internet from your everyday phone over Bluetooth, so there is no server and no Raspberry Pi in the car.

This is a personal experiment that works on one iPhone X. Expect to adapt it. If you only want the method and the lessons, read [SKILL.md](SKILL.md); it also works as a Claude Code skill.

## What works and what doesn't

| | State |
|---|---|
| Claude answering on the phone, with no computer involved | Works. First words usually in 2–3 seconds over Bluetooth |
| Natural voice (Azure Speech, optional) | Works |
| Bluetooth internet reconnecting by itself | Works after cutting the link with both phones nearby (3–4 seconds). Not yet tested by driving away and back |
| The assistant restarting after a crash | Works |
| Dashboard: map, speed, clock, now playing | Built and running |
| Finding nearby places | Works |
| Turn-by-turn directions on the Car screen (spoken or muted) | Followed a simulated drive on the phone, in both layouts. **Not yet used in a moving car** |
| Upright and sideways layouts | Checked on the phone with pictures of every screen (the pictures leave out the map itself) |
| Seeing and controlling music on the main phone, any app, over Bluetooth | Play and pause work, even when no music app was open. The sound comes from the main phone, meant for the car's own Bluetooth |
| Spotify by name (`connect-spotify.sh`) | Goes straight to Spotify's own remote control instead of through Siri. Built, **untested with a real account**. Spotify has no documented way to start its AI DJ from outside; the code tries, and says so if it's refused |
| Calls through the main phone, over Bluetooth | Calling by voice request and hanging up work, with a call screen that shows who and how long. During directions the call shrinks to a bar. **Answering an incoming call and the sound in a car are untested** |
| Texts through the main phone, over Bluetooth | Listing, reading and sending work, once "Show Message Notifications" is on for this phone. A new text shows a banner within about 15 seconds and Claude offers to read it. Contacts are refused, so names are learned |
| WeChat messages | A new message shows as an alert. Writing or calling through Siri is built, always asks first, and is **untested** |
| Several things at once (call, message, turn, Claude's answer, music) | Checked on the phone with faked calls and messages: the call wins, and answers and messages wait and come back. **Not tested with real simultaneous calls** |
| Idle characters | Four little animated friends take turns when nothing else needs the screen. When stopped they fill it: one drives off and comes back, one climbs out of its box and walks around the edge, two play hide and seek. Small and calm when moving. Filmed on the phone in both orientations; drawing them costs iOS about an eighth of one core more than an empty screen |
| Own speech recognition | "Hey Claude" and requests are understood on the phone by [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) with a 110-million-parameter Parakeet model, not by Apple's dictation. Tested with computer voices, clean and with road noise added, and through the air. Not yet tested in a moving car |
| Sleeping when the car is off | Stops the microphone, GPS and screen 3 minutes after power goes. Checked with a faked charger; **battery life while parked isn't measured yet** |
| Opening things in the main phone's apps (Spotify, YouTube, Audible) | The dock starts Siri on the main phone over Bluetooth and says the request out loud. It played a named Spotify song once, then **failed in the next session**; the cause isn't known yet. YouTube and Audible are untested. Play, pause and skip work for whichever app played last |
| Web research (searching and opening pages) | Works, about 8 to 14 seconds in tests |
| Cheapest gas | Web search alone rarely finds fresh prices. Live prices need a `GOOGLE_PLACES_KEY`; **that code is untested** |
| Opening Maps with directions | Built, not confirmed on the phone |
| Saying "Hey Claude" | Wakes the phone, but needed repeating. The newer matching here hasn't been tried by voice yet |
| Surviving a full restart | **No.** The jailbreak must be loaded again from a computer. After a userspace restart (jailbreak still loaded) the brain and Bluetooth services came back by themselves |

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

## How it fits together

```
Car app (Swift) -- question --> brain.py -- text --> Claude Code on Node for iOS --> Anthropic
      ^                            |
      +---- sentences + audio -----+---- text --> Azure Speech (optional)
btnet keeps the Bluetooth internet link up while the phone is charging and has no Wi-Fi
```

| Path here | On the phone | What it is |
|---|---|---|
| `app/` | `/var/jb/Applications/Car.app` | Dashboard, listening, speaking, maps |
| `brain/` | `~/assistant/` | Keeps one Claude process warm and streams answers sentence by sentence. Service: `local.car.brain` |
| `phone-claude/` | `~/cc/` | Node launcher, iOS fixes for Claude Code, download and sign-in scripts |
| `tools/btnet.m` | `/var/jb/usr/bin/btnet` | Bluetooth reconnect. Service: `local.car.btnet` |
| `tools/btmusic.m`, `btphone.m`, `btnotes.m` | `/var/jb/usr/bin/` | Music, calls and texts, and WeChat alerts from the main phone. The brain keeps all three running |
| `tools/loud.m` | `/var/jb/usr/bin/loud` | Says a request to Siri on the main phone at a clear volume, then restores the volume |
| `tools/screen.m` | `~/screen` | For testing: pictures of the phone's real screen, map and running animations included |
| `tools/speechmodel.m`, `usage.c` | `~/setup/` | Offline speech model download; CPU and memory per process |
| `phone.sh`, `claude-phone` | | Run a command on the phone; open Claude Code on the computer with control of the phone |

`~` on the phone is `/var/jb/var/mobile`.

## Use it as a skill

```bash
git clone https://github.com/logan-7743/car-assistant ~/.claude/skills/car-assistant
```

Then ask Claude Code something like "set up my old iPhone as a car assistant".

## License

[MIT](LICENSE) for the code in this repo. Claude Code belongs to Anthropic and has its own terms; Node for iOS comes from [nodejs-mobile](https://github.com/nodejs-mobile/nodejs-mobile). Neither is included here. Not affiliated with Anthropic or Apple.
