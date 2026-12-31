# Changelog

All notable changes, newest first. This is an R&D project, so a version marks a point worth pointing at, not a promise of stability.

## v0.1.0 (2026-12-31)

First public version. Works on one iPhone X (iOS 16.7, palera1n rootless), in one car.

- Claude Code runs on the jailbroken phone itself, with the owner's subscription, and controls the phone: a shell, other apps (Spotify, Audible, YouTube) behind its own dashboard, and the system Bluetooth stack.
- The phone acts as the car for the main iPhone over Bluetooth: calls, texts, contacts, notifications. Sending a text needs a second spoken yes.
- "Hey Claude" and requests are heard on the phone by a small speech model (sherpa-onnx, Parakeet 110M).
- Internet from the main phone by hotspot or Bluetooth, with the Bluetooth link brought back automatically.
- Dashboard with map, directions, now playing, idle characters, wardrobe and a settings page.
- Computer-only mode (`brain/try.py`) to try the brain with no phone.
- First real drives on Dec 30, 2026: the first was rough (answers took 19–39 s); the second answered simple questions in 4–7 s and web questions in 8–18 s. Known problems from those drives are in the README's state table.
- Installs as a Claude Code plugin: `/plugin install car-assistant --marketplace logan-7743/car-assistant`.
