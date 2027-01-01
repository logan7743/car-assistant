#!/bin/bash
# First-time install on a jailbroken phone: Claude Code, the brain, Bluetooth internet, the Car app and their launch services.
# UNTESTED as one script. It repeats, in order, the steps that were run by hand and worked on one iPhone X.
# Needs `iproxy 2222:22` running, a filled-in .env (including SSH_PASS), and phone-claude/build.sh and login.sh done first.
set -euo pipefail
cd "$(dirname "$0")"; HOME_DIR=/var/jb/var/mobile
[ -f build/cc/cli.js ] || { echo "Run phone-claude/build.sh first" >&2; exit 1; }
grep -q '^CLAUDE_CODE_OAUTH_TOKEN=.' .env || { echo "Run phone-claude/login.sh first" >&2; exit 1; }

for t in btnet speechmodel openapp btmusic btphone btnotes loud media tap awake look staywake; do
  xcrun --sdk iphoneos clang -O2 -fobjc-arc -target arm64-apple-ios16.0 -framework Foundation -framework AVFoundation -framework CoreFoundation -framework CoreBluetooth -framework IOKit -framework Vision -framework CoreImage -framework Metal -framework CoreGraphics -framework IOSurface -framework ImageIO -Wno-deprecated-declarations "tools/$t.m" -o "build/$t"
  codesign -fs - --entitlements "tools/$t.entitlements" "build/$t"
done
xcrun --sdk iphoneos clang -O2 -target arm64-apple-ios16.0 tools/usage.c -o build/usage
codesign -fs - --entitlements tools/usage.entitlements build/usage
xcrun --sdk iphoneos clang -O2 -target arm64-apple-ios16.0 tools/roomy.c -o build/roomy && codesign -fs - --entitlements tools/usage.entitlements build/roomy

send() { COPYFILE_DISABLE=1 tar --no-xattrs -cf - "$@"; }   # uncompressed: the phone may have no gzip
./phone.sh 'mkdir -p ~/cc ~/assistant/brain ~/setup'
send -C build/cc node NodeMobile cli.js package.json compat.cjs | ./phone.sh 'tar -xf - -C ~/cc'
python3 brain/brain.py voices || mkdir -p brain/voice   # the friendly first lines, spoken without waiting for the internet
send -C brain brain.py music.py phone.py try.py driving voice | ./phone.sh 'tar -xf - -C ~/assistant/brain'
send -C build btnet speechmodel usage roomy openapp btmusic btphone btnotes loud media tap awake look staywake | ./phone.sh 'tar -xf - -C ~/setup'
send tools/strip.sh tools/local.car.btnet.plist tools/local.car.open.plist tools/local.car.staywake.plist tools/awake-policy.example.json brain/local.car.brain.plist | ./phone.sh 'tar -xf - -C ~/setup'
# The phone gets only what the brain needs. SSH_PASS stays on this computer.
{ grep -E '^(BRAIN_TOKEN|BRAIN_MODEL|GOOGLE_PLACES_KEY|AZURE_SPEECH_KEY|AZURE_SPEECH_REGION|AZURE_SPEECH_VOICE|CLAUDE_CODE_OAUTH_TOKEN)=' .env
  printf 'PHONE_CLAUDE=%s/cc\nBRAIN_HOST=127.0.0.1\n' "$HOME_DIR"; } | ./phone.sh 'umask 077; cat > ~/assistant/.env; chmod 600 ~/assistant/.env'

# Launch services in this folder are loaded again whenever the jailbreak is.
./phone.sh --root "install -d -m 755 -o mobile -g mobile /var/jb/Applications/Car.app
install -m 755 $HOME_DIR/setup/btnet /var/jb/usr/bin/btnet
install -m 755 $HOME_DIR/setup/roomy /var/jb/usr/bin/roomy
install -m 755 $HOME_DIR/setup/btmusic /var/jb/usr/bin/btmusic
install -m 755 $HOME_DIR/setup/btphone /var/jb/usr/bin/btphone
install -m 755 $HOME_DIR/setup/btnotes /var/jb/usr/bin/btnotes
install -m 755 $HOME_DIR/setup/loud /var/jb/usr/bin/loud
install -m 755 $HOME_DIR/setup/media /var/jb/usr/bin/media
install -m 755 $HOME_DIR/setup/awake /var/jb/usr/bin/awake
install -m 755 $HOME_DIR/setup/look /var/jb/usr/bin/look
install -m 755 $HOME_DIR/setup/staywake /var/jb/usr/bin/staywake
[ -f $HOME_DIR/assistant/awake-policy.json ] || install -m 644 -o mobile -g mobile $HOME_DIR/setup/tools/awake-policy.example.json $HOME_DIR/assistant/awake-policy.json
install -o root -g wheel -m 4755 $HOME_DIR/setup/tap /var/jb/usr/bin/tap   # touch events need root; this lets the assistant press the screen
install -m 755 $HOME_DIR/setup/openapp /var/jb/usr/bin/openapp
install -m 755 $HOME_DIR/setup/tools/strip.sh /var/jb/usr/bin/carstrip
for s in tools/local.car.btnet brain/local.car.brain tools/local.car.open tools/local.car.staywake; do
  n=\$(basename \$s); install -m 644 -o root -g wheel $HOME_DIR/setup/\$s.plist /var/jb/Library/LaunchDaemons/\$n.plist
  launchctl bootout system/\$n 2>/dev/null; launchctl bootstrap system /var/jb/Library/LaunchDaemons/\$n.plist
done; true"
./deploy.sh
echo "Turning on Dictation and downloading Apple's offline speech model (needs internet, can take several minutes)"
./phone.sh '~/setup/speechmodel en-US'
./phone.sh 'cd ~/assistant && python3 brain/try.py 8791 "Hey, how are you?"'
echo "Optional, for a phone used only as a dock: see 'Dock mode' in README.md for tools/strip.sh and tools/local.car.strip.plist"
