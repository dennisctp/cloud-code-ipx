// Turns Claude Code's JSON mode into plain input/output. The only file that knows Claude Code.
// settings: {command, args?}
import {spawn, execFile} from 'node:child_process';
import {createInterface} from 'node:readline';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {hint, linked, prepare, skills, turn} from './skills.mjs';
const MAX = 20000;                       // characters shown per tool result
const IMAGE = {'.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif', '.webp': 'image/webp'};
const FLAGS = ['-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--include-partial-messages', '--verbose', '--permission-prompt-tool', 'stdio'];

const EDITS = ['Edit', 'MultiEdit', 'Write', 'NotebookEdit'];

const LIMITS_FILE = path.resolve(import.meta.dirname, '../../data/limits.json');       // written by runtime/limits.cjs

export default function ({settings, folder, own, resume, at, fork, option = () => ''}, emit) {
  const p = spawn(settings.command, [...(settings.args || []), ...(own ? ['--add-dir', prepare(own)] : []), ...FLAGS, ...(option('model') ? ['--model', option('model')] : []), ...(option('effort') ? ['--effort', option('effort')] : []), ...(option('mode') === 'plan' ? ['--permission-mode', 'plan'] : []),
    ...(resume ? ['--resume', resume, ...(at ? ['--resume-session-at', at] : []), ...(fork ? ['--fork-session'] : [])] : [])], {cwd: folder, windowsHide: true, env: {...process.env, CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING: '1', LIMITS_FILE, ...(own ? {SESSION_OWN: own} : {})}});
  const write = o => p.stdin.write(JSON.stringify(o) + '\n');
  const waiting = new Map();             // our own requests to Claude Code that have no answer yet
  const request = r => new Promise((ok, no) => {
    const id = `r${++n}`, t = setTimeout(() => { waiting.delete(id); no(new Error('Claude Code did not answer')); }, 30000);
    waiting.set(id, x => { clearTimeout(t); waiting.delete(id); if (x.subtype === 'success') ok(x.response || {}); else no(new Error(x.error || 'Claude Code refused this')); });
    write({type: 'control_request', request_id: id, request: r});
  });
  // Short, readable form of what a tool is about to do; long real paths become relative to the session's folder.
  const real = d => { try { return fs.realpathSync(d); } catch { return d; } }, home = os.homedir(), cwd = folder || process.cwd();
  const short = [[real(cwd) + '/', ''], [cwd + '/', ''], [real(home) + '/', '~/'], [home + '/', '~/']];
  const tidy = t => short.reduce((x, [a, b]) => x.replaceAll(a, b), t);
  const brief = i => { const v = i?.command ?? i?.file_path ?? i?.notebook_path ?? i?.pattern ?? i?.url ?? i?.query ?? i?.description ?? JSON.stringify(i ?? {}); return tidy(String(v)).slice(0, 600); };
  const asks = [];                       // waiting questions; only the first one is shown
  let errors = '', n = 0, said = false, streamed = false, total = null, midline = false;
  // Tasks that still run when a reply is finished: id -> the tool use that started it. idle: no reply is being written
  const tasks = new Map(); let idle = true;
  const rest = () => { idle = true; emit({state: tasks.size ? 'background' : 'waiting'}); };
  const out = (t, extra) => { if (!t) return; midline = !t.endsWith('\n'); emit({out: t, ...extra}); };
  const line = (t, extra) => out((midline ? '\n' : '') + t, extra);
  const respond = (a, response) => write({type: 'control_response', response: {subtype: 'success', request_id: a.id, response}});

  // Each tool use is one block that the screen can open and close. It is sent again when the result is known.
  const folds = new Map();
  const fold = f => { if (midline) out('\n'); if (f.text?.length > MAX) f.text = f.text.slice(0, MAX) + `\n… ${f.text.length - MAX} more characters`; folds.set(f.id, f); emit({fold: f}); };
  const mark = (c, t) => String(t ?? '').replace(/\n$/, '').split('\n').map(l => c + l).join('\n');
  function begin(c) {
    const i = c.input || {}, f = {id: c.id, title: c.name, detail: brief(i), state: 'busy'};
    if (c.name === 'Write') Object.assign(f, {kind: 'diff', text: mark('+', i.content)});
    else if (i.old_string !== undefined || i.edits) Object.assign(f, {kind: 'diff', text: (i.edits || [i]).map(e => (e.old_string ? mark('-', e.old_string) + '\n' : '') + mark('+', e.new_string)).join('\n')});
    else if (c.name === 'TodoWrite') Object.assign(f, {detail: '', kind: 'list', text: (i.todos || []).map(t => `${{completed: '☑', in_progress: '▶'}[t.status] || '☐'} ${t.content}`).join('\n')});
    fold(f);
  }
  function finish(c, extra) {
    const f = folds.get(c.tool_use_id); if (!f) return;
    folds.delete(f.id);
    const text = tidy((typeof c.content === 'string' ? c.content : (c.content || []).map(x => x.text ?? `[${x.type}]`).join('\n')).replace(/<system-reminder>[\s\S]*?<\/system-reminder>/g, '').replace(/<\/?tool_use_error>/g, '').trimEnd());
    f.state = c.is_error ? 'failed' : 'ok';
    if (c.is_error) { f.kind = undefined; f.text = text; }
    else if (extra?.structuredPatch?.length) f.text = extra.structuredPatch.map(h => `@@ line ${h.newStart} @@\n${h.lines.join('\n')}`).join('\n');
    else if (!f.kind) { f.text = text; if (f.title === 'Read') f.note = `Read ${text.split('\n').length} lines`; }
    if (!f.text && !f.note) f.note = '(no output)';
    fold(f); folds.delete(f.id);
  }

  function show() {
    const a = asks[0];
    if (!a) return;
    emit({state: 'waiting'});
    if (a.tool === 'ExitPlanMode') { line(`${a.input.plan || ''}\n`); line('Start with this plan?\n', {choices: ['Start', 'Start, allow file changes', 'Keep planning']}); }
    else if (a.questions) { const q = a.questions[a.at]; line(q.question + (q.multiSelect ? ' (several allowed, separate with commas)' : '') + '\n', {choices: q.options.map(o => o.label)}); }
    else line(`Allow ${a.tool}?\n${brief(a.input)}\n`, {choices: ['Allow', 'Allow all', 'Deny']});
  }
  function answer(text) {
    const a = asks[0];
    if (a.questions) {
      a.answers[a.questions[a.at].question] = text;
      if (++a.at < a.questions.length) return show();
      respond(a, {behavior: 'allow', updatedInput: {...a.input, answers: a.answers}});
    } else if (a.tool === 'ExitPlanMode') {
      const go = /^start/i.test(text.trim());
      if (go) { emit({set: {mode: /file changes/i.test(text) ? 'edits' : ''}}); respond(a, {behavior: 'allow', updatedInput: a.input}); }
      else respond(a, {behavior: 'deny', message: /^keep planning$/i.test(text.trim()) ? 'The user wants to keep planning. Ask what to change.' : `The user wants to change the plan: ${text}`});
    } else if (/^allow all$/i.test(text.trim())) {
      emit({set: {mode: 'all'}, until: 'close'}); line('[Not asking again until this session is closed]\n');
      for (let i = asks.length - 1; i >= 0; i--) if (!asks[i].questions && asks[i].tool !== 'ExitPlanMode') { respond(asks[i], {behavior: 'allow', updatedInput: asks[i].input}); asks.splice(i, 1); }
      emit({state: 'busy'}); return show();
    } else if (/^(allow|yes|y)$/i.test(text.trim())) respond(a, {behavior: 'allow', updatedInput: a.input});
    else respond(a, {behavior: 'deny', message: /^(deny|no|n)$/i.test(text.trim()) ? 'The user denied this.' : `The user denied this and said: ${text}`});
    asks.shift();
    emit({state: 'busy'}); show();
  }

  createInterface({input: p.stdout}).on('line', l => {
    let m; try { m = JSON.parse(l); } catch { return line(l + '\n'); }
    if (m.session_id && m.type === 'system') emit({resume: m.session_id});
    if (m.type === 'control_response') return waiting.get(m.response.request_id)?.(m.response);
    if (m.type === 'rate_limit_event') return;
    if (m.type === 'system' && m.subtype === 'compact_boundary') return line('[The conversation was summarised to make room]\n');
    if (m.type === 'system' && (m.subtype === 'task_started' || m.subtype === 'task_notification')) { if (m.subtype === 'task_started') tasks.set(m.task_id, m.tool_use_id); else tasks.delete(m.task_id); if (idle) rest(); return; }
    if (m.type === 'system' && m.permissionMode) {          // Claude Code changed to or from plan mode by itself
      if (m.permissionMode === 'plan' && option('mode') !== 'plan') emit({set: {mode: 'plan'}});
      if (m.permissionMode !== 'plan' && option('mode') === 'plan') emit({set: {mode: ''}});
    }
    if (m.type === 'stream_event') {
      if (m.parent_tool_use_id) return;  // a helper agent's own text
      const e = m.event;
      if (e.type === 'message_start') { streamed = idle = false; if (!asks.length) emit({state: 'busy'}); }       // also when Claude goes on by itself, as after a background task
      if (e.type === 'content_block_delta' && e.delta.type === 'text_delta') { streamed = said = true; out(e.delta.text); }
      if (e.type === 'content_block_stop' && midline) out('\n');
    } else if (m.type === 'assistant') {
      if (m.uuid && !m.parent_tool_use_id) emit({at: m.uuid});
      for (const c of m.message.content) {
        if (c.type === 'tool_use' && c.name !== 'AskUserQuestion') begin(c);
        else if (c.type === 'text' && !streamed && !m.parent_tool_use_id) { said = true; line(c.text + '\n'); }
      }
    } else if (m.type === 'user' && Array.isArray(m.message?.content)) {
      for (const c of m.message.content) if (c.type === 'tool_result') { finish(c, m.tool_use_result); const r = m.tool_use_result; if (!r?.backgroundTaskId && !r?.isAsync) for (const [id, use] of tasks) if (use === c.tool_use_id) tasks.delete(id); }
    } else if (m.type === 'control_request' && m.request.subtype === 'can_use_tool') {
      const {tool_name: tool, input} = m.request;
      asks.push({id: m.request_id, tool, input, ...(tool === 'AskUserQuestion' && input.questions?.length ? {questions: input.questions, at: 0, answers: {}} : {})});
      const free = option('mode') === 'all' || (option('mode') === 'edits' && EDITS.includes(tool));
      if (free && !asks.at(-1).questions && tool !== 'ExitPlanMode') { const a = asks.pop(); respond(a, {behavior: 'allow', updatedInput: input}); }     // real questions are still shown
      else if (asks.length === 1) show();
    } else if (m.type === 'control_cancel_request') {
      const i = asks.findIndex(a => a.id === m.request_id);
      if (i >= 0) { asks.splice(i, 1); if (i === 0) show(); }
    } else if (m.type === 'result') {
      total = m;
      if (m.subtype === 'success' && !m.is_error && !said && m.result) line(m.result + '\n');       // the answer of a command such as /context
      if (m.subtype !== 'success' || m.is_error) line(`[${m.result || m.errors?.join('; ') || m.subtype}]\n`);
      for (const f of [...folds.values()]) fold({...f, state: 'stopped'});
      folds.clear(); asks.length = 0; rest();
    }
  });
  const commands = r => emit({commands: (r.commands || []).map(c => ({name: c.name, hint: c.argumentHint || '', about: (c.description || '').slice(0, 300)}))});
  request({subtype: 'initialize'}).then(commands).catch(() => {});
  // Skills switched on or off for this session while it is open are read again just before the next message.
  const mine = () => own ? linked(own).sort().join('/') : ''; let known = mine(), held = null;
  const fresh = async () => { const now = mine(); if (now === known) return; known = now; await request({subtype: 'reload_plugins'}).then(commands).catch(e => console.log('skills:', e.message)); };
  const gone = new Promise(r => p.on('close', r));
  const k = v => v >= 1000 ? `${Math.round(v / 1000)}k` : String(v ?? 0);
  // What the screen can ask for: rows of name and value, grouped.
  const asked = {
    async usage() {
      const c = await request({subtype: 'get_context_usage'}), parts = [];
      parts.push(['Room in this conversation', 'When it is full, Claude Code summarises the conversation by itself. /compact does it now.', [['Used', `${k(c.totalTokens)} of ${k(c.maxTokens)} (${c.percentage}%)`], ...c.categories.filter(x => x.tokens && !x.isDeferred && !/free|buffer/i.test(x.name)).map(x => [x.name, k(x.tokens)])]]);
      if (total) parts.push(['Since this session was opened', 'The price is what the API would charge. A subscription is not billed this way.', [['Price at API rates', `$${(total.total_cost_usd || 0).toFixed(2)}`], ...Object.entries(total.modelUsage || {}).map(([m, u]) => [m.replace(/^claude-|-\d{8}$/g, ''), `${k((u.inputTokens || 0) + (u.cacheReadInputTokens || 0) + (u.cacheCreationInputTokens || 0))} in, ${k(u.outputTokens)} out`])]]);
      return parts;
    },
    async connectors() { return ((await request({subtype: 'mcp_status'})).mcpServers || []).map(s => ({name: s.name, state: s.status, tools: s.tools?.length || 0, error: s.error || ''})); },
    async connect({name}) { const r = await request({subtype: 'mcp_authenticate', serverName: String(name)}); return {url: r.authUrl || r.url || ''}; },
  };
  p.stderr.setEncoding('utf8').on('data', d => { errors = (errors + d).slice(-1000); });
  p.stdin.on('error', () => {});
  p.on('error', e => emit({closed: e.message}));
  p.on('close', code => { for (const f of [...waiting.values()]) f({subtype: 'error', error: 'The session was closed'}); emit({closed: code ? `${errors.trim() || 'exit ' + code}` : ''}); });
  return {
    in(t, files = [], id) {                  // attached pictures are sent along; other files are named, so Claude Code can open them
      const names = files.length ? `${t ? '\n\n' : ''}[Attached: ${files.map(f => tidy(f)).join(', ')}]` : '';
      if (asks.length) return answer(t + names);
      const pictures = files.filter(f => IMAGE[path.extname(f).toLowerCase()]).map(f => ({type: 'image', source: {type: 'base64', media_type: IMAGE[path.extname(f).toLowerCase()], data: fs.readFileSync(f).toString('base64')}}));
      let about = ''; try { about = hint(t, own); } catch (e) { console.log('skills:', e.message); }
      said = idle = false; emit({state: 'busy'}); const send = () => write({type: 'user', ...(id ? {uuid: id} : {}), message: {role: 'user', content: pictures.length ? [...pictures, {type: 'text', text: t + names + about}] : t + names + about}});
      if (mine() === known) send(); else { const turn = held = {}; fresh().then(() => { if (held === turn) { held = null; send(); } }); }
    },
    stop() { if (held) { held = null; return rest(); } write({type: 'control_request', request_id: `stop${++n}`, request: {subtype: 'interrupt'}}); },
    close() { p.stdin.end(); setTimeout(() => { if (p.exitCode === null) p.kill(); }, 4000); return gone; },
    option(name, v) {                    // changed while the session is open
      const r = {model: {subtype: 'set_model', model: v || 'default'}, effort: {subtype: 'apply_flag_settings', settings: {effortLevel: v || null}}, mode: {subtype: 'set_permission_mode', mode: v === 'plan' ? 'plan' : 'default'}}[name];
      if (r) request(r).catch(e => line(`[${e.message}]\n`));
      if (name === 'mode') for (let i = asks.length - 1; i >= 0; i--) if (!asks[i].questions && asks[i].tool !== 'ExitPlanMode' && (v === 'all' || (v === 'edits' && EDITS.includes(asks[i].tool)))) { const [a] = asks.splice(i, 1); respond(a, {behavior: 'allow', updatedInput: a.input}); if (i === 0) { emit({state: 'busy'}); show(); } }
    },
    async rewind(id) {                   // put files back as they were before this message
      const r = await request({subtype: 'rewind_files', user_message_id: id}); return r.filesChanged?.length ? `${r.filesChanged.length} file(s) restored` : 'No files had to be restored';
    },
    call(name, args) { if (!Object.hasOwn(asked, name)) throw new Error('Not available'); return asked[name](args); },
  };
}

