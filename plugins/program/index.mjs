// Runs any command and connects its input and output.
// settings: {command, args?, env?, newline?, first?}  first: a line sent right after starting
import {spawn, execFile} from 'node:child_process';
import {StringDecoder} from 'node:string_decoder';
const WIN = process.platform === 'win32';

export default function ({settings, folder}, emit) {
  // On Unix the program leads its own group, so stop reaches whatever it started too.
  const p = spawn(settings.command, settings.args || [], {cwd: folder, env: {...process.env, ...settings.env}, detached: !WIN, windowsHide: true});
  for (const s of [p.stdout, p.stderr]) { const d = new StringDecoder('utf8'); s.on('data', b => emit({out: d.write(b)})); }
  p.stdin.on('error', () => {});
  p.on('error', e => emit({closed: e.message}));
  p.on('close', (code, sig) => emit({closed: sig ? `stopped (${sig})` : `exit ${code}`}));
  if (settings.first) p.stdin.write(settings.first + (settings.newline ?? '\n'));
  const signal = s => { try { process.kill(-p.pid, s); } catch {} };
  return {
    in: t => p.stdin.write(t + (settings.newline ?? '\n')),
    stop() {
      if (!WIN) return signal('SIGINT');
      // Windows has no Ctrl+C for a hidden program: end what the shell started, keep the shell.
      execFile('powershell', ['-NoProfile', '-Command', `Get-CimInstance Win32_Process -Filter "ParentProcessId=${p.pid}" | Where-Object Name -ne 'conhost.exe' | ForEach-Object { taskkill /T /F /PID $_.ProcessId }`], {windowsHide: true}, () => {});
    },
    close() {
      p.stdin.end();
      setTimeout(() => { if (p.exitCode === null && p.signalCode === null) WIN ? execFile('taskkill', ['/T', '/F', '/PID', String(p.pid)], () => {}) : signal('SIGKILL'); }, 1500);
    },
  };
}
