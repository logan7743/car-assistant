#!/bin/bash
# Build, copy to the phone over USB, and open the app.
set -euo pipefail
cd "$(dirname "$0")"; ./build.sh
COPYFILE_DISABLE=1 tar --no-xattrs -C build -cf - Car.app | ./phone.sh 'A=/var/jb/Applications/Car.app; rm -rf ~/Car.app; tar -xf - -C ~ || exit 1
killall Car 2>/dev/null; for f in Car Info.plist; do cp ~/Car.app/$f $A/.$f.new && mv $A/.$f.new $A/$f; done; cp -R ~/Car.app/_CodeSignature $A/
uicache -p $A; uiopen --bundleid local.car.assistant && echo "Opened on the phone"'
