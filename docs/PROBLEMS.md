# Problems and solutions

Everything that stood in the way of running Claude Code on an iPhone X (A11, iOS 16.7.16, palera1n rootless). The fixes are already in this repository; this explains them.

## Running on the phone

### `Bus error`, exit code 138

iOS never allows memory that is writable and executable at the same time. V8, the JavaScript engine in Node, expects exactly that. The patch keeps a list of V8's code memory and switches all of it between *writable* and *executable* with `mprotect`. This works, with three conditions:

1. **Start Node with `--predictable --single-threaded`.** The switch is for the whole process. A second thread writing code would make the code the main thread is running non-executable.
2. **V8's background jobs must stay off the worker threads.** Even with `--single-threaded`, V8 keeps one background worker for WebAssembly, because its limit is `max(1, setting)`. The crash is random, which makes it hard to find. In the patch, `src/node_platform.cc` gives jobs no worker threads on iOS, so they run only on the thread that waits for them.
3. **Freed code memory must leave the list.** Otherwise the address is reused for normal data, the next switch makes that data read-only, and a write fails somewhere unrelated (here: `NewLargeObjectSpace::Flip` during garbage collection). See `UnregisterJitRange`.

Before fixes 2 and 3, `node/test/wasm-race.mjs` crashed in 4 of 5 runs; after them, 12 of 12 passed.

A side effect: some WebAssembly stays at V8's first, slower optimisation level.

Programs that use Node's `worker_threads` are a remaining risk: each worker runs its own JavaScript, and the switch affects all of them.

To read a crash, look in `/var/mobile/Library/Logs/CrashReporter` for `node-*.ips`. `KERN_PROTECTION_FAILURE` with *Instruction Abort* means cause 1 or 2. *Data Abort* on a write means cause 3.

### WebAssembly reports "out of memory", and `fetch` fails

For speed, V8 reserves a very large address range for each WebAssembly memory, and iOS limits how much a process may reserve. `--disable-wasm-trap-handler` makes V8 use normal sizes. Node's `fetch` uses WebAssembly, so without this no network request works.

### Segmentation fault in `Intl.Segmenter`

Node is built with a small language data set (`small-icu`) that has no text segmentation data, and using it crashes instead of raising an error. Claude Code uses it early on. Solution: the full data file, `--icu-data-dir=<folder with icudt77l.dat>`. The file comes with Node's source.

### `spawn /bin/sh ENOENT`

A rootless jailbreak cannot add `/bin/sh`; it is at `/var/jb/bin/sh`. `runtime/shell-fix.cjs` is loaded before Claude Code (`--require`) and gives Node's `child_process` the right default. Claude Code's own files are not changed. `SHELL` must also point to a real shell.

### `ReferenceError: WebAssembly is not defined`

`--jitless` turns WebAssembly off, and parts of Node load it on their own. `--jitless` is fine for small scripts, not for Claude Code or the core here.

### Claude Code after 2.1.112 does not start

From 2.1.113 the npm package contains a native program per platform and no JavaScript version. There is no official one for iOS. Other projects adapt the macOS program so that it runs on some devices (see *Similar projects* in the README); that is not done here. Automatic updates are off (`DISABLE_AUTOUPDATER=1`).

### Claude Code refuses a plain `sleep`

Not a fault: it blocks long `sleep` commands by itself. This only matters when you write tests.

### A service does nothing and exits with code 1

`launchd` starts services with almost no `PATH`, so even `dirname` is not found. Set `PATH` at the top of the script, as `core/start.sh` does.

### The app shows a white page (WKWebView)

An app installed to `/var/jb/Applications` could not start WebKit's helper processes here. The app's log repeats `web process failed to launch`, with every set of entitlements tried. The app is therefore native. `SFSafariViewController` does work, because Safari runs the page, and the app uses it for links.

### Programs you build are killed at once

