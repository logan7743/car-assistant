---
name: car-assistant
description: Turn a spare jailbroken iPhone into a dedicated car computer, or any always-on Claude device - run Claude Code on the phone itself with the owner's subscription and let it control the whole phone (shell, other apps, the system Bluetooth stack), keep Bluetooth internet connected, listen and speak, and build and install unsigned Swift apps over USB. Use when the user wants Claude on an old iPhone, a CarPlay-style assistant, "Hey Claude" by voice, palera1n phone scripting, automatic Bluetooth tethering, or when working on this repo's app, brain or phone services.
---

# Car assistant on an old iPhone

The goal is a phone that lives in the car and needs nothing from the driver: it has power when the car does, finds its own internet, and answers by voice. `README.md` has the setup steps and an honest list of what is untested. This file explains the approach and why it ended up this way.

## Before changing anything
1. Read the state table in `README.md`. Don't tell the owner something works if it's listed as unconfirmed.
2. Check the phone answers: `iproxy 2222:22` running, then `./phone.sh true`.
3. Never set a passcode, update iOS, or fully restart the phone without the owner's OK. See `reference/jailbreak.md`.
4. Never print `.env`. Check values by counting lines or characters.
5. Ask before taking over the phone's screen. Opening apps for a test interrupts whatever the owner is doing on it.

## The design, and the reasons

**The point is the whole phone, not a sandbox.** Agents can already run inside an ordinary iPhone app (dsh-Go does this without a jailbreak), but there they see only the app's own folder, and iOS pauses them soon after the app leaves the screen. A car computer needs the opposite: to stay on all day, to start other apps behind its dashboard, and to talk to the main phone through the system Bluetooth stack. So this project trades a jailbreak on a spare phone for Claude Code running as the phone's normal user with a shell over the whole device. Everything below follows from that trade, including the safety rules: an agent with that much reach needs a gate in code, not only in the prompt, before it sends or calls.

**Claude runs on the phone.** The first version ran on a computer at home, reached over a tunnel. That fails when the computer sleeps, and adds delay. A Raspberry Pi in the car adds a second thing to power and maintain. The jailbroken phone can do the job alone.

**Use Claude Code, not the API.** The owner has a subscription, not an API key. `claude setup-token` gives a long-lived token for that subscription, and it is meant for Claude Code only. So the brain starts Claude Code as a program and talks to it over its JSON stream. Don't use that token to call the API directly. How Claude Code runs on iOS at all is in `reference/claude-on-ios.md`.

**A small server sits between the app and Claude.** `brain/brain.py` keeps one Claude process open, because starting it takes seconds. It turns Claude's streaming text into sentences and makes speech for each one while the next is still being written, so the first words come early. Thinking is off and effort is low for the same reason. On a computer only web search is allowed. On the dedicated phone Claude also gets a shell, so it can do real jobs; sending and calling go through the draft check below.

**Claude acts through short markers.** It writes `[[navigate: place]]` or `[[home]]` and the brain turns that into an event for the app. This needs no extra round trip, unlike a tool call. The prompt makes it offer first ("Want me to pull up the map?") and act only on a yes.

**The phone supplies local facts.** A search on the phone's own map finds nearby places in moments, and the list goes along with the question. Web search is slower and doesn't know where the car is. The list has no fuel prices, so the prompt tells Claude to say that instead of guessing.

**The everyday phone keeps the music.** It already plays to the car over Bluetooth. The dashboard phone doesn't need its own music app or an Apple Account.

**Internet comes over Bluetooth.** iPhones stop broadcasting their Wi-Fi hotspot when nobody is using it, so a phone that wakes up in the car often can't find it. Bluetooth has no such problem, but iOS doesn't restart the shared connection by itself. `tools/btnet.m` checks every few seconds and reconnects when the phone is charging and has no Wi-Fi. Measured speeds were 0.15–0.75 Mbps: fine for text, usable for speech, slow for map images.

## Lessons

