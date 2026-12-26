<img src="app/logo.png" width="96" alt="A cloud with an X made of code brackets">

# cloud-code-ipx

**Claude Code on the iPhone X and its A11 chip.** Not through SSH to another computer, but on the jailbroken phone itself, with a small native app to use it. Made and tested on a real iPhone X.

This repository contains:

- a patch and build scripts for **Node.js 22 with JIT and WebAssembly** on iOS arm64, built on Linux or WSL (no Mac needed)
- what Claude Code needs around it to run on a rootless jailbreak
- an iPhone **app** (sessions, chat, approvals) and the small **core** service behind it

> Unofficial. Not made, endorsed or supported by Anthropic. Claude and Claude Code are Anthropic's. Claude Code itself is **not** included: a script downloads the original package from npm, and you sign in with your own account under Anthropic's terms.

## Does it work?

Tested on one phone: **iPhone X (iPhone10,6, A11), iOS 16.7.16, palera1n rootless**.

| | |
|---|---|
| Prompts, follow-up questions, resuming a conversation | works |
| Running commands, writing and reading files, approvals | works |
| Stopping a task | works |
| Three Claude Code sessions at once | works, about 230 MB together |
| Python, Git, C, Go and more on the phone | works, see [Tools](#tools-for-claude-code) |
| Making a web page and opening it in the app | works |
| Plan mode, effort, rewind, fork, skills, connectors | works; connectors that need a sign-in are not tested |
| Share menu entry, `cloudcode://` links | works |
| Home screen widget | iOS accepts it and it draws; not tested on the home screen for long |
| Photos, camera, dictation | works |
| Running for days | not tested |
| Remote Control | not tested; tokens from `claude setup-token` do not support it |
| Other phones and iOS versions | not tested, see [Other devices](#other-devices) |

It uses Claude Code **2.1.112**, the last version published as JavaScript. Newer versions are native programs, and there is no official one for iOS. This project does not run them, so it stays on 2.1.112. Other projects do run newer versions on some devices, by adapting the macOS program: see [Similar projects](#similar-projects).

## Before you start

**Please understand the risks.** A jailbreak removes protections from the phone. Claude Code can run commands as the `mobile` user, and the install below lets that user become root without a password. Use a spare phone without personal data.

On the phone:

- a rootless jailbreak (files under `/var/jb`) with the Procursus package source
- OpenSSH, with your SSH key in `~/.ssh/authorized_keys` of the user `mobile`
- `sudo` without a password for `mobile`, used to install the app and its service. As root, add this line with `visudo` (`/var/jb/etc/sudoers`): `mobile ALL=(ALL) NOPASSWD: ALL`

A11 phones (iPhone 8, 8 Plus, X) with palera1n are *semi-tethered*: after every restart the jailbreak has to be applied again from a computer. Face ID and the passcode cannot be used while jailbroken. On this phone the jailbreak only worked after erasing it and setting it up without a passcode; before that, the palera1n app never appeared.

On the computer (Ubuntu 24.04, or WSL with Ubuntu 24.04):

```bash
sudo apt install git python3 make ccache curl bzip2 openssl clang-18 lld-18 llvm-18 gcc g++
```

- [Theos](https://theos.dev/docs/installation-linux) for its `ldid`, and **iPhoneOS16.5.sdk** in `/opt/theos/sdks`
- a few GB of free disk space (the finished build folder was about 2 GB here), and patience: the first build compiles all of V8
- an SSH entry for the phone in `~/.ssh/config`, called `iphone-x` here

If `ldid` is not on your `PATH`, set it: `export LDID=/opt/theos/toolchain/linux/iphone/bin/ldid`

## Install

```bash
node/setup.sh                    # 1. download Node 22.19.0, apply the patch, configure
node/make.sh                     # 2. build and sign Node (JOBS=4 for more cores)
runtime/get-claude-code.sh       # 3. download Claude Code 2.1.112 from npm and check it
PHONE=iphone-x app/widget/build.sh   # optional: the home screen widget, compiled on the phone (see below)
app/build.sh                     # 4. build the app
PHONE=iphone-x ./install.sh --runtime     # 5. copy everything to the phone and start it
```

The widget is written in Swift, which is compiled on the phone: `sudo apt-get install swift-5.9.2` there first. Without it you get the app without a widget.

On WSL, run the scripts inside WSL. The SSH entry and key must then exist there too.

### Sign in

Claude Code does the sign-in; this project only starts it. Two ways:

**With a token (tested).** On a computer with Claude Code, run `claude setup-token` and approve it in the browser. Then store the token on the phone:

```bash
ssh -t iphone-x 'umask 077; read -rs T; printf %s "$T" > ~/cloud-code-ipx/data/claude-token'
```

Paste the token and press Enter; nothing is shown. It is saved on your phone only and handed to Claude Code as `CLAUDE_CODE_OAUTH_TOKEN`. Treat it like a password. To sign out, delete the file.

**On the phone.** `ssh -t iphone-x '~/cloud-code-ipx/runtime/claude auth login'` shows a link to open on any device. This starts correctly; the full sign-in was not tested.

### Check it

```bash
ssh iphone-x '~/cloud-code-ipx/runtime/claude -p "Reply with one word: hello"'
```

Then open **Cloud Code** on the phone and tap **+**.

## Using the app

- **New session:** tap **+** and choose a type. Each session gets its own folder in `/var/mobile/Projects`, named after it, just like starting Claude Code inside a project folder. You can enter another folder instead.
- **Approvals:** Claude Code asks before it changes something. **Allow all** stops the questions until that session is closed. It then does anything without asking, so use it with care.
- **Buttons above the input:** mode, model and effort for this session. In *Plan first* Claude shows a plan and waits for your OK before it changes anything.
- **/ and @:** type `/` for commands and skills, `@` for a project file. **Microphone:** dictation; choose the language in Settings.
- **List:** swipe left to delete or rename, swipe right to close or reopen, press and hold for a menu, keep holding and drag to rearrange. Bold means something new. Orange is working, blue is *Background task* (something it started still runs, but you can type), green is ready. Deleting a session also deletes Claude Code's own record of the chat; the project folder stays.
- **Tool results** are short, coloured blocks; tap one to open or close it. Changed lines are green and red.
- **Folder button:** the project's files. Tap to view text, code and pictures; swipe or use *Edit* to delete. Deleting here is final.
- **+ button:** a photo, or any file up to 20 MB, five at a time. They are saved in the project's `Photos` or `Files` folder and sent with your message.
- **Press and hold a message** to copy or share it. On your own messages also: *Go back to here* removes what came after it, and can put back files Claude edited (not what commands changed). *New session from here* leaves this session as it is.
- **⋯ menu:** all changes in one list (tap a line to comment, then send your comments), usage, connectors, a copy of the session, share the conversation.
- **Search** in the list looks through all sessions.
- **Skills, connectors, memory** are in Settings. A skill is a `SKILL.md` that teaches Claude how to do something; each session has its own set: turn them on in the session's menu, under Skills, and search when there are many. Claude can also propose one and turn it on for its session after you agree. In Settings you turn one on for all sessions. Those that are not on for all sessions are in `~/.claude/skills-off`; put more there to choose from. Connectors are MCP servers; only add ones you trust. An access key you enter is stored by Claude Code in `~/.claude.json` on the phone.
- **Share menu:** choose *Cloud Code* in another app, then the session. Nothing is sent until you send it. **Widget:** press and hold the home screen, tap **+** and look for Cloud Code. It shows your sessions and how much of your plan's limits is used. The round arrow in the corner of the medium and large widget asks for new numbers: widgets of iOS 16 can only open their app, so it opens for a moment and goes back. With ElleKit (`sudo apt-get install ellekit`) `install.sh` also installs a small add-on for the home screen, and the app stays closed. The numbers come with each reply on the phone, so use on other devices shows after the next reply. The arrow on the Usage page asks for them with one very small question.
- **Shortcuts app:** use *Open URL* with `cloudcode://open?session=<name>&text=<text>` or `cloudcode://new?name=<name>&text=<text>`.
- **Settings** (gear in the list): mode, model, effort, tone, rumble, banner, theme, text size and more. The tone, rumble and banner come from the core, so they also work when the app is closed.
- **Links** in a reply open inside the app. Ask Claude Code to make a web page and it answers with a link.
- **Phone shell** is a plain shell in the same app, without AI.

The core is a service that starts by itself. Sessions keep running when the app is closed.

You can also use it from a computer's browser through an SSH tunnel:

```bash
ssh -L 8790:127.0.0.1:8790 iphone-x        # keep this open
ssh iphone-x cat cloud-code-ipx/data/token # then open http://127.0.0.1:8790/#<that token>
```

## Tools for Claude Code

Claude Code is more useful with tools on the phone. These were installed and tried:

```bash
sudo apt-get install python3 git ripgrep jq curl gawk gzip unzip zip make cmake clang lld perl lua5.4 sqlite3 file patch rsync tmux gh golang
```

- `ripgrep` is needed for Claude Code's file search.
- iOS only runs **signed** programs. `clang` signs what it builds. Go does not: use `go build -o app`, then `ldid -S app`. `go run` is killed.
- If `curl` stops with `missing symbol called`, update its SSL library: `sudo apt-get install libssl3`.
- If one package source is not signed, `apt-get update` complains about it but still updates the others.

What Claude Code is told about the phone is in `config.json`; change it if your tools differ.

## How it fits together

```
 App  <-- input / output -->  Core  <-- input / output -->  Plugin
 (native, or a browser)       (service on the phone)        claude-code, program (any shell or command)
```

The app and the core only pass input and output. They do not know what runs behind a session, so another agent or program is one more folder in `plugins/`. See [docs/PLUGINS.md](docs/PLUGINS.md).

Project files are limited to the folder of the session: paths and links that lead out of it are refused.

The core listens only on the phone itself (`127.0.0.1`), asks for a random token kept in `data/token`, and starts only what `config.json` lists.

## If something goes wrong

[docs/PROBLEMS.md](docs/PROBLEMS.md) lists every problem met while getting this to run, how it looks, why it happens and how it was solved. It should help on other phones and with other Node programs too.

## Other devices

Nothing here was tried beyond the one phone above. What to expect:

- **iPhone 8 and 8 Plus** have the same A11 chip, so they are the most likely to work.
- **A9 and A10:** the JIT method comes from [node-ios](https://github.com/j0shua-SYSON/node-ios), which reports it working on an A9.
- **Newer chips and other jailbreaks** may treat JIT memory differently. Run the tests below first.

Test Node by itself before anything else:

```bash
scp node/test/*.mjs iphone-x:cloud-code-ipx/runtime/
ssh iphone-x 'cd ~/cloud-code-ipx/runtime; for t in smoke jit-test wasm-race; do ./node --predictable --single-threaded --disable-wasm-trap-handler $t.mjs; echo "$t: exit $?"; done'
```

`wasm-race.mjs` is the important one: run it at least ten times. An exit code of 138 is the crash described in [docs/PROBLEMS.md](docs/PROBLEMS.md).

## Similar projects

This project is for the iPhone X and its A11 chip. On a newer phone, look at these first; one may suit it better. The device notes come from their own pages; none was tried here, and none of them lists the iPhone X as tested.

- **Newer Claude Code versions:** [CCForiOS](https://github.com/realAndi/CCForiOS) (needs an A12 or newer), [owngoal-dev/claude](https://github.com/owngoal-dev/claude), [claude-code-ios](https://github.com/TahaKeremEris/claude-code-ios) (tested on an iPhone 13), [ipad-cc](https://github.com/cagdaskemik/ipad-cc) (iPad Pro with A9X, also voice and screen control).
- **Node.js:** [nodejs-for-ios](https://github.com/realAndi/nodejs-for-ios) has a newer Node with npm; [node-ios](https://github.com/j0shua-SYSON/node-ios) is what the Node part here started from.
- **A terminal app for Claude Code:** [CodeTerm](https://github.com/TahaKeremEris/codeterm).

What is different here is the native chat app with approvals, files, a widget and a share menu entry, and that it was made and tested on an iPhone X.

## Remove it

```bash
ssh iphone-x 'bash ~/cloud-code-ipx/core/start.sh stop; sudo rm -rf /var/jb/Applications/CloudCode.app /var/jb/Library/LaunchDaemons/com.cloudcodeipx.core.plist; sudo uicache -a; rm -rf ~/cloud-code-ipx'
```

Your projects stay in `/var/mobile/Projects` (sessions made with an older version: `~/Projects`), and Claude Code's own data in `~/.claude`.

## Credits and license

- [node-ios](https://github.com/j0shua-SYSON/node-ios) by j0shua-SYSON (MIT): the starting point for Node 22 on iOS and for the write/execute switching that makes JIT possible.
- [Node.js](https://nodejs.org), [Theos](https://theos.dev), [Procursus](https://github.com/ProcursusTeam/Procursus), [palera1n](https://palera.in).

MIT, see [LICENSE](LICENSE). The patch changes Node.js files, which keep their own licenses. Claude Code is covered by Anthropic's terms, not by this license.
