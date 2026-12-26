# Plugins

A plugin connects one kind of program to input and output. The app and the core know nothing else about it.

## Files

`plugins/<name>/plugin.json`: `{"name": "<name>", "start": "index.mjs"}`. Optional: `options` adds choices to the app's settings and above the input; `places` names folders outside the session that screens may open, or only some files in them (`only`). See `plugins/claude-code/plugin.json`.

`plugins/<name>/index.mjs`:

```js
// option('id'): what the user chose. at, fork: continue from this place, as a separate copy or not
// own: path of a folder for what the plugin keeps for this session; it is copied and removed together with the session. Make it when needed
export default function ({settings, folder, own, resume, at, fork, option}, emit) {
  // start the program here
  return {
    in(text, files, id) {},   // input from the user; files: full paths of attached files; id: name of this message
    stop() {},     // interrupt what is running, keep the session
    close() {},    // end the session; may return a promise that resolves when it has ended
    // optional:
    option(id, value) {},          // an option was changed while the session is open
    call(name, args) {},           // answer a question from a screen: usage, connectors
    async rewind(id) {},           // put files back as they were before message id
  };
}
export const calls = {};            // optional: questions that need no open session, (settings, args, own) => answer. own only when asked for one session. limits and refresh feed the usage widget
export function erase(ids) {}       // optional: the session was deleted; remove what the program kept under these resume ids
```

`emit` sends something back:

| Call | Meaning |
|---|---|
| `emit({out: 'text'})` | output |
| `emit({out: 'Allow?', choices: ['Allow', 'Deny']})` | output with buttons; a tap arrives as normal `in` |
| `emit({fold: {id, title, detail, text, state}})` | a block that can be opened and closed; send it again with the same `id` to update it. `state`: busy, ok, failed or stopped. Optional: `kind` (`diff`, `list`) and `note`, a short text shown while closed |
| `emit({state: 'busy'})`, `emit({state: 'waiting'})`, `emit({state: 'background'})` | optional: working, ready for input, or ready for input while something it started still runs |
| `emit({resume: 'id'})` | optional: given back as `resume` when the session is reopened |
| `emit({at: 'id'})` | optional: this place in the conversation, given back as `at` after going back or copying |
| `emit({commands: [{name, hint, about}]})` | optional: what `/` lists |
| `emit({set: {id: value}})` | optional: the program changed an option itself. With `until: 'close'` it is forgotten when the session closes |
| `emit({closed: 'reason'})` | the session ended; an empty text means normally |

## Session types

`config.json` lists what can be started:

```json
{"name": "Python", "plugin": "program", "settings": {"command": "/var/jb/usr/bin/python3", "args": ["-i", "-u"]}}
```

Settings of `program`: `command`, `args`, `env`, `newline`, and `first` (a line sent right after the start). With `"markdown": true` the app formats the output. `projects` is the folder where new session folders are made.

Output is plain text. Full-screen terminal programs such as `vim` do not display properly.

## Talking to the core

One address, `http://127.0.0.1:8790/io`, with the header `Authorization: Bearer <data/token>`. `GET` streams one JSON message per line: first everything so far, then changes. `POST` sends one:

`{"new": {"type", "name", "folder"}}` · `{"s": id, "in": "text"}` · `{"s": id, "do": "open" | "stop" | "close" | "remove"}` · `{"s": id, "name": "new name"}` · `{"order": [ids]}` · `{"s": id, "set": {option: value}}` · `{"s": id, "back": {"entry", "files", "fork"}}` · `{"s": id, "call": name, "args"}` · `{"type", "call": name, "args", "s"}` (`s` is optional: ask it for one session, without opening it)

Project files: `/files?s=<id>&p=<path>` with `GET` (list or read), `POST` (add), `PUT` (replace) and `DELETE`; `find=<text>` searches names. `t=<type>&place=<name>` instead of `s` opens one of the plugin's `places`. `/sessions` lists names and states. Settings: `{"settings": {…}}`.

## Test

Every session type should pass `test/check.mjs`. It uses some of your Claude quota.

`test/features.mjs`, run the same way, tests what only Claude Code has: plan mode, rewind, fork, skills and connectors.

```bash
scp test/check.mjs iphone-x:cloud-code-ipx/
ssh iphone-x 'cd ~/cloud-code-ipx && runtime/node --predictable --single-threaded --disable-wasm-trap-handler check.mjs 8790 data/token; rm check.mjs'
```