They are not signed. Run `ldid -S <program>`. For Go also set `GOFLAGS=-ldflags=-r=/var/jb/usr/lib`, or the program stops with `Library not loaded: @rpath/libiosexec.1.dylib`.

### `cmake` fails with `/bin/sh: No such file or directory`

cmake writes `/bin/sh` into every Makefile, and setting `MAKEFLAGS` did not help. `runtime/tools/make` is a tiny helper that is found before the real `make` and passes the right shell.

### `tmux`: `File name too long`

Its default socket path is too long on a rootless jailbreak. Set `TMUX_TMPDIR=/tmp`.

### A tone or banner while the app is closed

iOS suspends the app, so the app cannot do it. The core starts a small second program (`app/attention.m`), which plays the tone with AudioToolbox and posts the banner through `UNUserNotificationCenter` with the app's bundle id. It has the entitlement `com.apple.private.usernotifications.bundle-identifiers` for this.

### iOS asks to allow notifications at every start

The answer was never stored. The phone's log said "Approved by user", then "Do not register notification settings for an app that is using a custom data provider" and "Authorization granted: 0". The app's `Info.plist` needs `SBAppUsesLocalNotifications` set to true. With it the log says "Application installed using default data provider". The app asks only when it starts.

### A new widget does not appear after an update

iOS kept the old widget program running and asked that one what it offers. `install.sh` now stops it before `uicache`.

### The widget shows an old state

A request to redraw the widget from outside the home screen is ignored without an error unless the program has the permission `com.apple.chronoservices` (in `app/app.entitlements`). Without it the widget only changes every 15 minutes. With it, iOS still waits while the widget is not visible: in our test it was redrawn in the same second the home screen was shown.

### The camera opens, but pressing the shutter does nothing

The picture is taken, but the app never gets it, and a second one is not possible. The system log showed `IOSurface open failed: e00002e2 (likely sandbox violation)`. An app signed with `platform-application` must list the system drivers it uses: see `com.apple.security.iokit-user-client-class` in `app/app.entitlements`. `IOSurfaceRootUserClient` is the one named in the log.

### The widget is not offered on the home screen

The system log (`oslog` from Procursus) showed `Failed to launch extension … NSPOSIXErrorDomain Code=111`: the program inside `Widget.appex` was not executable. After `chmod 755` and `uicache -p <app>` iOS accepted it. Share and widget extensions in `/var/jb/Applications` work with the same entitlements as the app; no App Group is needed.

### `go: cannot find GOROOT directory`, `tmux: invalid LC_ALL`

Set `GOROOT=/var/jb/usr/lib/go` and `LC_CTYPE=UTF-8`. `runtime/claude` and `config.json` already do.

## Building Node for iOS on Linux

| What you see | Why | Solution |
|---|---|---|
| C++20 *concepts* errors in simdjson | the SDK's libc++ is too old (14.5 SDK) | iPhoneOS16.5.sdk |
| `mach/mach.h` not found while building host tools | Node picks source files by *target* system for the tools that run on your computer too | host tools use the Linux files (`uv.gyp`, `v8.gyp`) |
| `-f may not be used without -shared` when linking `node_js2c` | Apple's `-framework` options reach the Linux linker | only for the target (`common.gypi`) |
| `archive has no index` | GNU `ar` cannot index iOS object files | `AR=llvm-ar-18`, `RANLIB=llvm-ranlib-18` |
| hundreds of thousands of undefined references when linking `mksnapshot` | GNU `ld` depends on the order of libraries, and the grouping options are removed for iOS | link host tools with `ld.lld` |
| three undefined trap-handler symbols | V8's rule for "x64 computer, arm64 target" does not list iOS | `ios` added in `v8.gyp` |
| `SecTrustSettings...` errors | macOS-only functions behind `#ifdef __APPLE__` | `TARGET_OS_OSX` (`crypto_context.cc`) |
| `sys/random.h` not found in c-ares | not in the iOS SDK | turned off in `ares_config.h` |

Build in a Linux folder. In WSL, a build under `/mnt/c` is very slow.
