#!/var/jb/bin/sh
# Opens the Car app after the phone starts, and again whenever the charger is plugged in.
export PATH=/var/jb/usr/bin:/var/jb/bin:/usr/bin:/bin
was=0
while :; do
  now=0; /var/jb/usr/bin/btnet power && now=1
  if [ $now = 1 ] && [ $was = 0 ]; then
    for try in 1 2 3 4 5 6; do
      uiopen --bundleid local.car.assistant; sleep 5
      if ps -A -o comm | grep -q "[C]ar.app/Car"; then echo "$(date '+%m-%d %T') opened"; break; fi
    done
  fi
  was=$now; sleep 4
done
