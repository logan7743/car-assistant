# Good first issues

Small, self-contained jobs for a first contribution. Each one is written so it can be copied into a GitHub issue with the `good first issue` label. Two of them need no phone at all.

## 1. Try the computer mode on Linux or Windows (WSL), no phone needed

`brain/brain.py` and `brain/try.py` have only been run on macOS. Follow the [Quickstart](../README.md#quickstart) step 1 on Linux or WSL and report what happened.

- **Done when:** the four commands run and answer, or there's an issue (or a PR) for the first thing that breaks.
- **Where:** `brain/brain.py`, `brain/try.py`. Look for macOS-only paths or commands.
- **Skills:** Python, a terminal, a signed-in Claude Code.

## 2. Test the live fuel prices, no phone needed

"Where's the cheapest gas?" is a common question in a car, and web search alone rarely finds fresh prices. `pump_prices()` in `brain/brain.py` asks Google Places for nearby stations and their fuel prices, but it has **never been run with a real key**.

- **Done when:** with a `GOOGLE_PLACES_KEY` in `.env` (Google's free monthly credit covers a test) and a location passed in, the brain on a computer names the cheapest nearby station; or there's a fix for whatever broke. Mid-grade isn't handled yet ("87 or 89?"); adding `MIDGRADE` is a welcome extra.
- **Where:** `pump_prices()` and `_pumps()` in `brain/brain.py`. `brain/try.py` takes a test location from the `AT` environment variable (`AT=lat,lon`).
- **Skills:** Python, a Google Cloud account. Don't paste your key or your location into the issue.

## 3. Device report: another palera1n phone

Everything was built and tested on one iPhone X with iOS 16.7. The iPhone 8 and 8 Plus have the same chip (A11) and the same jailbreak, so they're the most likely to work as is.

- **Done when:** a filled-in "Device report" issue, saying which parts worked. "Nothing worked, here's where it stopped" counts.
- **Where:** [What you need](../README.md#what-you-need) and [Set it up](../README.md#set-it-up).
- **Skills:** a spare phone you're happy to jailbreak, and a Mac.

## 4. Measure the battery while parked

When the car turns off, the phone stops its microphone, GPS and screen after 3 minutes. Nobody has measured how long it then lasts on battery, which matters because an empty phone loses its jailbreak.

- **Done when:** a table in the README's state section: battery % at the start, after 1 hour, after 8 hours, and the phone model and age of its battery. A simple logger script in `tools/` that writes the level every 10 minutes is a welcome extra.
- **Where:** the sleep logic in `app/` (search for "sleep"), the state table in `README.md`.
- **Skills:** a jailbroken phone and patience.

## 5. Notes for an Android port

Android needs no jailbreak to run a shell (Termux), and several projects already run agents on old Android phones that way. A short write-up of which parts of this project would carry over would help anyone who wants to try.

- **Done when:** a `reference/android.md` that goes through the pieces (`brain/` should mostly run as is; the Swift app, the Bluetooth tools in `tools/*.m`, and the dock mode would not) and names the Android equivalent for each, with links. No code needed.
- **Where:** the "How it fits together" table in `README.md`, `SKILL.md`.
- **Skills:** knowing Android or Termux. Reading Swift and Objective-C helps.