**Speed** (measured on Dec 30, 2026)
- Measure the link before the code. Bluetooth internet gave 20–36 kB/s and about 2 s to the first byte; the same main phone's Wi-Fi hotspot gave 1,500–2,100 kB/s. No code change came close to that. Keep Bluetooth as the fallback.
- Claude Code's own shell and file tools describe themselves in about 16 kB, sent with every request, and a search takes three requests. Replacing them with one tiny command tool, served over MCP by the brain itself, halved each request (31 to 15 kB). It also keeps the sign-in token out of the commands' environment.
- Fetch what people ask for by name (market prices, headlines, fuel) before Claude starts, and hand it over with the question: "how's the world doing" went from 14.5 s to about 3 s. Tell Claude to add no other facts, or it decorates them with wrong ones.
- When music has started, end the turn. A spoken "playing it now" fights the music for the same Bluetooth.
- A quick first line must also say that something is happening. A joke alone sounds like the whole answer.
- "Play that song" must go to the model that remembers the conversation. A fast route that matched the words searched for them and played a song called "That Song".
- Anything with people talking in it (podcast, audiobook, video) has to stop before the microphone counts. Pause it with the phone's own media key, not over the internet, and remember that you paused it even when a command reports an error, or it never starts again.
- Don't time the assistant on the phone while its owner is using it: a test question replaces theirs. Check when it last heard something first.

