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
| Turn-by-turn directions on the Car screen (spoken or muted) | Follows a simulated route correctly on a Mac. **Not yet confirmed on the phone or in a car** |
| Upright and sideways layouts | Built, **not checked on the phone yet** |
| Seeing and controlling music on the main phone, any app, over Bluetooth | Play and pause work, even when no music app was open. The sound comes from the main phone, meant for the car's own Bluetooth |
| Spotify by name (`connect-spotify.sh`) | Built, **untested** |
| Calls through the main phone, over Bluetooth | A test call connected. Doing it by voice is built, **not tried yet** |
| Texts through the main phone, over Bluetooth | Listing them works, once "Show Message Notifications" is on for this phone. Sending is built, **not tried yet**. Contacts are refused, so names are learned |
| Web research (searching and opening pages) | Works, about 8 to 14 seconds in tests |
| Cheapest gas | Web search alone rarely finds fresh prices. Live prices need a `GOOGLE_PLACES_KEY`; **that code is untested** |
| Opening Maps with directions | Built, not confirmed on the phone |
| Saying "Hey Claude" | Wakes the phone, but needed repeating. The newer matching here hasn't been tried by voice yet |
| Surviving a full restart | **No.** The jailbreak must be loaded again from a computer. After a userspace restart (jailbreak still loaded) the brain and Bluetooth services came back by themselves |
| Spotify control, calls, messages, WeChat, podcasts | Not built |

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

`DEV=1 ./deploy.sh` builds a version that takes `car://ask?text=...` links, for testing without speaking. Any app on the phone can use those links, so go back to a normal build afterwards.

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
| `tools/speechmodel.m`, `usage.c` | `~/setup/` | Offline speech model download; CPU and memory per process |
| `phone.sh`, `claude-phone` | | Run a command on the phone; open Claude Code on the computer with control of the phone |

`~` on the phone is `/var/jb/var/mobile`.

## Use it as a skill

```bash
git clone https://github.com/logan7743/car-assistant ~/.claude/skills/car-assistant
```

Then ask Claude Code something like "set up my old iPhone as a car assistant".

## License

[MIT](LICENSE) for the code in this repo. Claude Code belongs to Anthropic and has its own terms; Node for iOS comes from [nodejs-mobile](https://github.com/nodejs-mobile/nodejs-mobile). Neither is included here. Not affiliated with Anthropic or Apple.
