#!/var/jb/bin/sh
# Marks the phone as managed by its owner ("supervised"), which iOS requires before an app may use kiosk mode.
# Runs on the phone as root. supervise.sh on | off. Settings will show that the phone is supervised.
export PATH=/var/jb/usr/bin:/var/jb/bin:/usr/bin:/bin
D=/var/containers/Shared/SystemGroup/systemgroup.com.apple.configurationprofiles/Library/ConfigurationProfiles/CloudConfigurationDetails.plist
KEEP=/var/jb/var/mobile/strip-backup; mkdir -p $KEEP; [ -f $KEEP/CloudConfigurationDetails.plist ] || cp -p $D $KEEP/
python3 - "$D" "${1:-on}" <<'P'
import os, plistlib, sys
path, on = sys.argv[1], sys.argv[2] == "on"
d = plistlib.load(open(path, "rb")); d["IsSupervised"] = on
plistlib.dump(d, open(path + ".new", "wb"), fmt=plistlib.FMT_BINARY)
s = os.stat(path); os.chown(path + ".new", s.st_uid, s.st_gid); os.chmod(path + ".new", 0o644); os.replace(path + ".new", path)
print("supervised", on)
P
killall profiled