**Listening**
- An iPhone app can't start the microphone while another app is on screen. Start it once and leave it on, swapping only the recognition request; otherwise "Hey Claude" goes deaf behind Maps.
- Only listen without the wake word right after Claude asks something, and then accept only short replies. An open microphone after every answer makes it respond to passengers. As a second filter, let the model reply `[[ignore]]` to words that weren't meant for it.
- A silence rule always cuts someone off sooner or later. Keep the microphone running after sending, and when speech continues within about 5 seconds, take the question back and send both halves as one. Hold any "let me check" line for 0.7 s so it doesn't land on top of them.
- While music, a podcast or a DJ is starting, don't let ordinary words interrupt. The first voice out of the speakers is the host, and the assistant ends up chatting with it. The wake word still works.
- Acknowledge slow starts out loud ("Starting your book."). After a silence people ask again, and the second request cancels the first.
- Personality leaks out wherever code skips the model. Direct commands ("play my book") are fast because the model isn't asked, so they sounded like a machine. Give each one a pool of lines per humor level, with the voice made in advance.
- For jokes about one particular thing, write them after it was used, for the next time. Once an audiobook starts, the model writes six lines about that title in the background, so the next start is both instant and specific. Give it the title only: with the chapter it made things up and risked spoilers.
- Never time a play button against speech by guessing. The app reports when it has finished talking, and whatever starts sound asks for permission right before pressing play. Opening the app and searching happen during the joke, so little time is lost.
- Avoid `shell=True` on a rootless jailbreak: there is no `/bin/sh`, so a check that ran only when Spotify had been idle failed every time.
- Lines that fill a wait go stale: drop the unplayed ones when the answer arrives. Keep jokes out of commands; "take me to Walmart" gets "Let me check."
- Handle "stop the navigation" on the device without the wake word, but only while a route is running. Check that your own confirmation doesn't contain a stop word: "Directions stopped" was heard as "stop" and cut itself off.
- Wait about 1.6 seconds of silence before sending, and longer when the sentence ends on a word like "the" or "near". At 1.1 seconds people got cut off and had to repeat themselves.
- After a restart iOS can forget a jailbreak app exists ("FBSApplicationLibrary returned nil"), so opening it fails with nothing on screen. Run `uicache -p` on its folder and try again; `tools/openapp.m` does this.
- Home-screen icons can be hidden by listing them under `ignored` in SpringBoard's `IconState.plist`, which is read only when the home screen starts.
- A jailbroken iPhone can act as the car for a normal iPhone. `bluetoothd` has no hands-free or message client, but the private `CBClassicPeer` opens the raw serial channel (L2CAP 3), and `tools/btphone.m` speaks the calling and message protocols on top. Pause briefly between writes: frames sent back to back get merged, and the main phone drops all but the first.
- Keep one link open for calls and texts instead of connecting for each request. It makes hanging up take a second instead of six, and lets the screen show an incoming call at once. Open the message channel once and keep it: the main phone refuses it a second time on the same link.
- Do plain commands ("hang up", "pause", "next song") in the brain without asking Claude. They finish in about a second. Match the whole sentence, so "play some jazz" still goes to Claude.
- Claude sometimes writes its answer before its last command and nothing after. If working notes are dropped, keep the last one and say it when nothing else follows, or the driver hears silence.
- Nothing may talk over a phone call: announcements wait, and Claude stops speaking when a call rings.
- Decide once who gets the driver's attention: ringing call, current call, next turn, Claude's answer, new messages, music. Everything lower waits in a queue and comes back. Interrupting Claude with a control request keeps the conversation, while killing the process loses it.
- **Claude can say yes to itself.** After "Want me to read it?" the microphone caught the end of the question and took "read it" as the answer. With "Want me to send it?" that would send a message. Wait half a second after speaking, then ignore words that repeat the end of the question.
- Apps on the main phone can be reached through Siri: announce Siri support with `AT+XAPL`, send `AT+BVRA=1` on the hands-free link, then speak the request from the dock. The main phone listens with its own microphone, so it must be close, and it may need to be unlocked. It answers OK even when nothing visible happens, so check what is playing before claiming success.
- When sources disagree (cash at toll booths), have the model check a second one and say it isn't sure, with the choice that is safe either way.
- Keep the words of private messages off the screen while they are read aloud.
- Apple's notification service gives every app's notifications to the paired phone. Ask which app each one is from first, and request the words only for the apps the owner chose.
- The main phone answers "forbidden" for texts until its owner turns on Show Message Notifications in Bluetooth settings. Here the switch was found after the first hands-free connection.
- Don't rely on the prompt alone for sending. The brain keeps the draft and releases it only when the driver has spoken again and said yes. The model still has a shell, so this stops mistakes, not a determined attack.
- The model must not turn an area average into one station's price. It did in testing, until told that a price counts only when a page names that station with it. Send the town and zip code too: web searches need them, not coordinates.
- Require on-device recognition. Without it, iOS sends everything the microphone hears to Apple, and refuses to when the app is in the background.
- On-device recognition needs Apple's offline model, which arrives only while Dictation is on. `tools/speechmodel.m` turns it on and asks for the model. Don't disable `triald`, `assistantd` or `localspeechrecognition` to save power: the model and recognition depend on them.
- Apple's recogniser, running all the time, used more than half a CPU core on an iPhone X and misheard "Claude" often. `app/Ears.swift` replaces it: a tiny detector (Silero) notices speech, and only then does a small model (Parakeet, 110M parameters) decode the last few seconds. An iPhone X from 2017 decodes 3 seconds of sound in about 0.25 s, so it can decode the whole sentence again every 0.7 s and show the words live.
- No separate wake-word model is needed. In tests with 5 computer voices, dedicated wake-word models heard "Hey Claude" in road noise less often than simply transcribing the opening and matching a pattern (which lets through near misses such as "Hey, Cloud"). Check the pattern against ordinary phrases that sound alike, too.
- Keep about 2 seconds of sound from before the detector reacts. It reacts late in road noise, and the missing piece is always the "Hey".
- The model hears the sentence afresh every time, so the wake words can change halfway ("April, what is..."). Drop their sound once they've been recognised and a pause follows.
- Test listening without a speaker: `car://hear?file=...` in a test build plays a recording into the microphone's place, in real time and in silence.
- When there's no internet, say so at once. Connecting a UDP socket tells you whether there is a route without sending anything.

**Speed**
- Measure first. iOS's `ps` can't see other processes, so use `tools/usage.c`. The dashboard went from 56% of a core to about 6% by moving its animated glow from drawn frames to Core Animation layers, dropping blur over the live map, and ignoring GPS jitter while parked. Rewriting it in another language would not have helped: the cost was in drawing.
- Test over the connection the car will really have, not home Wi-Fi.

