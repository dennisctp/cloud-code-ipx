// Skills that are switched off wait in a folder of their own, where Claude Code does not look.
// Also the command "skills" (runtime/tools/skills), with which an agent searches them and, after the user agreed, switches one on
// for its own session (SESSION_OWN is that session's folder).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
const place = on => path.join(os.homedir(), '.claude', on ? 'skills' : 'skills-off');
function about(file) {                   // the description at the top of a SKILL.md, also when it is written over several lines
  let t; try { t = fs.readFileSync(file, 'utf8').slice(0, 6000); } catch { return 'SKILL.md is missing'; }
  const m = /^---\r?\n(?:.*\n)*?description:[ \t]*(.*(?:\r?\n[ \t]+.*)*)/.exec(t); return m?.[1].replace(/^[>|][-+]?\s*/, '').replace(/\s+/g, ' ').trim().replace(/^(["'])(.*)\1$/, '$2') || 'No description';
}
// A session has a folder of its own with links to the skills that only it uses. Without `own`, on and off are for all sessions.
const links = own => path.join(own, '.claude', 'skills');
export const linked = own => { try { return fs.readdirSync(links(own)).filter(n => fs.existsSync(path.join(links(own), n, 'SKILL.md'))); } catch (e) { if (e.code === 'ENOENT') return []; throw e; } };
export const prepare = own => { fs.mkdirSync(links(own), {recursive: true}); return own; };
export function skills(own) {            // all: it is on for all sessions
  const list = on => { let d; try { d = fs.readdirSync(place(on)); } catch (e) { if (e.code === 'ENOENT') return []; throw e; } return d.filter(n => n[0] !== '.' && fs.statSync(path.join(place(on), n), {throwIfNoEntry: false})?.isDirectory()).map(name => ({name, on, about: about(path.join(place(on), name, 'SKILL.md'))})); };
  const all = [...list(true), ...list(false)].sort((a, b) => a.name.localeCompare(b.name)); if (!own) return all;
  const here = new Set(linked(own)); return all.map(k => ({...k, on: k.on || here.has(k.name), all: k.on}));
}
export function turn(name, on, own) {    // returns where its SKILL.md is now
  if (typeof name !== 'string' || !name || name[0] === '.' || /[\\/]/.test(name)) throw new Error('Unknown skill'); const from = path.join(place(!on), name), to = path.join(place(!!on), name), file = path.join(to, 'SKILL.md');
  if (own) {
    const everywhere = path.join(place(true), name), waits = path.join(place(false), name), link = path.join(prepare(own), '.claude', 'skills', name);
    if (fs.existsSync(everywhere)) { if (on) return path.join(everywhere, 'SKILL.md'); throw new Error('This skill is on for all sessions. Turn it off in Settings, Skills.'); }
    if (on && !fs.existsSync(waits)) throw new Error('Unknown skill');
    fs.rmSync(link, {force: true}); if (on) fs.symlinkSync(waits, link, 'junction'); return path.join(waits, 'SKILL.md');
  }
  if (!fs.existsSync(from)) { if (fs.existsSync(to)) return file; throw new Error('Unknown skill'); } if (fs.existsSync(to)) throw new Error('There is another skill with this name');
  fs.mkdirSync(place(!!on), {recursive: true}); fs.renameSync(from, to); return file;
}
function find(words, own, max = 12, sure = false) {      // best first: rare words count more, and words in the name most
  const all = skills(own).map(k => ({...k, n: k.name.toLowerCase(), t: `${k.name} ${k.about}`.toLowerCase(), score: 0, words: 0}));
  for (const w of new Set(words.toLowerCase().split(/[^\p{L}\p{N}+#.]+/u).map(w => w.replace(/^\.+|\.+$/g, '')).filter(w => w.length > 1))) {
    const at = new RegExp(`(^|[^\\p{L}\\p{N}])${w.replace(/[.+]/g, '\\$&').replace(/(?<=\p{L}{3})s$/u, 's?')}`, 'u'), hits = all.filter(k => at.test(k.t)); if (sure && (w.length < 3 || hits.length > all.length / 8 + 3)) continue;     // a word that is everywhere says nothing
    for (const k of hits) { const named = at.test(k.n); k.score += Math.log(1 + all.length / hits.length) * (named ? 3 : 1); k.words += named ? 2 : 1; }
  }
  return all.filter(k => k.score && (!sure || k.words > 1)).sort((a, b) => b.score - a.score).slice(0, max);
}
// Goes along with a request, for the agent only: skills that are off and look related. The agent decides whether one is worth proposing.
export function hint(text, own) {
  if (text.startsWith('/') || text.trim().split(/\s+/).length < 4) return ''; const f = find(text.slice(0, 4000), own, 5, true).filter(k => !k.on); if (!f.length) return '';
  return `\n\n<system-reminder>These skills are switched off and look related to this request:\n${f.map(k => `- ${k.name}: ${k.about.slice(0, 220)}`).join('\n')}\nIf one would clearly help with this request and the user has not declined it before, stop before doing the work: name it, say in a sentence what it would add, and ask whether to turn it on for this session. After the user agrees, do this first: run the Bash command 'skills on NAME' (the Skill tool cannot do it), then read the SKILL.md it prints and follow it. If none would, ignore this list and do not mention it.</system-reminder>`;
}
if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(import.meta.filename)) {
  const own = process.env.SESSION_OWN, [what, ...a] = process.argv.slice(2), show = k => console.log(`${k.name}${k.on ? ' (on)' : ''}: ${k.about.slice(0, 300)}`);
  try {
    if (what === 'find' && a.length) { const f = find(a.join(' '), own); if (f.length) f.forEach(show); else console.log('Nothing found. Try other words.'); }
    else if (what === 'on' && a.length === 1) console.log(`${a[0]} is on${own ? ' for this session' : ''}. Its instructions: ${turn(a[0], true, own)}`);
    else if (what === 'off' && a.length === 1) { turn(a[0], false, own); console.log(`${a[0]} is off.`); }
    else if (what === 'list') skills(own).filter(k => k.on).forEach(show);
    else console.log('skills find WORDS | skills on NAME | skills off NAME | skills list (those that are on)');
  } catch (e) { console.error(e.message); process.exitCode = 1; }
}
