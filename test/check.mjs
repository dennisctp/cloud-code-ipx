// Every session type must pass this. Usage: node check.mjs <port> <tokenFile> [type ...]
// One lane per type, in parallel. Lines: input to send, text that must come back.
import fs from 'node:fs';
const [port, tokenFile, ...want] = process.argv.slice(2), base = `http://127.0.0.1:${port}/io`;
const headers = {authorization: 'Bearer ' + fs.readFileSync(tokenFile, 'utf8').trim()};
const CASES = {
  'Claude Code': {ask: 'Reply with exactly: pear77', expect: 'pear77', long: 'Use the Bash tool to run exactly: for i in 1 2 3 4 5 6 7 8; do echo $i; sleep 5; done', more: 'Reply with only the fruit-and-number word I asked you for first.', again: 'pear77', choice: 'Use the Bash tool to run exactly: touch hc-check.tmp && rm hc-check.tmp && echo made-it'},
  default: {ask: 'echo pear$((70+7))', expect: 'pear77', long: 'sleep 40', more: 'echo still$((1+1))here', again: 'still2here'},
  cmd: {ask: 'set /a 70+7', expect: '77', long: 'ping -n 40 127.0.0.1 >nul', more: 'echo still2here', again: 'still2here\r\n'},
};
const live = {}, post = async m => { const r = await fetch(base, {method: 'POST', headers, body: JSON.stringify(m)}), j = await r.json(); if (!r.ok) throw new Error(j.error); return j; };
const res = await fetch(base, {headers}); if (!res.ok) throw new Error('connect ' + res.status);
let types; const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
const pump = (async () => { let rest = ''; for (;;) { const {value, done} = await reader.read(); if (done) return; const ls = (rest + value).split('\n'); rest = ls.pop(); for (const l of ls) { if (!l) continue; const m = JSON.parse(l); if (m.types) types = m.types; else if (m.add) live[m.add.id] = {out: '', state: '', choices: null}; else if (live[m.s]) { const x = live[m.s]; if (m.out) x.out += m.out; if (m.choices) x.choices = m.choices; if (m.state) { x.state = m.state; if (m.state === 'closed') x.closed = true; } } } } })();
const until = async (f, what, s = 35) => { for (let i = 0; i < s * 20; i++) { if (f()) return; await new Promise(r => setTimeout(r, 50)); } throw new Error('timed out: ' + what); };
await until(() => types, 'first message');
let bad = 0;
await Promise.all(types.filter(t => !want.length || want.includes(t.name)).map(async t => {
  const c = CASES[t.name] || CASES.default, t0 = Date.now(), steps = []; let id;
  const step = async (n, f) => { await f(); steps.push(n); };
  try {
    ({id} = await post({new: {type: t.name, name: 'check', folder: t.folder}})); await until(() => live[id], 'session'); const x = live[id];
    const answer = async () => { await until(() => x.choices || x.state === 'waiting', 'reply'); };
    await step('output', async () => { await post({s: id, in: c.ask}); await until(() => x.out.includes(c.expect), 'output'); await until(() => x.state === 'waiting', 'ready'); });
    if (c.choice) await step('choices', async () => { await post({s: id, in: c.choice}); await until(() => x.choices, 'choices'); x.choices = null; await post({s: id, in: 'Allow'}); await until(() => x.out.includes('made-it') && x.state === 'waiting', 'after Allow'); });
    await step('stop', async () => {
      await post({s: id, in: c.long}); if (c.choice) { await until(() => x.choices, 'choices'); x.choices = null; await post({s: id, in: 'Allow'}); }
      await new Promise(r => setTimeout(r, 2500)); const s0 = Date.now(); await post({s: id, do: 'stop'}); await until(() => x.state !== 'busy', 'stop', 12);
      x.out = ''; await post({s: id, in: c.more}); await until(() => x.out.includes(c.again), 'input after stop'); if (x.closed) throw new Error('stop ended the session'); if (Date.now() - s0 > 25000) throw new Error('stop was too slow'); await until(() => x.state === 'waiting', 'ready'); });
    await step('close', async () => { await post({s: id, do: 'close'}); await until(() => x.state === 'closed', 'close', 10); });
    await step('reopen', async () => { x.out = ''; await post({s: id, in: c.more}); await until(() => x.out.includes(c.again), 'output after reopening'); });
    console.log(`PASS ${t.name}: ${steps.join(', ')} (${((Date.now() - t0) / 1000).toFixed(0)}s)`);
  } catch (e) { bad++; console.log(`FAIL ${t.name}: ${e.message}; passed: ${steps.join(', ') || 'none'}\n   last output: ${JSON.stringify(live[id]?.out.slice(-300))}`); }
  finally { if (id) await post({s: id, do: 'remove'}).catch(() => {}); }
}));
process.exit(bad ? 1 : 0);