**Power**
- A dock app that keeps the screen and microphone on emptied the phone in about two and a half hours unplugged. An empty phone restarts without its jailbreak and needs a computer. Sleep when the charger goes, after a few minutes so a fuel stop doesn't count, but not while moving or on a call.
- "Awake only while charging" is too blunt once you also work on the phone at home: you want it up on your home Wi-Fi without the car charger. Make the rule a policy instead (`tools/staywake.m`, service `local.car.staywake`): stay awake when on power, on a listed Wi-Fi network, or connected to a listed Bluetooth device. Read the rule from a JSON file each loop so edits need no restart, and print what the phone is on (`staywake now`) so the owner can copy the exact Wi-Fi/Bluetooth names in.
- Keep the awake rule out of the app. `UIApplication.isIdleTimerDisabled` only holds while that app is in front, so the phone still slept behind other apps (it slept mid-order in a food app). A separate daemon holding an IOKit `PreventUserIdleDisplaySleep` assertion keeps the screen awake under any app. Give the daemon a grace period after the condition drops, so a cable that slips out for a second doesn't sleep it.
- Don't trust "assertion taken" as proof the screen stays on, and on iOS the passive assertion isn't enough. The daemon held `PreventUserIdleDisplaySleep` steadily (no crashes in the log, which only prints when it re-takes the assertion — repeated lines there are usually your own redeploys, not failures), yet the phone still slept. On iOS that assertion type doesn't reliably hold the backlight the way it does on a Mac. The fix that works: call `IOPMAssertionDeclareUserActivity` (re-using one assertion id) every loop — it actively resets the display idle timer and turns the screen on, like a tap. Confirmed by capturing the real screen with `tools/screen.m` and seeing it stay lit; reading the assertion state alone would have lied.
- One config file can serve two daemons. The stay-awake picks (`awake-policy.json`) also tell `btnet` what to reconnect: don't leave a Wi-Fi the owner chose, rejoin their chosen known networks when offline, and reconnect only their chosen phone for Bluetooth internet. Read the same file and match the same way in both (case-insensitive; exact for SSIDs, substring for device names) so the app's one setting stays the single source of truth. The owner's steer here was "definitely connect the phone; the car is just a medium of sound" — so btnet connects the chosen phone and never the car stereo (the main phone drives the car audio, and a non-phone in the connect queue just blocks it).
- Bluetooth tethering and the Wi-Fi hotspot draw on the *same* cellular plan, so switching to Bluetooth saves no data — it's only a slower pipe. To spare a metered hotspot, keep the phone on a real Wi-Fi network (home) and keep it awake there, rather than leaning on the hotspot.
- After the jailbreak was loaded again, all services started by themselves and Bluetooth internet was back in about 4 seconds.

**Working on the phone**
- Launch services in `/var/jb/Library/LaunchDaemons` load with the jailbreak. Run them as `mobile`, not root, with `KeepAlive` so they return after a crash. Then prove it by killing them.
- The phone may lack `gzip`, `awk`, `top` and signing tools. Send plain tar files, with `COPYFILE_DISABLE=1` so macOS doesn't add `._` files. Build and sign on the Mac; ad-hoc signing is enough.
- An app signed with the entitlements in `car.entitlements` can open other apps from the background, which is how the assistant opens Maps.
- To test the whole path without speaking, use the `DEV=1` build and its `car://ask` link, and watch `~/brain.log`. Go back to a normal build afterwards.
- To see the app's screen without holding the phone, let the app draw its own layers into a picture (`car://shot`). The system screenshot calls returned nothing here. Fake calls and texts found overlaps that reading the code had not.
- Layer drawings that work in a Mac preview can crash in the app: a view joins the window before it has a size. Start animations only after the first layout.
- An app drawing its own layers into a picture shows them at rest, so it can't prove an animation works. On a jailbroken phone `CARenderServerRenderDisplay` copies the real screen (`tools/screen.m`; it needs the `com.apple.QuartzCore.global-capture` entitlement, or the picture is black). Look at a tiled strip of frames before calling an animation done.
- Extra entitlements can break things: signed as a platform app, the app could no longer start web views.
- After adding a service, check the crash reports in `/var/mobile/Library/Logs/CrashReporter`. A helper that restarts by itself hides its crashes, and here each one could also drop the Bluetooth internet.
- "Couldn't do it before" may be out of date. Running Claude Code on iOS looked impossible until someone checked the older versions.

