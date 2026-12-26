#!/bin/bash
# Install or update on the phone. Sessions, history, login and projects on the phone are kept.
#   PHONE=<ssh name> ./install.sh            the app and the core
#   PHONE=<ssh name> ./install.sh --runtime  also Node and Claude Code (first time, or after rebuilding them)
set -eo pipefail; cd "$(dirname "$0")"; PHONE="${PHONE:-iphone-x}"
[ -d build/CloudCode.app ] || { echo "build the app first: app/build.sh"; exit 1; }
ssh "$PHONE" 'mkdir -p ~/cloud-code-ipx/runtime ~/cloud-code-ipx/data; chmod 700 ~/cloud-code-ipx/data; [ ! -f ~/cloud-code-ipx/core/start.sh ] || bash ~/cloud-code-ipx/core/start.sh stop'
if [ "$1" = --runtime ]; then
  for f in node icu/icudt77l.dat cc/cli.js; do [ -f build/runtime/$f ] || { echo "missing build/runtime/$f"; exit 1; }; done
  tar -cf - -C build/runtime node icu cc | ssh "$PHONE" 'cd ~/cloud-code-ipx/runtime && rm -rf node icu cc && tar -xf - && chmod +x node'
fi
tar -cf - runtime/claude runtime/shell-fix.cjs runtime/limits.cjs runtime/tools core plugins screen config.json -C app com.cloudcodeipx.core.plist -C ../build CloudCode.app | ssh "$PHONE" 'set -e; cd ~/cloud-code-ipx; rm -rf core plugins screen; tar -xf -; chmod +x core/start.sh runtime/claude runtime/tools/*
sudo -n sh -c "rm -rf /var/jb/Applications/CloudCode.app; mv CloudCode.app /var/jb/Applications/; mv com.cloudcodeipx.core.plist /var/jb/Library/LaunchDaemons/; chown -R root:wheel /var/jb/Applications/CloudCode.app /var/jb/Library/LaunchDaemons/com.cloudcodeipx.core.plist; chmod 644 /var/jb/Library/LaunchDaemons/com.cloudcodeipx.core.plist; chmod 755 /var/jb/Applications/CloudCode.app/CloudCode /var/jb/Applications/CloudCode.app/Attention /var/jb/Applications/CloudCode.app/PlugIns/Share.appex/Share; W=/var/jb/Applications/CloudCode.app/PlugIns/Widget.appex/Widget; [ ! -f \$W ] || chmod 755 \$W"
for p in $(/bin/ps axo pid,command | grep "CloudCode.app/PlugIns/[A-Z]" | grep -v grep | sed "s/^ *//; s/ .*//"); do sudo -n kill $p || true; done   # iOS would ask the old widget program what it offers
sudo -n uicache -p /var/jb/Applications/CloudCode.app; core/start.sh'
# With a tweak loader (ElleKit) the widget's round arrow works without opening the app. A new version counts after the home screen restarts: sbreload
if [ -f build/CloudCodeRefresh.dylib ]; then tar -cf - -C build CloudCodeRefresh.dylib CloudCodeRefresh.plist | ssh "$PHONE" 'T=/var/jb/usr/lib/TweakInject; cd /tmp && tar -xf - || exit 1
if [ -d $T ] && ! cmp -s CloudCodeRefresh.dylib $T/CloudCodeRefresh.dylib; then sudo -n sh -c "mv CloudCodeRefresh.dylib CloudCodeRefresh.plist $T/; chown root:wheel $T/CloudCodeRefresh.*; chmod 755 $T/CloudCodeRefresh.dylib; chmod 644 $T/CloudCodeRefresh.plist"; echo "add-on installed: run sbreload on the phone"; fi; rm -f CloudCodeRefresh.dylib CloudCodeRefresh.plist'; fi
