// Skills that are switched off wait in a folder of their own, where Claude Code does not look.
// Also the command "skills" (runtime/tools/skills), with which an agent searches them and, after the user agreed, switches one on.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
const place = on => path.join(os.homedir(), '.claude', on ? 'skills' : 'skills-off');
function about(file) {                   // the description at the top of a SKILL.md, also when it is written over several lines
  let t; try { t = fs.readFileSync(file, 'utf8').slice(0, 6000); } catch { return 'SKILL.md is missing'; }
  const m = /^---\r?\n(?:.*\n)*?description:[ \t]*(.*(?:\r?\n[ \t]+.*)*)/.exec(t); return m?.[1].replace(/^[>|][-+]?\s*/, '').replace(/\s+/g, ' ').trim().replace(/^(["'])(.*)\1$/, '$2') || 'No description';
}
export function skills() {
  const list = on => { let d; try { d = fs.readdirSync(place(on)); } catch (e) { if (e.code === 'ENOENT') return []; throw e; } return d.filter(n => n[0] !== '.' && fs.statSync(path.join(place(on), n), {throwIfNoEntry: false})?.isDirectory()).map(name => ({name, on, about: about(path.join(place(on), name, 'SKILL.md'))})); };
  return [...list(true), ...list(false)].sort((a, b) => a.name.localeCompare(b.name));
}
export function turn(name, on) {         // returns where its SKILL.md is now
  if (typeof name !== 'string' || !name || name[0] === '.' || /[\\/]/.test(name)) throw new Error('Unknown skill'); const from = path.join(place(!on), name), to = path.join(place(!!on), name), file = path.join(to, 'SKILL.md');
  if (!fs.existsSync(from)) { if (fs.existsSync(to)) return file; throw new Error('Unknown skill'); } if (fs.existsSync(to)) throw new Error('There is another skill with this name');
  fs.mkdirSync(place(!!on), {recursive: true}); fs.renameSync(from, to); return file;
}
function find(words, max = 12, sure = false) {      // best first: rare words count more, and words in the name most
  const all = skills().map(k => ({...k, n: k.name.toLowerCase(), t: `${k.name} ${k.about}`.toLowerCase(), score: 0, words: 0}));
  for (const w of new Set(words.toLowerCase().split(/[^\p{L}\p{N}+#.]+/u).map(w => w.replace(/^\.+|\.+$/g, '')).filter(w => w.length > 1))) {
    const at = new RegExp(`(^|[^\\p{L}\\p{N}])${w.replace(/[.+]/g, '\\$&').replace(/(?<=\p{L}{3})s$/u, 's?')}`, 'u'), hits = all.filter(k => at.test(k.t)); if (sure && (w.length < 3 || hits.length > all.length / 8 + 3)) continue;     // a word that is everywhere says nothing
    for (const k of hits) { const named = at.test(k.n); k.score += Math.log(1 + all.length / hits.length) * (named ? 3 : 1); k.words += named ? 2 : 1; }
  }
  return all.filter(k => k.score && (!sure || k.words > 1)).sort((a, b) => b.score - a.score).slice(0, max);
}
// Goes along with a request, for the agent only: skills that are off and look related. The agent decides whether one is worth proposing.
export function hint(text) {
  if (text.startsWith('/') || text.trim().split(/\s+/).length < 4) return ''; const f = find(text.slice(0, 4000), 5, true).filter(k => !k.on); if (!f.length) return '';
  return `\n\n<system-reminder>These skills are switched off and look related to this request:\n${f.map(k => `- ${k.name}: ${k.about.slice(0, 220)}`).join('\n')}\nIf one would clearly help with this request and the user has not declined it before, stop before doing the work: name it, say in a sentence what it would add, and ask whether to turn it on. After the user agrees, do this first: run the Bash command 'skills on NAME' (the Skill tool cannot do it), then read the SKILL.md it prints and follow it. If none would, ignore this list and do not mention it.</system-reminder>`;
}
if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(import.meta.filename)) {
  const [what, ...a] = process.argv.slice(2), show = k => console.log(`${k.name}${k.on ? ' (on)' : ''}: ${k.about.slice(0, 300)}`);
  try {
    if (what === 'find' && a.length) { const f = find(a.join(' ')); if (f.length) f.forEach(show); else console.log('Nothing found. Try other words.'); }
    else if (what === 'on' && a.length === 1) console.log(`${a[0]} is on. Its instructions: ${turn(a[0], true)}`);
    else if (what === 'off' && a.length === 1) { turn(a[0], false); console.log(`${a[0]} is off.`); }
    else if (what === 'list') skills().filter(k => k.on).forEach(show);
    else console.log('skills find WORDS | skills on NAME | skills off NAME | skills list (those that are on)');
  } catch (e) { console.error(e.message); process.exitCode = 1; }
}