**The Bluetooth link to the main phone**
- "Allow Others to Join" on the main phone's Personal Hotspot is a requirement for calls and texts, not only for internet. When the main phone stops offering its hotspot over Bluetooth, the car phone's `bluetoothd` logs `NetworkConsumerService is not available on device`, connects no profile, and drops the radio link within a second; the raw serial link used for calls and texts only reports connected once some profile (in practice the hotspot's) holds the link open, so it dies too, quietly. A status 719 at the authentication step means the main phone hung up on the pairing: forget and pair again on the main phone.
- Check the dates before blaming the last change. A "Bluetooth stopped today" report turned out, from the phone's logs, to be two days old and to predate the rewrite it was pinned on. Reading that history: iOS has no `log` binary, but copying `/var/db/diagnostics/{Persist,Special,timesync}` and `/var/db/uuidtext` into a folder named `x.logarchive`, with an `Info.plist` borrowed from a Mac `log collect`, makes `/usr/bin/log show --archive` work on the Mac (spell out `/usr/bin/log`; zsh's builtin `log` shadows it). `idevicesyslog` is live-only and drops lines.
- `bluetoothd` restarts itself on HCI timeouts (status 621) when the phone is under load, and each restart puts it back in the "main phone must connect once" state.
- Conditions on a Wi-Fi name match exactly; a router with a separate 5 GHz name needs both names, or the phone is on "home Wi-Fi" that no rule recognises.

### Running other apps behind the dashboard

