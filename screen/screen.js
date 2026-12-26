// The screen: shows output, sends input. It does not know what is behind a session.
const $ = id => document.getElementById(id);
if (location.hash.length > 1) { sessionStorage.token = location.hash.slice(1); history.replaceState(null, '', '/'); }
const auth = {authorization: 'Bearer ' + (sessionStorage.token || '')};
const sessions = new Map();
let types = [], current = sessionStorage.current || '', online = false;
const WORDS = {waiting: 'Ready', busy: 'Working', background: 'Background task', closed: 'Closed'};

const clean = t => t.replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, '').replace(/\x1b[[(][0-9;?]*[ -/]*[@-~]/g, '').replace(/\r\n/g, '\n').replace(/[^\n]*\r(?!$)/g, '').replace(/[\x00-\x08\x0b-\x1f\x7f]/g, '');

async function post(m) {
  try {
    const r = await fetch('/io', {method: 'POST', headers: auth, body: JSON.stringify(m)}), j = await r.json();
    if (!r.ok) throw new Error(j.error);
    return j;
  } catch (e) { $('link').textContent = 'Not sent: ' + e.message; return null; }
}

// On a phone the list and the session are separate pages; on a wide screen "open" changes nothing.
const wide = matchMedia('(min-width: 641px)');
function show(id) { current = sessionStorage.current = id; document.body.classList.add('open'); draw(); if (wide.matches) $('text').focus(); }
function drawList() {
  $('list').replaceChildren(...[...sessions.values()].map(s => {
    const b = document.createElement('button'), i = document.createElement('i'), n = document.createElement('b'), w = document.createElement('small');
    b.className = s.state; b.setAttribute('aria-current', s.id === current);
    n.textContent = s.name; w.textContent = WORDS[s.state]; b.append(i, n, w);
    b.onclick = () => show(s.id);
    return b;
  }));
}
function drawHead() {
  const s = sessions.get(current);
  $('title').textContent = s ? s.name : 'No session open';
  $('sub').textContent = s ? [s.type, s.folder, WORDS[s.state]].filter(Boolean).join(' · ') : 'Start one with New session.';
  for (const id of ['stop', 'toggle', 'remove', 'send']) $(id).hidden = !s;
  if (s) { $('stop').disabled = s.state === 'closed'; $('toggle').textContent = s.state === 'closed' ? 'Reopen' : 'Close'; }
  for (const b of $('log').querySelectorAll('.pick button')) b.disabled = !online || s?.state === 'closed' || b.closest('.ask') !== $('log').lastElementChild;
}
// A block that can be opened and closed; changed lines are coloured.
const opened = new Set();
function folded(f) {
  const d = document.createElement('details'), h = document.createElement('summary'), n = document.createElement('b'), t = document.createElement('pre');
  d.className = 'fold ' + f.state; d.dataset.id = f.id; d.open = opened.has(f.id); d.ontoggle = () => opened[d.open ? 'add' : 'delete'](f.id);
  n.textContent = f.title; h.append(n, ' ' + clean(f.detail || ''));
  for (const l of clean(f.text || f.note || '').split('\n')) { const x = document.createElement('span'); x.textContent = l + '\n'; if (f.kind === 'diff') x.className = {'+': 'plus', '-': 'minus', '@': 'at'}[l[0]] || ''; t.append(x); }
  d.append(h, t); return d;
}
function block(m) {
  if (m.fold) return folded(m.fold);
  const d = document.createElement('div');
  d.className = m.in !== undefined ? 'in' : m.choices ? 'ask' : 'out';
  d.textContent = clean(m.in ?? m.out) + (m.files ? `\n[${m.files.join(', ')}]` : '');
  if (m.choices) {
    const p = document.createElement('div'); p.className = 'pick';
    for (const c of m.choices) { const b = document.createElement('button'); b.type = 'button'; b.textContent = c; b.onclick = () => post({s: current, in: c}); p.append(b); }
    d.append(p);
  }
  return d;
}
function draw() {
  const s = sessions.get(current);
  $('log').replaceChildren(...(s?.log || []).map(block));
  drawList(); drawHead(); $('log').scrollTop = $('log').scrollHeight;
}
function add(s, m) {
  const at = m.fold ? s.log.findLastIndex(x => x.fold?.id === m.fold.id) : -1;
  if (at >= 0) { s.log[at] = m; if (s.id === current) $('log').children[at]?.replaceWith(folded(m.fold)); return; }
  const last = s.log.at(-1), join = m.out !== undefined && last?.out !== undefined && !last.choices && !m.choices && last.out.length < 8000;
  if (join) last.out += m.out; else s.log.push(m);
  if (s.id !== current) return;
  const log = $('log'), low = log.scrollHeight - log.scrollTop - log.clientHeight < 60;
  if (join) log.lastElementChild.textContent = clean(last.out); else log.append(block(m));
  if (low || m.in !== undefined) log.scrollTop = log.scrollHeight;
  drawHead();
}
function receive(m) {
  if (m.types) {
    types = m.types; sessions.clear(); for (const s of m.sessions) sessions.set(s.id, s);
    if (!sessions.has(current)) current = [...sessions.keys()].at(-1) || '';
    draw();
  } else if (m.settings || m.commands || m.options) { /* this screen has no settings, command menu or session options */ }
  else if (m.reset) { sessions.set(m.reset.id, m.reset); draw(); }
  else if (m.add) { sessions.set(m.add.id, {...m.add, log: []}); drawList(); }
  else if (m.remove) { sessions.delete(m.remove); if (current === m.remove) { current = [...sessions.keys()].at(-1) || ''; document.body.classList.remove('open'); } draw(); }
  else if (m.order) { const all = new Map(sessions); sessions.clear(); for (const id of m.order) if (all.has(id)) sessions.set(id, all.get(id)); drawList(); }
  else {
    const s = sessions.get(m.s); if (!s) return;
    if (m.name) { s.name = m.name; drawList(); drawHead(); }
    else if (m.state) { s.state = m.state; drawList(); drawHead(); }
    else { const {s: _, ...rest} = m; add(s, rest); }
  }
}
async function listen() {
  for (;;) {
    let why = 'Not connected. Trying again…';
    try {
      const r = await fetch('/io', {headers: auth});
      if (r.status === 401) why = 'Not allowed. Open the app with its launcher.';
      else {
        online = true; $('link').textContent = 'Connected';
        const reader = r.body.pipeThrough(new TextDecoderStream()).getReader();
        for (let rest = ''; ;) {
          const {value, done} = await reader.read(); if (done) break;
          const lines = (rest + value).split('\n'); rest = lines.pop();
          for (const l of lines) if (l) receive(JSON.parse(l));
        }
      }
    } catch {}
    online = false; $('link').textContent = why; drawHead();
    await new Promise(r => setTimeout(r, 2000));
  }
}

$('send').onsubmit = async e => {
  e.preventDefault(); const t = $('text').value; if (!t.trim() || !current) return;
  $('text').value = ''; size(); if (!await post({s: current, in: t}) && !$('text').value) { $('text').value = t; size(); }
};
const size = () => { const t = $('text'); t.style.height = 'auto'; t.style.height = t.scrollHeight + 2 + 'px'; };
$('text').oninput = size;
$('text').onkeydown = e => { if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) { e.preventDefault(); $('send').requestSubmit(); } };
$('stop').onclick = () => post({s: current, do: 'stop'});
$('toggle').onclick = () => post({s: current, do: sessions.get(current).state === 'closed' ? 'open' : 'close'});
$('remove').onclick = () => { const s = sessions.get(current); if (confirm(`Delete "${s.name}" and its history?`)) post({s: s.id, do: 'remove'}); };
$('back').onclick = () => document.body.classList.remove('open');
$('text').onfocus = () => { document.body.classList.add('typing'); setTimeout(() => { $('log').scrollTop = $('log').scrollHeight; }, 350); };
$('text').onblur = () => document.body.classList.remove('typing');
$('title').ondblclick = () => { const s = sessions.get(current), n = s && prompt('Name', s.name); if (n?.trim()) post({s: s.id, name: n}); };
$('new').onclick = () => {
  $('type').replaceChildren(...types.map(t => new Option(t.name))); $('name').value = $('folder').value = ''; $('dlg').showModal();
};
$('cancel').onclick = () => $('dlg').close();
$('make').onsubmit = async () => {
  const r = await post({new: {type: $('type').value, name: $('name').value.trim(), folder: $('folder').value.trim()}});
  if (r) show(r.id);
};
listen();