// A deleted session: remove what Claude Code kept for these chats. The project folder and Claude's memory of the project stay.
export function erase(ids) {
  const home = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude'), list = d => { try { return fs.readdirSync(d); } catch { return []; } };
  const temp = path.join(process.env.CLAUDE_CODE_TMPDIR || (process.getuid ? '/tmp' : os.tmpdir()), process.getuid ? `claude-${process.getuid()}` : 'claude');
  const edits = path.join(home, 'file-history'), kept = new Set(ids.flatMap(id => list(path.join(edits, id))));       // names made from the paths of the edited files
  for (const id of ids.filter(x => /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(x))) {
    for (const d of ['file-history', 'session-env', 'tasks']) fs.rmSync(path.join(home, d, id), {recursive: true, force: true});
    for (const root of [path.join(home, 'projects'), temp]) for (const d of list(root)) {
      const mine = list(path.join(root, d)).filter(f => f === id || f === id + '.jsonl'); if (!mine.length) continue;
      for (const f of mine) fs.rmSync(path.join(root, d, f), {recursive: true, force: true});
      for (const e of ['memory', '']) try { fs.rmdirSync(path.join(root, d, e)); } catch {}       // only when empty
    }
  }
  // Each reopening leaves a copy of those edits under an id that Claude Code never tells and that has no chat.
  const chats = new Set(list(path.join(home, 'projects')).flatMap(d => list(path.join(home, 'projects', d))));
  for (const id of list(edits)) { const files = list(path.join(edits, id)); if (files.length && !chats.has(id + '.jsonl') && files.every(f => kept.has(f))) fs.rmSync(path.join(edits, id), {recursive: true, force: true}); }
}

