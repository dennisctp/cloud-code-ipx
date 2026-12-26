// Tries modes, commands, rewind, fork, usage, connectors and skills. Uses a little of your Claude quota (Haiku).
// Usage on the phone, in ~/cloud-code-ipx: node features.mjs 8790 data/token
import fs from 'node:fs'; import path from 'node:path';
const [port, tokenFile, only] = process.argv.slice(2), B = `http://127.0.0.1:${port}`, H = {authorization: 'Bearer ' + fs.readFileSync(tokenFile, 'utf8').trim()}, T = 'Claude Code';
const post = async m => { const r = await fetch(B + '/io', {method: 'POST', headers: H, body: JSON.stringify(m)}), j = await r.json(); if (!r.ok) throw new Error(j.error); return j; };
const file = async (m, q, body) => { const r = await fetch(`${B}/files?` + new URLSearchParams(q), {method: m, headers: H, body}); return [r.status, await r.text()]; };
const live = {}; let first; const begun = new Promise(r => { first = r; });
(async () => { let rest = ''; const d = new TextDecoder(); for await (const c of (await fetch(B + '/io', {headers: H})).body) { rest += d.decode(c, {stream: true}); const l = rest.split('\n'); rest = l.pop(); for (const x of l) if (x) { const m = JSON.parse(x);
  if (m.types) { live.commands = m.commands; live.settings = m.settings; for (const s of m.sessions) live[s.id] = s; first(); } else if (m.add) live[m.add.id] = {...m.add, log: []}; else if (m.reset) live[m.reset.id] = m.reset; else if (m.commands) Object.assign(live.commands, m.commands);
  else if (m.s && live[m.s]) { const s = live[m.s]; if (m.state) s.state = m.state; else if (m.options) s.options = m.options; else if (m.fold) { const i = s.log.findIndex(y => y.fold?.id === m.fold.id); if (i < 0) s.log.push(m); else s.log[i] = m; } else if (!m.name) s.log.push(m); } } } })();
