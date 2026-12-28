#!/bin/bash
# Download Node for iOS and Claude Code from their official sources, and prepare them for the phone in build/cc.
# Neither is part of this repo: Claude Code is Anthropic's and may not be redistributed. Needs Xcode, Node and curl.
set -euo pipefail
cd "$(dirname "$0")/.."
CC=${CC_OUT:-build/cc}
CLAUDE=2.1.112   # the last version that is plain JavaScript; newer ones are native programs with no iOS build
NODE=v18.20.4
NODE_SHA=8c5ca3a0d1e38de7f182a5642593e82593b820efd375a14b3ecafc4bcfee620e
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT; mkdir -p "$CC" "$D/node" "$D/claude"

curl -fsSL -o "$D/node.zip" "https://github.com/nodejs-mobile/nodejs-mobile/releases/download/$NODE/nodejs-mobile-$NODE-ios.zip" & a=$!
curl -fsSL -o "$D/claude.json" "https://registry.npmjs.org/@anthropic-ai/claude-code/$CLAUDE"
curl -fsSL -o "$D/claude.tgz" "https://registry.npmjs.org/@anthropic-ai/claude-code/-/claude-code-$CLAUDE.tgz"; wait $a
echo "$NODE_SHA  $D/node.zip" | shasum -a 256 -c - >/dev/null
want=$(node -p 'JSON.parse(require("fs").readFileSync(process.argv[1])).dist.integrity' "$D/claude.json")
[ "$want" = "sha512-$(openssl dgst -sha512 -binary "$D/claude.tgz" | openssl base64 -A)" ] || { echo "Claude Code download doesn't match npm's checksum" >&2; exit 1; }

unzip -q "$D/node.zip" -d "$D/node"; tar -xzf "$D/claude.tgz" -C "$D/claude"
cp "$D/node/NodeMobile.xcframework/ios-arm64/NodeMobile.framework/NodeMobile" "$CC/"
codesign -fs - "$CC/NodeMobile"
xcrun --sdk iphoneos clang -O2 -target arm64-apple-ios16.0 phone-claude/node.c -o "$CC/node"
codesign -fs - --entitlements phone-claude/node.entitlements "$CC/node"
node phone-claude/prepare.mjs "$D/claude/package/cli.js" "$CC/cli.js"
cp "$D/claude/package/package.json" phone-claude/compat.cjs "$CC/"
echo "Ready in $CC"
