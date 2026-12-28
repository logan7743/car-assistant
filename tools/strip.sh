#!/var/jb/bin/sh
# Strips a dedicated car phone down. Runs on the phone, as root.
#   strip.sh services   stop background programs this phone has no use for (until the next restart)
#   strip.sh layout     empty the home screen except Car (shows after the home screen restarts)
#   strip.sh undo       start the programs again and put the old home screen back (also needs that restart)
# Removing Apple's apps is separate (removeapps), because undo cannot bring those back: that takes the App Store.
export PATH=/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/usr/bin:/bin
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
KEEP=/var/jb/var/mobile/strip-backup; LAYOUT=/var/mobile/Library/SpringBoard/IconState.plist; mkdir -p $KEEP

# Only programs whose whole job is something a car screen never does. bootout, not disable: a restart undoes any mistake.
# Left alone on purpose: speech, Siri assets (triald), sound, Bluetooth, Wi-Fi, phone, location, maps, sign-in,
# security, power and heat, crash reports, Find My, emergency services, and healthd (emergency services ask it).
JOBS="
healthappd fitnesscoachingd fitcore sleepd
homed
bookassetd watchlistd videosubscriptionsd tvremoted gamed
remindd weatherd email.maild financed
photoanalysisd mediaanalysisd
suggestd parsecd parsec-fbf intelligenceplatformd
ap.promotedcontentd ap.adprivacyd amsengagementd ndoagent
ScreenTimeAgent UsageTrackingAgent FamilyControlsAgent familycircled askpermissiond StatusKitAgent
nanotimekitcompaniond wcd
passd nfcd coreidvd
mobile.softwareupdated softwareupdateservicesd
"
# In order: Health and fitness; smart home; books, TV and games; reminders, weather, mail, wallet spending;
# sorting photos (heavy, and there are none); typing and search suggestions; ads and Apple promotions;
# screen time and family sharing; Apple Watch; Apple Pay and digital ID;
# iOS updates, which would remove the jailbreak.

case "$1" in
services)
  stopped=0
  for j in $JOBS; do
    launchctl print system/com.apple.$j >/dev/null 2>&1 || continue
    if launchctl bootout system/com.apple.$j >/dev/null 2>&1; then stopped=$((stopped+1)); else echo "could not stop $j"; fi
  done
  echo "stopped $stopped";;
layout)
  [ -f $KEEP/IconState.plist ] || cp -p $LAYOUT $KEEP/IconState.plist
  python3 - $LAYOUT <<'P'
import os, plistlib, sys, uuid
path, car = sys.argv[1], "local.car.assistant"
d = plistlib.load(open(path, "rb"))
hide = set(d.get("ignored", []))
def walk(x):   # every app icon anywhere on the screen, including inside folders
    for i in x:
        if isinstance(i, str): hide.add(i)
        elif isinstance(i, list): walk(i)
        elif isinstance(i, dict) and "iconLists" in i: walk(i["iconLists"])
walk(d.get("iconLists", [])); walk(d.get("buttonBar", []))
hide.discard(car)
d.update(iconLists=[[car]], buttonBar=[], today=[], ignored=sorted(hide), listUniqueIdentifiers=d.get("listUniqueIdentifiers", [])[:1] or [str(uuid.uuid4()).upper()])
d.pop("listMetadata", None)
plistlib.dump(d, open(path + ".new", "wb"), fmt=plistlib.FMT_BINARY)
os.chown(path + ".new", 501, 501); os.chmod(path + ".new", 0o644); os.replace(path + ".new", path)
print("hidden", len(hide), "icons, kept Car")
P
  ;;
undo)
  for j in $JOBS; do
    launchctl print system/com.apple.$j >/dev/null 2>&1 && continue
    p=/System/Library/LaunchDaemons/com.apple.$j.plist; [ -f $p ] && { launchctl bootstrap system $p >/dev/null 2>&1 || echo "could not start $j"; }
  done
  [ -f $KEEP/IconState.plist ] && cp -p $KEEP/IconState.plist $LAYOUT
  echo "restored";;
*) sed -n '2,6p' "$0"; exit 1;;
esac
