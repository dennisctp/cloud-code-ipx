#!/var/jb/usr/bin/bash
# The core on the phone runs as a launchd service (com.cloudcodeipx.core).
#   start.sh        make sure it runs and is ready      start.sh stop   stop it until the next start
#   start.sh run    used by the service itself
export PATH=/var/jb/usr/local/bin:/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:/usr/bin:/bin:/usr/sbin:/sbin   # launchd gives almost none
D="$(cd "$(dirname "$0")/.." && pwd)"; N=/var/jb/var/mobile/cloud-code-ipx/runtime/node; P=8790
S=/var/jb/Library/LaunchDaemons/com.cloudcodeipx.core.plist; mkdir -p "$D/data"
if [ "$1" = run ]; then
  export HOME=/var/jb/var/mobile
  # These flags are required by our JIT build of Node on this phone.
  exec "$N" --predictable --single-threaded --disable-wasm-trap-handler "$D/core/core.mjs" "$D/data" $P > "$D/data/core.log" 2>&1 < /dev/null
fi
loaded() { sudo -n launchctl print system/com.cloudcodeipx.core > /dev/null 2>&1; }
if [ "$1" = stop ]; then loaded && sudo -n launchctl bootout system/com.cloudcodeipx.core; for i in $(seq 100); do loaded || break; sleep 0.1; done; echo stopped; exit; fi
loaded || sudo -n launchctl bootstrap system "$S"
for i in $(seq 100); do (exec 3<>/dev/tcp/127.0.0.1/$P) 2>/dev/null && { echo ready; exit; }; sleep 0.1; done
cat "$D/data/core.log"; exit 1
