# Jailbreak notes

Tested on one iPhone X (A11 chip) with iOS 16.7.16 and palera1n v3.0.0-beta.5 in rootless mode. Follow [palera1n's own guide](https://palera.in) for the steps; these are the parts that matter for a phone living in a car.

- **It doesn't survive a restart.** palera1n is semi-tethered: after a full restart the phone works as a normal iPhone, but tools, services and the Car app need the jailbreak loaded again from a computer over USB. A flat battery counts as a restart, so keep the phone charged.
- **No passcode, ever.** On A11 phones, palera1n needs the passcode off, and having set one since the last restore can also cause trouble. Treat the phone as readable by anyone who picks it up.
- **Don't update iOS.** Turn automatic updates off.
- **Rootless means `/var/jb`.** Programs, services and apps live under it. The `mobile` user's home over SSH is `/var/jb/var/mobile`.
- **Set the `mobile` password** when Sileo asks, and use an SSH key. `sudo` needs that password.
- **SSH over USB** (`iproxy 2222:22`) keeps working when the phone has no network.
- **You don't need an Apple Account** on the phone for any of this. Signing in failed on this phone for reasons never found, and nothing here depended on it.
- **Only install software you have the right to use.** A jailbreak makes pirated apps easy to install; they are also a common way to pick up malware.
