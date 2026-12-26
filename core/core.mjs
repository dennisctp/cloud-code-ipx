// Core: keeps sessions and passes input/output between screens and plugins.
// Knows nothing about what a plugin runs. Usage: node core.mjs [dataDir] [port]
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import {execFile} from 'node:child_process';
import os from 'node:os';
import {randomBytes, randomUUID, timingSafeEqual} from 'node:crypto';
import {fileURLToPath, pathToFileURL} from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DATA = path.resolve(process.argv[2] || path.join(ROOT, 'data'));
const PORT = Number(process.argv[3] || 8790);
const MAX_HISTORY = 400_000;            // characters kept per session
fs.mkdirSync(path.join(DATA, 'history'), {recursive: true});

const readJson = (f, d) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch (e) { if (e.code === 'ENOENT') return d; throw e; } };
const writeJson = (f, v) => { fs.writeFileSync(f + '.tmp', JSON.stringify(v), {mode: 0o600}); fs.renameSync(f + '.tmp', f); };

// Only programs that hold this token may connect.
const TOKEN_FILE = path.join(DATA, 'token');
if (!fs.existsSync(TOKEN_FILE)) fs.writeFileSync(TOKEN_FILE, randomBytes(24).toString('hex'), {mode: 0o600});
const TOKEN = Buffer.from(fs.readFileSync(TOKEN_FILE, 'utf8').trim());

// Session types come from config.json: what may be started is decided here, never by the screen.
const config = readJson(path.join(ROOT, 'config.json'), {types: []}), types = config.types;
const PROJECTS = config.projects || path.join(DATA, 'projects');     // each new session gets a folder in here
const plugins = {};
for (const name of fs.readdirSync(path.join(ROOT, 'plugins'))) {
  const dir = path.join(ROOT, 'plugins', name), info = readJson(path.join(dir, 'plugin.json'), null);
  if (!info) continue;
  const code = await import(pathToFileURL(path.join(dir, info.start)));
  plugins[info.name] = {options: info.options || [], places: info.places || {}, calls: code.calls || {}, erase: code.erase, start: code.default};
}

