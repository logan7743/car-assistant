# Running Claude Code on a jailbroken iPhone

Unofficial, and it could stop working whenever the old version stops being accepted.

## Why version 2.1.112
Newer Claude Code releases are native programs for macOS, Linux and Windows, with nothing for iOS. 2.1.112 was the last release on npm in plain JavaScript, so it runs wherever a suitable Node does. It lacks some newer options: `--restricted`, for example, doesn't exist, so the brain leaves it out on the phone.

## The engine
[nodejs-mobile](https://github.com/nodejs-mobile/nodejs-mobile) v18.20.4 packages Node 18 as an iOS library. `node.c` is a tiny program that loads it, so it can be used like the normal `node` command.

- iOS normally blocks programs from generating code as they run, so the library starts in a slow mode. With the `dynamic-codesigning` entitlement, `--no-jitless` turns full speed back on. Set `NODE_NO_JIT=1` to compare.
- `node_start` expects all its arguments in one continuous block of memory.

## What's missing, and the fixes

| Problem | Fix |
|---|---|
| No Unicode tables, so `\p{...}` patterns are syntax errors and nothing loads | `prepare.mjs` rewrites them as plain character ranges in your local copy |
| WebAssembly crashes with a bus error, and Node's own web code uses it while loading | `compat.cjs` replaces it with a stub whose `compile` never finishes. Rejecting instead causes an unhandled error |
| Node's `fetch` depends on that WebAssembly | `compat.cjs` has its own, built on `https`, with streaming, gzip, redirects and cancelling |
| No `Intl` | `compat.cjs` has a small stand-in. Dates come from `TZ`, which the brain reads from the phone's time zone |

## Running it

```bash
cd ~/cc
export HOME=~/cc CLAUDE_CODE_OAUTH_TOKEN="$(sed -n 's/^CLAUDE_CODE_OAUTH_TOKEN=//p' ~/assistant/.env)"
./node -r ./compat.cjs cli.js -p "Say hi" --model haiku --tools ""
```

A single cold question like this took about 8 seconds, mostly starting up and thinking. With one process kept open and thinking off, first words took about 2–3 seconds over Bluetooth, and up to 5 on the first question. Claude Code used roughly 90 MB of memory.

`haiku` in this version means Claude Haiku 4.5. In one short comparison, `claude-haiku-5-5` also worked but was slower to its first words. That was four questions each. It was later chosen anyway, because in one gas-price test it alone named a station, a price and the price's age.
