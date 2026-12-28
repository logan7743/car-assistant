#!/bin/bash
# Compile the app and ad-hoc sign it. The result only runs on a jailbroken phone.
set -euo pipefail
cd "$(dirname "$0")"; while IFS='=' read -r k v; do case "$k" in BRAIN_URL|BRAIN_TOKEN|DRIVER_NAME|HIDE_MAP_LABEL) export "$k=$v";; esac; done < .env
OUT=build/Car.app; rm -rf "$OUT"; mkdir -p "$OUT"
# With the engine from tools/build-ears.sh the phone uses its own speech model; without it, Apple's dictation.
EARS=(); [ ! -f build/ears/libears.a ] || EARS=(-D EARS -import-objc-header app/Ears.h -Xcc -Ibuild/ears/include build/ears/libears.a -lc++ -framework CoreML -framework Accelerate)
xcrun --sdk iphoneos swiftc -O ${DEV:+-D DEVTOOLS} ${EARS[@]+"${EARS[@]}"} -swift-version 5 -parse-as-library -target arm64-apple-ios16.0 \
  -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" app/*.swift -o "$OUT/Car"
python3 - "$OUT/Info.plist" <<'P'
import os, plistlib, sys
plistlib.dump({
    "CFBundleIdentifier": "local.car.assistant", "CFBundleName": "Car", "CFBundleDisplayName": "Car",
    "CFBundleExecutable": "Car", "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
    "CFBundleShortVersionString": "0.1", "MinimumOSVersion": "16.0", "LSRequiresIPhoneOS": True,
    "CFBundleSupportedPlatforms": ["iPhoneOS"], "UIDeviceFamily": [1], "UILaunchScreen": {},
    "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"],
    "UIStatusBarHidden": True, "UIRequiresFullScreen": True, "UIBackgroundModes": ["audio", "location"],
    "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True, "NSAllowsArbitraryLoads": True},
    "NSMicrophoneUsageDescription": "Listens for Hey Claude.",
    "NSSpeechRecognitionUsageDescription": "Turns your request into text.",
    "NSLocationWhenInUseUsageDescription": "Shows the map and finds places near you.",
    "NSLocalNetworkUsageDescription": "Talks to your Claude brain.",
    "EarsFolder": "/var/jb/var/mobile/assistant/ears",
    "DriverName": os.environ.get("DRIVER_NAME", ""), "HideMapLabel": os.environ.get("HIDE_MAP_LABEL") == "1",
    "BrainURL": os.environ["BRAIN_URL"], "BrainToken": os.environ["BRAIN_TOKEN"],
    **({"CFBundleURLTypes": [{"CFBundleURLName": "local.car.assistant", "CFBundleURLSchemes": ["car"]}]} if os.environ.get("DEV") else {}),
}, open(sys.argv[1], "wb"))
P
codesign --force --sign - --entitlements car.entitlements --identifier local.car.assistant "$OUT"
echo "Built $OUT"