// Connectors (MCP servers) for all sessions; Claude Code keeps them itself.
const run = (settings, args) => new Promise((ok, no) => execFile(settings.command, args, {timeout: 40000, cwd: os.tmpdir(), env: {...process.env, ...settings.env}}, (e, out, err) => e ? no(new Error((err || out || e.message).trim().slice(0, 300))) : ok(out)).stdin.end());
const named = name => { if (!/^[A-Za-z0-9_][A-Za-z0-9_-]{0,39}$/.test(name || '')) throw new Error('Use letters, numbers, - and _ for the name'); return name; };
export const calls = {
  skills: (settings, args, own) => skills(own),
  skill(settings, {name, on}, own) { turn(name, on, own); return {}; },          // for one session, or for all that are started or reopened afterwards
  // How much of the plan's limits is used, as of the last reply on this phone. used: 0 to 1
  limits() {
    let x; try { x = JSON.parse(fs.readFileSync(LIMITS_FILE, 'utf8')); } catch { return {at: 0, rows: []}; }
    const name = k => k === '5h' ? 'Current session' : k === '7d' ? 'All models' : k.replace(/^7d_(\w)/, (_, c) => c.toUpperCase());
    return {at: x.at, rows: Object.entries(x.limits).map(([k, l]) => ({id: k, name: name(k), used: l.utilization, resets: l.reset || 0})).sort((a, b) => (a.id !== '5h') - (b.id !== '5h') || a.id.length - b.id.length)};
  },
  async refresh(settings) {              // a very small question, because only a reply brings new numbers
    await run({...settings, env: {LIMITS_FILE}}, ['-p', 'ok', '--model', 'haiku', '--tools', '', '--system-prompt', 'Reply: ok', '--no-session-persistence']); return calls.limits();
  },
  connectors() {
    let c = {}; try { c = JSON.parse(fs.readFileSync(path.join(os.homedir(), '.claude.json'), 'utf8')).mcpServers || {}; } catch (e) { if (e.code !== 'ENOENT') throw e; }
    return Object.entries(c).map(([name, s]) => ({name, target: s.url || [s.command, ...(s.args || [])].join(' ')}));
  },
  async add(settings, {name, target, key}) {
    target = String(target || '').trim(); named(name); if (!target) throw new Error('Enter an address or a command');
    if (/^https?:\/\//.test(target)) await run(settings, ['mcp', 'add', '--scope', 'user', '--transport', /\/sse\/?$/.test(target) ? 'sse' : 'http', name, target, ...(key ? ['--header', `Authorization: Bearer ${key}`] : [])]);
    else await run(settings, ['mcp', 'add', '--scope', 'user', name, '--', ...target.match(/"[^"]*"|'[^']*'|\S+/g).map(x => x.replace(/^(["'])(.*)\1$/, '$2'))]);
    return {};
  },
  async remove(settings, {name}) { await run(settings, ['mcp', 'remove', '--scope', 'user', named(name)]); return {}; },
};