- iOS freezes an app the moment it leaves the screen and refuses to let a background app start sound. Both rules live in RunningBoard, and its rule files are readable on the phone at `/System/Library/LifecyclePolicy/DomainAttributes/`. `tools/awake.m` takes an assertion with `com.apple.frontboard:Visibility`, `com.apple.frontboard:Workspace-ForegroundActive` and `com.apple.mediaexperience:MediaPlayback`; with it, Spotify started with `openapp behind` comes online and plays without ever showing. The older `BKSProcessAssertion` kept the app awake but sound still would not start.
- That does not fool the app itself. YouTube pauses when its own window goes to the background, whatever RunningBoard says. Picture-in-picture is the route that works without code inside SpringBoard.
- The media keys (`MRMediaRemoteSendCommand`) from a command-line tool did nothing to a background Spotify or YouTube. Spotify obeys its Web API; anything else needs a press on the screen.
- The media keys need the `com.apple.mediaremote.*` entitlements and a moment before the tool exits; without them they silently do nothing to a background app. With them, `MRMediaRemoteSendCommandToApp` (`media wake <bundle id>`) plus `awake` starts Audible from closed without it ever showing.
- `tools/look.m` reads the screen's text with positions (Vision on a screen capture), so a script can press "Play" by name. A command-line tool gets no OpenGL context and Vision crashes asking Core Image for one; listing the graphics driver's classes under `com.apple.security.iokit-user-client-class` fixed it. Reading is imperfect ("Librarv"), so match loosely.
- An app's own links are in its binary: searching Audible for `audible://` gave the link that opens one book's page, which got around a library screen that crashes on the last version offered to iOS 16.
- Never let a script press anything on a store page except a button it has read. A page for a book the owner lacks has buy buttons where the owned page has Play.
- YouTube plays behind another app only as picture-in-picture: start it in front, then return to the dashboard. Leave the window showing. YouTube marks its video `BackgroundAudioPolicy = Pauses`, so iOS pauses it 30 seconds after the window is pushed off the edge. Sound alone is what YouTube Premium sells, so design around the visible window instead of around the rule.
- Free YouTube refuses picture-in-picture for music videos, so a song can never play hidden there. Route by kind of content: music to Spotify, spoken video to YouTube, and tell the assistant so in its prompt rather than making the driver name the app.
- A paused picture-in-picture video that was pushed off the edge ignores every play key (media keys, per-app commands, a RunningBoard assertion). Its own play button works: tap the edge to bring the window back (the buttons show at once), tap play, check that it is playing. Where the window sits depends on how the phone is held, so have the app report its orientation. Allow one resume at a time, or two sets of taps undo each other.
- iOS draws the picture-in-picture window, so the app can't ask where it is. It keeps its corner when the phone turns: draw it to one corner after opening a video (a slow drag, since a fast one throws it off the edge) and keep that corner free in every layout. With a route on, the next turn goes beside the video, never under it.
- Check that playback *lasts*, not only that it starts. Tests that watched for 12 seconds passed for hours while every hidden video stopped at 30. Watch for at least 45 seconds, and when something stops by itself, read the phone's log for that exact second.
- When tapping a player's play button from a script, wait about two seconds before deciding it didn't work. The playing state lags, and a second tap pauses what the first one started.
- YouTube gives iOS no title or artwork for its video. Keep the id and title of the video you started and build the thumbnail link from the id (`i.ytimg.com/vi/<id>/hq720.jpg`).
- End-of-speech by "no new words for N seconds" cuts people off, because on-device recognition prints words well after they are spoken and stalls when the phone is busy. Also track the microphone level against the quietest level heard (so road noise doesn't count) and keep waiting while it says someone is talking, with a cap.
- Log the exact words that reach the music search. "It played the wrong song" can't be diagnosed without them.
- `tools/tap.m` presses and drags by sending digitizer events. It only works as root, so it is installed setuid.
- Opening a custom link such as `youtube://` with `uiopen` leaves an "Open in YouTube?" alert on screen. Hand the link to the app as `__PayloadURL` in the open request (`openapp <bundle id> <link>`), and use the `https://` form.
- Play a song inside its album (`context_uri` plus `offset`), or "next" has nowhere to go and "previous" is refused.
- A Spotify developer app in the Personal tier only lets listed users sign in. The owner is not listed by default.
- "Spotify Soloist" in the same dashboard is a different product: a player for Linux and Mac with no iOS build. Its key is not a Web API credential.

## Safety
- **The token is on a phone with no passcode.** Keep it in a file only the phone's user can read, send the phone only the settings it needs (not the SSH password), and make sure the owner knows to revoke the token in their Claude account settings if the phone is lost.
- On the phone, the brain listens on `127.0.0.1` only. On a computer it listens on the whole network and relies on `BRAIN_TOKEN`.
- Never commit Claude Code or NodeMobile. `phone-claude/build.sh` downloads them.
- Someone is driving. Keep answers to one or two sentences, never require reading, and never claim an action happened unless it did.

## When you finish a session
Update the state table in `README.md` with what was really tested, and add new lessons here. Leave out names, addresses, device identifiers, network details and anything from `.env`.
- Siri takes "play my DJ" for a song title and plays the wrong thing. Use an app's own remote control where it has one, and keep Siri for the rest.
- A long-running Bluetooth helper can miss the phone coming back. Let it quit when it has had no connection for a minute, and let its parent start it again.
- iOS gives a background service about 18 MB. Python passes that now and then, and iOS kills it without a word in its own log; look for `per-process-limit` in the JetsamEvent reports. `tools/roomy.c` lifts the limit before starting the brain.
- Paired headphones sit in the same lists as the main phone, and connected ones come first. Pick the phone by its device type (`tools/mainphone.h`), and never ask all paired devices to connect: each absent one blocks the queue for about 15 seconds.
- After the car phone restarts or its Bluetooth is switched off and on, its own attempts to connect can fail at once (status 708) until the main phone starts the connection once from Settings > Bluetooth. "Connected" there can mean only the low-energy link.
- Hang up the calls line properly when a helper stops. The main phone refuses a new one while it thinks the old one is open.
- Anything slow the assistant starts (opening a video) needs a way to be stopped by the next "Hey Claude". Dropping the question alone leaves the script running.
- When sound starts on the car phone, stop the main phone's music for good; a "resume after talking" step will otherwise bring it back on top.
- Small speech models mishear app names in the same way each time ("on YouTube" as "on you too"). Mend those only in play and search requests, never in dictated messages, and don't play a search result that shares few words with the request.
