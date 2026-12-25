// Every reply from Anthropic says in its headers how much of the plan's limits is used. Keep the latest numbers in
// LIMITS_FILE for the app and the widget. Only those headers are read; the login and the messages are not touched.
const fs = require('fs'), file = process.env.LIMITS_FILE, real = globalThis.fetch;
if (file && real) globalThis.fetch = async function (...a) {
  const r = await real.apply(this, a);
  try {
    const limits = {};
    for (const [k, v] of r.headers) { const m = /^anthropic-ratelimit-unified-(\d+[hd](?:_\w+)?)-(utilization|reset)$/.exec(k); if (m && Number.isFinite(+v)) (limits[m[1]] ??= {})[m[2]] = +v; }
    for (const k in limits) if (limits[k].utilization === undefined) delete limits[k];
    if (Object.keys(limits).length) { const t = `${file}.${process.pid}`; fs.writeFileSync(t, JSON.stringify({at: Math.round(Date.now() / 1000), limits}), {mode: 0o600}); fs.renameSync(t, file); }
  } catch {}
  return r;
};
