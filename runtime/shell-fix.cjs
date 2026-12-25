// Rootless iOS has no /bin/sh. Point Node's default shell at the jailbreak's one.
const cp = require('child_process'), SH = '/var/jb/bin/sh';
const isObj = x => x && typeof x === 'object' && !Array.isArray(x);
for (const n of ['spawn', 'spawnSync', 'execFile', 'execFileSync']) {
  const f = cp[n];
  const w = function (...a) {
    const i = a.findIndex(isObj);
    if (i > 0 && (a[i].shell === true || a[i].shell === '/bin/sh')) a[i] = { ...a[i], shell: SH };
    return f.apply(this, a);
  };
  cp[n] = Object.defineProperties(w, Object.getOwnPropertyDescriptors(f));
}
for (const n of ['exec', 'execSync']) {
  const f = cp[n];
  const w = function (cmd, o, ...r) {
    if (typeof o === 'function') { r.unshift(o); o = {}; }
    return f.call(this, cmd, { ...o, shell: typeof o?.shell === 'string' && o.shell !== '/bin/sh' ? o.shell : SH }, ...r);
  };
  cp[n] = Object.defineProperties(w, Object.getOwnPropertyDescriptors(f));
}
require('module').syncBuiltinESMExports();