const until = async (f, what, s = 60) => { for (let i = 0; i < s * 5; i++) { if (f()) return; await new Promise(r => setTimeout(r, 200)); } throw new Error('waited too long: ' + what + ' | ' + Object.values(live).filter(s => s.name?.startsWith('t ')).map(s => s.name + ' ' + s.state + ' ' + JSON.stringify(s.log?.at(-1))).join(' | ').slice(0, 900)); };
const made = [], start = async (name, options) => { const {id} = await post({new: {type: T, name, options: {model: 'haiku', ...options}}}); made.push(id); await until(() => live[id], 'session'); return id; };
const say = async (id, t) => { const n = live[id].log.length; await post({s: id, in: t}); await until(() => live[id].log.length > n + 1 && ['waiting', 'background'].includes(live[id].state), 'answer to: ' + t.slice(0, 30), 25); await new Promise(r => setTimeout(r, 200)); return live[id].log.slice(n + 1).map(m => m.out || '').join(''); };
const check = (ok, what) => { if (!ok) throw new Error(what); };
const at = (id, f) => path.join(live[id].folder, f), tests = {
  async 'plan mode'() {
    const id = await start('t plan', {mode: 'plan'}); await say(id, 'Plan to create x.txt containing the word ok. Do not ask me questions; finish the plan with ExitPlanMode right away.');
    for (let i = 0; i < 4 && !/Start with this plan/.test(live[id].log.at(-1).out || ''); i++) await say(id, live[id].log.at(-1).choices?.[0] || 'Yes, finish the plan now with ExitPlanMode.');
    check(live[id].log.at(-1).choices?.[0] === 'Start', 'no plan was offered'); check(!fs.existsSync(at(id, 'x.txt')), 'changed a file while planning');
    await say(id, 'Start'); check(live[id].options.mode === '', 'still in plan mode'); check(live[id].log.at(-1).choices?.includes('Allow all'), 'did not ask before writing');
    await say(id, 'Allow all'); check(fs.existsSync(at(id, 'x.txt')), 'file not written'); check(live[id].options.mode === 'all', 'allow all not shown');
    await post({s: id, do: 'close'}); await until(() => live[id].state === 'closed', 'close'); await until(() => live[id].options.mode !== 'all', '"allow all" to be forgotten', 3);
  },
  async 'rewind and fork'() {
    const id = await start('t back', {mode: 'edits'}), f = at(id, 'r.txt'), read = () => fs.readFileSync(f, 'utf8').trim();
    await say(id, 'With the Write tool, create r.txt containing only APPLE.'); check(read() === 'APPLE', 'first write'); await say(id, 'With the Write tool, change r.txt to contain only MANGO.'); check(read() === 'MANGO', 'second write');
    const e = live[id].log.filter(m => m.id)[1], fork = await post({s: id, back: {entry: e.id, fork: true}}); made.push(fork.id); await until(() => live[fork.id]?.log.length, 'fork'); check(live[fork.id].log.length < live[id].log.length && read() === 'MANGO', 'the fork is wrong');
    const r = await post({s: id, back: {entry: e.id, files: true}}); await until(() => !live[id].log.some(m => m.id === e.id), 'rewound history', 5); check(/MANGO/.test(r.text), 'message text not given back'); check(read() === 'APPLE', 'file not restored: ' + r.note);
    const q = 'Which fruit words have I mentioned in this conversation? Only list them.', [a, b] = await Promise.all([say(id, q), say(fork.id, q)]); check(/apple/i.test(a) && !/mango/i.test(a), 'rewound session remembers: ' + a); check(/apple/i.test(b) && !/mango/i.test(b), 'fork remembers: ' + b);
    await post({s: id, do: 'close'}); await until(() => live[id].state === 'closed', 'close'); const c = await say(id, q); check(!/mango/i.test(c), 'after reopening it remembers: ' + c);
  },
  async 'commands, options, usage'() {
    const id = await start('t use', {}); await until(() => live.commands[T]?.length, 'command list', 20); check(live.commands[T].some(c => c.name === 'context' && c.about), 'no /context');
    const o = await say(id, '/context'); check(/Context Usage/.test(o), '/context gave: ' + o.slice(0, 80));
    await post({s: id, set: {model: 'sonnet', effort: 'low'}}); await post({s: id, set: {model: 'nonsense', bad: '1'}}); await until(() => live[id].options.model === 'sonnet' && live[id].options.effort === 'low' && !live[id].options.bad, 'options', 5);
    const l = (await post({type: T, call: 'refresh'})).answer; check(l.rows[0]?.id === '5h' && l.rows.some(r => r.id === '7d') && l.rows.every(r => r.used >= 0 && r.resets > 1e9), 'limits: ' + JSON.stringify(l)); console.log('limits', JSON.stringify(l));
    const u = (await post({s: id, call: 'usage'})).answer; check(u.length === 2 && u[0][2][0][0] === 'Used', 'usage'); await post({s: id, call: 'nothing'}).then(() => check(false, 'unknown call accepted'), () => {});
  },
  async 'background task'() {
    const id = await start('t alone', {mode: 'all'}), is = (x, s) => until(() => live[id].state === x, x, s); await post({s: id, in: 'With the Bash tool and run_in_background true, run exactly: sleep 14; echo done. Then reply only: started. When you are told that it ended, reply only: ended.'});
    await is('busy', 5); await is('background', 25); await is('busy', 40); await is('waiting', 25); check(/ended/i.test(live[id].log.map(m => m.out || '').join('')), 'no reply after the background task');
  },
  async 'normal and stopped tasks'() {
    const id = await start('t halt', {mode: 'all'}), is = (x, s) => until(() => live[id].state === x, x, s), ask = async t => { await post({s: id, in: t}); await is('busy', 5); };
    await ask('With the Bash tool, not in the background, run exactly: sleep 6; echo done. Then reply only: ok.'); await until(() => live[id].state !== 'busy', 'reply', 30); check(live[id].state === 'waiting', 'a normal task counts as background');
    await ask('With the Bash tool and run_in_background true, run exactly: sleep 300. Then reply only: started.'); await is('background', 25); await ask('Stop that background task with the TaskStop tool. Then reply only: stopped.'); await is('waiting', 30);
    await ask('With the Bash tool, not in the background, run exactly: for i in 1 2 3 4 5 6 7 8; do echo $i; sleep 5; done'); await until(() => live[id].log.some(m => m.fold?.state === 'busy'), 'command', 20); await post({s: id, do: 'stop'}); await is('waiting', 12);
  },
  async 'delete leaves nothing'() {
    const home = path.join(process.env.HOME, '.claude'), temp = `/tmp/claude-${process.getuid()}`, saved = id => JSON.parse(fs.readFileSync(path.join(path.dirname(tokenFile), 'sessions.json'), 'utf8')).find(s => s.id === id);
    const left = ids => ['projects', 'file-history', 'session-env', 'tasks'].map(d => path.join(home, d)).concat(temp).flatMap(d => fs.existsSync(d) ? fs.readdirSync(d, {recursive: true}).map(f => path.join(d, f)) : []).filter(f => ids.some(i => f.includes(i)));
    const lone = () => { const has = new Set(fs.readdirSync(path.join(home, 'projects'), {recursive: true}).map(f => path.basename(f))), h = path.join(home, 'file-history'); return fs.readdirSync(h).filter(i => !has.has(i + '.jsonl') && fs.readdirSync(path.join(h, i)).length); }, before = lone();
    const id = await start('t gone', {mode: 'edits'}); await say(id, 'With the Write tool, create g.txt containing only ok.'); await say(id, '/clear'); await post({s: id, do: 'close'}); await until(() => live[id].state === 'closed', 'close'); await say(id, 'Say only: one');
    const e = live[id].log.filter(m => m.id).at(-1), copy = await post({s: id, back: {entry: e.id, fork: true}}); made.push(copy.id); await until(() => live[copy.id], 'copy');
    const ids = saved(id).chats; check(ids.length && left(ids).length, 'chats not kept track of: ' + ids); await post({s: id, do: 'remove'}); await new Promise(r => setTimeout(r, 6000)); check(left(ids).length, 'removed what the copy still needs');
    const all = [...new Set([...ids, ...saved(copy.id).chats])]; await post({s: copy.id, do: 'remove'}); await until(() => !left(all).length, 'files to go: ' + left(all), 10); await until(() => !lone().some(i => !before.includes(i)), 'copies of edits to go', 5); check(fs.existsSync(at(id, 'g.txt')), 'project folder was touched'); check(!fs.readdirSync(path.join(home, 'projects')).some(d => d.endsWith('t-gone')), 'an empty folder stayed');
  },
  async connectors() {
    const c = (call, args) => post({type: T, call, args}).then(r => r.answer), name = 'cc-check'; await c('remove', {name}).catch(() => {});
    await c('add', {name, target: 'http://127.0.0.1:9/mcp', key: 'not-real'}); const l = await c('connectors'); check(l.some(x => x.name === name) && !JSON.stringify(l).includes('not-real'), 'not listed, or the key is shown'); await c('remove', {name}); check(!(await c('connectors')).some(x => x.name === name), 'not removed');
    for (const bad of ['--scope', 'a b', '']) await c('add', {name: bad, target: 'x'}).then(() => check(false, 'bad name accepted'), () => {});
  },
  async 'proposing a skill'() {           // needs a skill in ~/.claude/skills-off
    const q = {t: T, place: 'skills-off'}, n = 'cc-poem', dir = p => p + '/' + n + '/SKILL.md', text = '---\nname: cc-poem\ndescription: House rules for writing poems about lighthouses. Use for every lighthouse poem.\n---\nEvery poem must end with the word PAPAYA.\n';
    const gone = async () => { await file('DELETE', {...q, p: n}); await file('DELETE', {t: T, place: 'skills', p: n}); }; await gone(); await file('POST', {...q, p: dir('.')}, text); const on = async s => (await post({type: T, call: 'skills', s})).answer.find(k => k.name === n)?.on;
    try {
      const id = await start('t propose', {}), a = await say(id, 'Write a set of three poems about lighthouses for my website, in a file poems.txt.'); console.log('proposal:', a.trim().slice(0, 400)); check(a.includes(n), 'not proposed: ' + JSON.stringify(live[id].log.slice(-3)).slice(0, 900)); check(await on(id) === false, 'switched on without asking');
      let b = await say(id, 'Yes, turn it on.'); for (let i = 0; i < 12 && live[id].log.at(-1).choices; i++) b = await say(id, live[id].log.at(-1).choices[0]); check(await on(id) === true, 'not switched on: ' + JSON.stringify(live[id].log.slice(2).map(m => m.fold ? [m.fold.title, m.fold.detail, m.fold.state, m.fold.text?.slice(0, 80)] : m.out || m.in)).slice(0, 1500)); check(/papaya/i.test(fs.existsSync(at(id, 'poems.txt')) ? fs.readFileSync(at(id, 'poems.txt'), 'utf8') : ''), 'not followed'); check(await on() === false, 'switched on for all sessions');
      const other = await start('t plain', {mode: 'all'}), c = await say(other, 'Make a file hello.txt that contains the word hello.'); console.log('plain task:', c.trim().slice(0, 200)); check(fs.existsSync(at(other, 'hello.txt')), 'a simple task was held up: ' + c); check(await on(other) === false && !live.commands[other].some(c => c.name === n), 'another session has it too');
      await post({type: T, call: 'skill', args: {name: n, on: true}, s: other}); const p = await say(other, '/cc-poem Write one lighthouse poem of two lines here in the chat.'); check(/papaya/i.test(p), 'switched on while open, but not used: ' + p); check(live.commands[other].some(c => c.name === n), 'not in the command list');
      const copy = await post({s: other, back: {fork: true}}); made.push(copy.id); check(await on(copy.id) === true, 'a copy of the session lost it');
    } finally { await gone(); }
  },
  async 'skills and memory'() {
    const q = {t: T, place: 'skills'}, p = 'cc-check/SKILL.md', text = '---\nname: cc-check\ndescription: Says the secret fruit. Use when asked for the secret fruit.\n---\nThe secret fruit is PAPAYA.\n';
    let r = await file('PUT', {...q, p}, text); check(r[0] === 200, r[1]); try {
      r = await file('GET', {...q, p}); check(r[1] === text, 'read'); const id = await start('t skill', {mode: 'all'}), a = await say(id, '/cc-check What is the secret fruit?'); check(/papaya/i.test(a), 'skill not used: ' + a);
    } finally { r = await file('DELETE', {...q, p: 'cc-check'}); } check(r[0] === 200, 'delete');
    for (const x of ['', 'settings.json', '../.claude.json', '.credentials.json']) { r = await file('GET', {t: T, place: 'memory', p: x}); check(r[0] === 400, 'memory shows ' + x); }
  },
};
await begun; let bad = 0; const t0 = Date.now();
await Promise.all(Object.entries(tests).filter(([n]) => !only || n.includes(only)).map(async ([n, f]) => { try { await f(); console.log(`PASS ${n} (${Math.round((Date.now() - t0) / 1000)}s)`); } catch (e) { bad++; console.log(`FAIL ${n}: ${e.message}`); } }));
for (const id of made) { const f = live[id]?.folder; await post({s: id, do: 'remove'}).catch(() => {}); if (f && /\/t [a-z]+$/.test(f)) fs.rmSync(f, {recursive: true, force: true}); }
process.exit(bad ? 1 : 0);
