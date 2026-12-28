#!/bin/bash
# Connects your Spotify account, so Claude can find and play songs by name. Needs Spotify Premium.
# 1. At https://developer.spotify.com/dashboard create an app: any name, tick "Web API", redirect URI http://127.0.0.1:8793/callback
# 2. Run this and paste the app's Client ID. It isn't a secret; the Client Secret is never needed.
set -euo pipefail
cd "$(dirname "$0")"; umask 077
if ! grep -q '^SPOTIFY_CLIENT_ID=.' .env; then
  read -r -p "Paste the Spotify Client ID and press Return: " id
  [[ "$id" =~ ^[0-9a-f]{32}$ ]] || { echo "That doesn't look like a Client ID (32 letters and numbers)."; exit 1; }
  grep -v '^SPOTIFY_CLIENT_ID=' .env > .env.new; echo "SPOTIFY_CLIENT_ID=$id" >> .env.new; mv .env.new .env; chmod 600 .env
fi
python3 brain/music.py login
grep '^SPOTIFY_CLIENT_ID=' .env | ./phone.sh 'umask 077; cd ~/assistant; grep -v "^SPOTIFY_CLIENT_ID=" .env > .env.new; cat >> .env.new; mv .env.new .env; chmod 600 .env'
./phone.sh 'umask 077; cat > ~/assistant/spotify.json; chmod 600 ~/assistant/spotify.json' < spotify.json
rm -f spotify.json   # Spotify replaces these keys as they are used, so only the phone keeps a copy
./phone.sh 'cd ~/assistant && python3 brain/music.py devices && python3 brain/music.py recent | head -5'
echo "Done. You can close this window."