// Settings made on a screen. "options" holds, per session type, the choices its plugin offers in plugin.json.
const SETTINGS_FILE = path.join(DATA, 'settings.json');
const settings = {tone: '/System/Library/PrivateFrameworks/ToneLibrary.framework/AlertTones/Modern/Note.m4r', rumble: true, banner: true, finished: true, options: {}, ...readJson(SETTINGS_FILE, {})};
const pluginOf = type => plugins[types.find(t => t.name === type)?.plugin];
const known = (type, o) => Object.fromEntries(Object.entries(o).filter(([id, v]) => pluginOf(type)?.options.find(k => k.id === id)?.choices.some(c => c[0] === v)));
function change(m) {
  for (const k of ['rumble', 'banner', 'finished']) if (typeof m[k] === 'boolean') settings[k] = m[k];
  if (typeof m.tone === 'string') settings.tone = m.tone;
  for (const [type, o] of Object.entries(m.options || {})) settings.options[type] = {...settings.options[type], ...known(type, o)};
  writeJson(SETTINGS_FILE, settings); send({settings});
}
// A session needs the user: config.json names the program that plays the tone, rumbles and shows a banner.
function attention(s, body) {
  if (!config.attention) return;
  const {tone, rumble, banner} = settings;
  execFile(config.attention, ['--attention', JSON.stringify({tone, rumble, banner, title: s.name, body: body.trim().slice(0, 140), session: s.id})], {timeout: 40000}, e => { if (e) console.log('attention:', e.message.slice(0, 200)); });
}
function ready(s) {                     // it was working and now waits; a moment later the reason is in the log
  if (s.quiet) { s.quiet = false; return; }     // the user pressed Stop
  setTimeout(() => {
    if (!['waiting', 'background'].includes(s.state) || !sessions.has(s.id)) return;
    const last = s.log.at(-1), text = (last?.out || '').trim().split('\n');
    if (last?.choices) attention(s, 'Needs an answer: ' + text[0]); else if (settings.finished) attention(s, 'Finished. ' + text.at(-1).replace(/[*`#|]/g, ''));
  }, 300);
}

const SESSIONS_FILE = path.join(DATA, 'sessions.json');
const weight = m => (m.out ?? m.in ?? '').length + (m.fold ? (m.fold.title + (m.fold.detail || '') + (m.fold.text || '')).length : 0);
const ended = log => { for (const m of log) if (m.fold?.state === 'busy') m.fold.state = 'stopped'; return log; };
const sessions = new Map();             // id -> {id,name,type,folder,resume,state,log,size,run}
const historyFile = id => path.join(DATA, 'history', id + '.json');
const ownFolder = id => path.join(DATA, 'own', id);          // what a plugin keeps for one session
for (const s of readJson(SESSIONS_FILE, [])) {
  const log = ended(readJson(historyFile(s.id), []));
  sessions.set(s.id, {...s, state: 'closed', log, size: log.reduce((n, m) => n + weight(m), 0)});
}
const saveSessions = () => writeJson(SESSIONS_FILE, [...sessions.values()].map(({id, name, type, folder, resume, chats, at, from, options, temporary = []}) =>
  ({id, name, type, folder, resume, chats, at, from, options: Object.fromEntries(Object.entries(options || {}).filter(([k]) => !temporary.includes(k)))})));
// Every "resume" a session has had. When it is deleted its plugin erases what the program kept under them, except what a copy still uses.
const chatsOf = s => [...new Set([...(s.chats || []), s.resume].filter(Boolean))];
function erase(s) {
  const used = new Set([...sessions.values()].flatMap(chatsOf)), ids = chatsOf(s).filter(id => !used.has(id));
  try { if (ids.length) pluginOf(s.type)?.erase?.(ids); } catch (e) { console.log('erase:', e.message); }
}
const dirty = new Set();
const flush = () => { for (const id of dirty) if (sessions.has(id)) writeJson(historyFile(id), sessions.get(id).log); dirty.clear(); };
setInterval(flush, 2000);

const screens = new Set();
const send = m => { const line = JSON.stringify(m) + '\n'; for (const r of screens) r.write(line); };
const view = ({id, name, type, folder, state, options}) => ({id, name, type, folder, state, options: options || {}});
const COMMANDS_FILE = path.join(DATA, 'commands.json'), commands = readJson(COMMANDS_FILE, {});                    // per session, and per session type for a new one: what can be typed as a command, as its plugin last reported

function record(s, m) {
  const last = s.log.at(-1);
  // A fold (a block that can be opened and closed) with a known id replaces the earlier one.
  const at = m.fold ? s.log.findLastIndex(x => x.fold?.id === m.fold.id) : -1;
  // Joined text keeps history small; a choice always stays its own entry.
  if (at >= 0) { s.size -= weight(s.log[at]); s.log[at] = {...m}; }
  else if (m.out !== undefined && last?.out !== undefined && !last.choices && !m.choices && last.out.length < 8000) last.out += m.out;
  else s.log.push({...m});
  s.size += weight(m);
  while (s.size > MAX_HISTORY && s.log.length > 1) { s.size -= weight(s.log.shift()); }
  dirty.add(s.id);
  send({s: s.id, ...m});
}
let refreshing = null;                 // the limits are being asked for
let redrawing;                         // the widgets show states and limits: have them drawn again shortly after a change
function redraw() { if (!config.attention || redrawing) return; redrawing = setTimeout(() => { redrawing = null; execFile(config.attention, ['--redraw'], {timeout: 10000}, () => {}); }, 2000); }
const setState = (s, state) => { if (s.state !== state) { const was = s.state; s.state = state; redraw(); send({s: s.id, state}); if (was === 'busy' && state !== 'closed') ready(s); } };

// Choices for one session come before those in Settings. "until close" ones are forgotten when the session closes.
function choose(s, o, temporary) {
  const k = known(s.type, o); s.options = {...s.options, ...k};
  s.temporary = temporary ? [...(s.temporary || []), ...Object.keys(k)] : (s.temporary || []).filter(id => !(id in k));
  saveSessions(); send({s: s.id, options: s.options}); return k;
}
function forget(s) { if (!s.temporary?.length) return; for (const id of s.temporary) delete s.options[id]; s.temporary = []; saveSessions(); send({s: s.id, options: s.options}); }

function open(s) {
  if (s.run) return;
  const type = types.find(t => t.name === s.type);
  if (!type || !plugins[type.plugin]) throw new Error(`Session type "${s.type}" is not available`);
  const run = {};
  s.run = run;
  // The plugin reports back only through this function. Messages from an ended run are ignored.
  const emit = m => {
    if (m.resume) s.chats = [...new Set([...chatsOf(s), m.resume])];      // also from a run that is just ending
    if (s.run !== run) return;
    if (m.resume !== undefined && m.resume !== s.resume) { s.resume = m.resume; saveSessions(); }
    if (m.out) record(s, m.choices ? {out: m.out, choices: m.choices} : {out: m.out});
    if (m.at) { s.at = m.at; if (s.from) { s.from = undefined; } saveSessions(); }      // a place in the conversation to come back to
    if (m.set) choose(s, m.set, m.until === 'close');
    if (m.commands) { commands[s.type] = commands[s.id] = m.commands; fs.writeFileSync(COMMANDS_FILE, JSON.stringify(commands)); send({commands: {[s.type]: m.commands, [s.id]: m.commands}}); }
    if (m.fold) record(s, {fold: m.fold});
    if (m.state) setState(s, m.state);
    if (m.closed !== undefined) { s.run = null; for (const x of s.log) if (x.fold?.state === 'busy') record(s, {fold: {...x.fold, state: 'stopped'}}); if (m.closed) { record(s, {out: `\n[closed: ${m.closed}]\n`}); if (s.state === 'busy') attention(s, 'Closed: ' + m.closed); } forget(s); setState(s, 'closed'); }
  };
  setState(s, 'waiting');
  try { run.io = plugins[type.plugin].start({settings: type.settings || {}, option: id => s.options?.[id] ?? settings.options[type.name]?.[id], at: s.from?.at, fork: s.from?.fork, folder: s.folder || undefined, own: ownFolder(s.id), resume: s.resume}, emit); }
  catch (e) { emit({closed: e.message}); }
}

// Name and folder of a new session. No folder given: one named after the session, like starting in a project folder.
function place({type, name, folder}) {
  let n = String(name || '').trim().slice(0, 60);
  const dir = x => path.join(PROJECTS, x.replace(/[\/\\:\x00-\x1f]/g, '-').replace(/^[.\-\s]+/, '') || 'session');
  if (!n) for (let i = 1; ; i++) { n = i > 1 ? `${type} ${i}` : type; if (folder || !fs.existsSync(dir(n))) break; }     // unnamed: never share a folder
  const f = folder ? path.resolve(PROJECTS, String(folder)) : dir(n);
  fs.mkdirSync(f, {recursive: true});
  return {name: n, folder: f};
}
// A path inside the session's folder; anything that leads out of it, also through a link, is refused.
function inside(s, p) {
  if (!s?.folder) throw new Error('This session has no folder');
  const root = fs.realpathSync(s.folder), within = x => x === root || x.startsWith(root + path.sep), full = path.resolve(root, './' + p);
  let dir = full === root ? root : path.dirname(full); while (!fs.existsSync(dir)) dir = path.dirname(dir);
  if (!within(full) || !within(fs.realpathSync(dir))) throw new Error('Outside the project folder');
  return full;
}
// GET a folder (list) or a file (its bytes), POST a new file, DELETE a file or folder.
// Instead of a session's folder, "place" names a folder its plugin offers, such as the one with skills.
function placed(url, p) {
  const name = url.searchParams.get('place'); if (!name) return sessions.get(url.searchParams.get('s'));
  const x = pluginOf(url.searchParams.get('t'))?.places[name]; if (!x) throw new Error('Unknown place');
  if (x.only && !x.only.includes(p)) throw new Error('Not available here');
  const folder = x.path.replace(/^~/, os.homedir()); fs.mkdirSync(folder, {recursive: true}); return {folder};
}
const SKIP = new Set(['.git', 'node_modules', '__pycache__']);
function find(root, q) {                // files whose path contains the text; shortest first
  const out = [], todo = ['']; q = q.toLowerCase(); let seen = 0;
  while (todo.length && seen < 20000 && out.length < 300) {
    const d = todo.shift(); let list; try { list = fs.readdirSync(path.join(root, d), {withFileTypes: true}); } catch { continue; }
    for (const e of list) { seen++; const p = path.join(d, e.name); if (e.isDirectory()) { if (!SKIP.has(e.name)) todo.push(p); } else if (p.toLowerCase().includes(q)) out.push(p); }
  }
  return out.sort((a, b) => a.length - b.length).slice(0, 30);
}
function files(req, res, url, reply) {
  const p = url.searchParams.get('p') || '', s = placed(url, p), full = inside(s, p), root = inside(s, '');
  if (req.method === 'DELETE') { if (full === root) throw new Error('The project folder itself cannot be deleted here'); fs.lstatSync(full); fs.rmSync(full, {recursive: true}); return reply(200, {}); }
  if (url.searchParams.has('find')) return reply(200, {found: find(root, url.searchParams.get('find'))});
  if (req.method === 'POST' || req.method === 'PUT') {      // PUT replaces a file that is already there
    const target = req.method === 'PUT' && fs.existsSync(full) ? fs.realpathSync(full) : full; if (target !== full && !target.startsWith(root + path.sep)) throw new Error('This link leads outside the project folder');
    const parts = []; let size = 0;
    return req.on('data', d => { size += d.length; if (size > 20e6) req.destroy(); else parts.push(d); })
      .on('end', () => { try { fs.mkdirSync(path.dirname(full), {recursive: true}); fs.writeFileSync(target, Buffer.concat(parts), {flag: req.method === 'PUT' ? 'w' : 'wx'}); reply(200, {}); } catch (e) { reply(400, {error: e.message}); } });
  }
  const real = fs.realpathSync(full); if (real !== root && !real.startsWith(root + path.sep)) throw new Error('This link leads outside the project folder');
  const st = fs.statSync(real);
  if (st.isDirectory()) return reply(200, {files: fs.readdirSync(real).slice(0, 5000).map(name => { const i = fs.lstatSync(path.join(real, name)); return {name, dir: i.isDirectory(), size: i.size, time: i.mtimeMs}; })});
  if (!st.isFile()) throw new Error('Not a normal file');
  res.writeHead(200, {'content-type': 'application/octet-stream', 'content-length': st.size, 'cache-control': 'no-store'});
  fs.createReadStream(real).on('error', () => res.destroy()).pipe(res);
}
// Go back to just before one of the user's messages, or start a second session from there ("fork").
async function back(s, m) {
  const i = m.entry ? s.log.findIndex(x => x.id === m.entry) : s.log.length; if (i < 0) throw new Error('This message is no longer in the history');
  const e = s.log[i], at = m.entry ? e.at : s.at, from = at ? {at, fork: !!m.fork} : undefined, resume = at ? s.resume : undefined;
  let note = '';
  if (m.fork) {
    const log = ended(JSON.parse(JSON.stringify(s.log.slice(0, i))));
    const n = {id: randomBytes(4).toString('hex'), name: (s.name + ' copy').slice(0, 60), type: s.type, folder: s.folder, options: {...s.options}, state: 'closed', log, size: log.reduce((x, y) => x + weight(y), 0), resume, chats: chatsOf(s), at, from};
    for (const id of s.temporary || []) delete n.options[id];
    if (fs.existsSync(ownFolder(s.id))) fs.cpSync(ownFolder(s.id), ownFolder(n.id), {recursive: true, verbatimSymlinks: true});
    sessions.set(n.id, n); dirty.add(n.id); saveSessions(); send({add: view(n)}); send({reset: {...view(n), log: n.log}}); return {id: n.id, text: e?.in};
  }
  if (m.files) { open(s); if (!s.run?.io?.rewind) throw new Error('This session cannot restore files'); note = await s.run.io.rewind(m.entry); }
  const run = s.run; s.run = null; forget(s); if (run) await Promise.race([run.io?.close(), new Promise(r => setTimeout(r, 6000))]);
  s.log = ended(s.log.slice(0, i)); s.size = s.log.reduce((x, y) => x + weight(y), 0); Object.assign(s, {resume, at, from, state: 'closed'});
  dirty.add(s.id); saveSessions(); send({reset: {...view(s), log: s.log}}); return {id: s.id, text: e?.in, note};
}
async function command(m) {
  if (m.new) {
    if (!types.some(t => t.name === m.new.type)) throw new Error('Unknown session type');
    const s = {id: randomBytes(4).toString('hex'), ...place(m.new), options: known(m.new.type, m.new.options || {}), type: m.new.type, state: 'closed', log: [], size: 0};
    sessions.set(s.id, s); saveSessions(); send({add: view(s)}); open(s);
    return {id: s.id};
  }
  if (m.settings) { change(m.settings); return {}; }
  if (m.attention) { attention({name: 'Cloud Code', id: ''}, 'This is how it looks and sounds.'); return {}; }
  if (m.call && m.type) { const f = pluginOf(m.type)?.calls; if (!f || !Object.hasOwn(f, m.call)) throw new Error('Not available'); if (m.s && !sessions.has(m.s)) throw new Error('No such session'); const ask = () => f[m.call](types.find(t => t.name === m.type).settings || {}, m.args || {}, m.s && ownFolder(m.s)); if (m.call !== 'refresh') return {answer: await ask()};
    if (!refreshing) { refreshing = Promise.resolve().then(ask).finally(() => { refreshing = null; redraw(); }); redraw(); } return {answer: await refreshing}; }
  if (Array.isArray(m.order)) {         // ids in the wanted order; any not named keep their place at the end
    const now = [...sessions.values()], at = s => { const i = m.order.indexOf(s.id); return i < 0 ? Infinity : i; };
    now.sort((a, b) => at(a) === at(b) ? 0 : at(a) - at(b)); sessions.clear(); for (const s of now) sessions.set(s.id, s);
    saveSessions(); send({order: now.map(s => s.id)});
    return {};
  }
  const s = sessions.get(m.s);
  if (!s) throw new Error('No such session');
  if (typeof m.in === 'string') {
    const names = Array.isArray(m.files) ? m.files.map(String) : [], full = names.map(f => inside(s, f));
    open(s); if (s.run) {
      const id = randomUUID(), answer = s.log.at(-1)?.choices; s.quiet = false;       // an answer to a question is no place to go back to
      record(s, {in: m.in, ...(names.length ? {files: names} : {}), ...(answer ? {} : {id, at: s.at})}); s.run.io?.in(m.in, full, id);
    }
  }
  else if (typeof m.name === 'string') { const n = m.name.trim().slice(0, 60); if (!n) throw new Error('The name is empty'); s.name = n; saveSessions(); send({s: s.id, name: n}); }
  else if (m.set) { for (const [id, v] of Object.entries(choose(s, m.set))) s.run?.io?.option?.(id, v); }
  else if (m.call) { open(s); if (!s.run?.io?.call) throw new Error('Not available in this session'); return {answer: await s.run.io.call(m.call, m.args || {})}; }
  else if (m.back) return back(s, m.back);
  else if (m.do === 'open') open(s);
  else if (m.do === 'stop') { if (s.state === 'busy') s.quiet = true; s.run?.io?.stop(); }
  else if (m.do === 'close') s.run?.io?.close();
  else if (m.do === 'remove') {
    const io = s.run?.io; s.run = null; const ended = io?.close();
    sessions.delete(s.id); dirty.delete(s.id); saveSessions(); fs.rmSync(historyFile(s.id), {force: true}); fs.rmSync(ownFolder(s.id), {force: true, recursive: true}); delete commands[s.id]; send({remove: s.id});
    Promise.resolve(ended).then(() => erase(s));      // the program writes until it has ended
  } else throw new Error('Unknown command');
  return {};
}

const MIME = {'.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml'};
const allowed = req => { const t = Buffer.from((req.headers.authorization || '').replace(/^Bearer /, '')); return t.length === TOKEN.length && timingSafeEqual(t, TOKEN); };
const server = http.createServer((req, res) => {
  const reply = (code, body) => { res.writeHead(code, {'content-type': 'application/json'}); res.end(JSON.stringify(body)); };
  // Refuse other host names, so a web page cannot reach the core by pointing its own name at this machine.
  if (!/^(127\.0\.0\.1|localhost)(:\d+)?$/.test(req.headers.host || '')) return reply(403, {error: 'host'});
  const url = new URL(req.url, 'http://localhost');
  if (url.pathname === '/io') {
    if (!allowed(req)) return reply(401, {error: 'token'});
    if (req.method === 'GET') {         // stream: everything so far, then live messages, one JSON per line
      res.writeHead(200, {'content-type': 'application/x-ndjson', 'cache-control': 'no-store'});
      res.write(JSON.stringify({types: types.map(t => ({name: t.name, markdown: t.markdown, options: plugins[t.plugin]?.options || [], places: Object.keys(plugins[t.plugin]?.places || {}), calls: Object.keys(plugins[t.plugin]?.calls || {})})), settings, commands, sessions: [...sessions.values()].map(s => ({...view(s), log: s.log}))}) + '\n');
      screens.add(res);
      const beat = setInterval(() => res.write('\n'), 20000);
      return res.on('close', () => { clearInterval(beat); screens.delete(res); });
    }
    let body = '';
    req.setEncoding('utf8').on('data', d => { body += d; if (body.length > 2e6) req.destroy(); })
      .on('end', async () => { try { reply(200, await command(JSON.parse(body))); } catch (e) { reply(400, {error: e.message}); } });
    return;
  }
  if (url.pathname === '/sessions') return !allowed(req) ? reply(401, {error: 'token'}) : reply(200, [...sessions.values()].map(({id, name, state}) => ({id, name, state})));      // for the widget
  if (url.pathname === '/limits') {      // for the widget: from the first session type that knows its limits
    if (!allowed(req)) return reply(401, {error: 'token'});
    const t = types.find(t => pluginOf(t.name)?.calls.limits); return reply(200, {...(t ? pluginOf(t.name).calls.limits(t.settings || {}) : {at: 0, rows: []}), refreshing: !!refreshing});
  }
  if (url.pathname === '/files') {
    if (!allowed(req)) return reply(401, {error: 'token'});
    try { return files(req, res, url, reply); } catch (e) { return reply(400, {error: e.code === 'ENOENT' ? 'It no longer exists' : e.message}); }
  }
  const file = path.join(ROOT, 'screen', path.normalize(url.pathname === '/' ? 'index.html' : url.pathname));
  if (!file.startsWith(path.join(ROOT, 'screen') + path.sep)) return reply(404, {});
  fs.readFile(file, (e, data) => {
    if (e) return reply(404, {});
    res.writeHead(200, {'content-type': MIME[path.extname(file)] || 'application/octet-stream', 'cache-control': 'no-store', 'content-security-policy': "default-src 'self'"});
    res.end(data);
  });
});
server.listen(PORT, '127.0.0.1', () => { console.log('core ready on', server.address().port); redraw(); });

let ending = false;
async function end() {
  if (ending) return; ending = true;
  const live = [...sessions.values()].filter(s => s.run);
  for (const s of live) s.run.io?.close();
  for (let i = 0; i < 60 && live.some(s => s.run); i++) await new Promise(r => setTimeout(r, 100));
  flush(); process.exit(0);
}
process.on('SIGTERM', end); process.on('SIGINT', end); process.on('SIGHUP', () => {});
