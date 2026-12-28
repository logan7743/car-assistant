---
name: car-assistant
description: Turn a spare jailbroken iPhone into a dedicated car computer, or any always-on Claude device - run Claude Code on the phone itself with the owner's subscription, keep Bluetooth internet connected, listen and speak, and build and install unsigned Swift apps over USB. Use when the user wants Claude on an old iPhone, a CarPlay-style assistant, "Hey Claude" by voice, palera1n phone scripting, automatic Bluetooth tethering, or when working on this repo's app, brain or phone services.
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

**Claude runs on the phone.** The first version ran on a computer at home, reached over a tunnel. That fails when the computer sleeps, and adds delay. A Raspberry Pi in the car adds a second thing to power and maintain. The jailbroken phone can do the job alone.

**Use Claude Code, not the API.** The owner has a subscription, not an API key. `claude setup-token` gives a long-lived token for that subscription, and it is meant for Claude Code only. So the brain starts Claude Code as a program and talks to it over its JSON stream. Don't use that token to call the API directly. How Claude Code runs on iOS at all is in `reference/claude-on-ios.md`.

**A small server sits between the app and Claude.** `brain/brain.py` keeps one Claude process open, because starting it takes seconds. It turns Claude's streaming text into sentences and makes speech for each one while the next is still being written, so the first words come early. Thinking is off and effort is low for the same reason. On a computer only web search is allowed. On the dedicated phone Claude also gets a shell, so it can do real jobs; sending and calling go through the draft check below.

**Claude acts through short markers.** It writes `[[navigate: place]]` or `[[home]]` and the brain turns that into an event for the app. This needs no extra round trip, unlike a tool call. The prompt makes it offer first ("Want me to pull up the map?") and act only on a yes.

**The phone supplies local facts.** A search on the phone's own map finds nearby places in moments, and the list goes along with the question. Web search is slower and doesn't know where the car is. The list has no fuel prices, so the prompt tells Claude to say that instead of guessing.

**The everyday phone keeps the music.** It already plays to the car over Bluetooth. The dashboard phone doesn't need its own music app or an Apple Account.

**Internet comes over Bluetooth.** iPhones stop broadcasting their Wi-Fi hotspot when nobody is using it, so a phone that wakes up in the car often can't find it. Bluetooth has no such problem, but iOS doesn't restart the shared connection by itself. `tools/btnet.m` checks every few seconds and reconnects when the phone is charging and has no Wi-Fi. Measured speeds were 0.15–0.75 Mbps: fine for text, usable for speech, slow for map images.

## Lessons

**Listening**
- An iPhone app can't start the microphone while another app is on screen. Start it once and leave it on, swapping only the recognition request; otherwise "Hey Claude" goes deaf behind Maps.
- Only listen without the wake word right after Claude asks something, and then accept only short replies. An open microphone after every answer makes it respond to passengers. As a second filter, let the model reply `[[ignore]]` to words that weren't meant for it.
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

## Safety
- **The token is on a phone with no passcode.** Keep it in a file only the phone's user can read, send the phone only the settings it needs (not the SSH password), and make sure the owner knows to revoke the token in their Claude account settings if the phone is lost.
- On the phone, the brain listens on `127.0.0.1` only. On a computer it listens on the whole network and relies on `BRAIN_TOKEN`.
- Never commit Claude Code or NodeMobile. `phone-claude/build.sh` downloads them.
- Someone is driving. Keep answers to one or two sentences, never require reading, and never claim an action happened unless it did.

## When you finish a session
Update the state table in `README.md` with what was really tested, and add new lessons here. Leave out names, addresses, device identifiers, network details and anything from `.env`.
- Siri takes "play my DJ" for a song title and plays the wrong thing. Use an app's own remote control where it has one, and keep Siri for the rest.
- A long-running Bluetooth helper can miss the phone coming back. Let it quit when it has had no connection for a minute, and let its parent start it again.
