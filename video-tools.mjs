// Installs the video editor's tools into ~/.tzevet-hasochnim/video (decision 64): yt-dlp,
// FFmpeg + ffprobe, HyperFrames, and a browser to render with. All from the official sources,
// into the user's own folder, no administrator rights.
// This is stage 2 of the install (SPEC 5.20, decision 70): the installer starts it in the
// background after stage 1, while the participant runs /התחלה in a second window. It asks
// nothing, writes only to its own folder and to one state file, and never to ידע/ or CLAUDE.md.
//
// Usage: node video-tools.mjs [--state <file>] [--from <folder>]
//   --state <file>   progress for the manager and /בדיקה (JSON, see writeState)
//   --from <folder>  take the tools from a folder (the backup USB stick) instead of the internet
//   --from-prep      run by the prep at home: its messages say to run the prep again
//   --check          installs nothing; prints "video: ready" or "video: missing". With --state,
//                    for /כלי-וידאו (SPEC 5.25, 3; the manager, 1.8): also "video: running", and
//                    after "video: missing" the lines MISSING: <names to show>, SIZE_MB, FREE_GB, NEED_GB
//   --pick-browser   prints the browser already on this computer, or "none"
//   --pack <folder>  copies the tools installed here to <folder>/video-tools/<os>-<cpu>/ (the USB)
//   --detach         starts the install in its own process and returns at once: /כלי-וידאו from
//                    a Claude session, which may close before the download ends
//   --declined       with --state: the participant said no (5.25, 1.2). Writes "stopped" with the
//                    reason "declined", here and in extras.json, and prints "video: declined"
//   --asked          with --state: the manager asked once on its own (5.25, 2.3). Writes askedAt
//                    and prints "video: asked". askedAt stays through every later run and update
// Prints "video: kept" when everything is already there, "video: installed" after an install,
// or a line starting with ✗ and exits 1. Each step skips what is already there, so running it
// again continues from where it stopped. With --state, a run that finds another one still
// downloading with the same state file prints "video: running" and leaves it alone; one that
// finds a download with another state file (the prep at home, or stage 2 of the install) waits
// for it and then goes on from what it left (SPEC 5.23). --detach prints "video: started".

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';

const PINS = { hyperframes: '0.10.10', 'ffmpeg-static': '5.3.0', '@ffprobe-installer/ffprobe': '2.1.2' };
// Small and fast first (SPEC 5.20, 4.7): with FFmpeg and yt-dlp alone, references already work.
const NPM_GROUPS = [['ffmpeg-static', '@ffprobe-installer/ffprobe'], ['hyperframes']];
const HOME = process.env.SUPER_AGENTS_VIDEO_HOME || path.join(os.homedir(), '.tzevet-hasochnim', 'video');
const TOOLS = path.join(HOME, 'tools.json');
const isWin = process.platform === 'win32';
const PLATFORM = `${process.platform}-${process.arch}`;
// No progress for this long stops the step (SPEC 5.20, 4.5: the venue Wi-Fi).
const STALL_MS = Number(process.env.SUPER_AGENTS_STALL_SECONDS || 180) * 1000;
const NEED_GB = 1;
// Nothing leaves the computer from the tools themselves (HyperFrames' own switches).
const QUIET = { DO_NOT_TRACK: '1', HYPERFRAMES_NO_TELEMETRY: '1', HYPERFRAMES_NO_UPDATE_CHECK: '1', HYPERFRAMES_SKIP_SKILLS: '1' };
const KEYS = ['ytdlp', 'ffmpeg', 'ffprobe', 'hyperframes', 'browser'];

function arg(name) { const i = process.argv.indexOf(name); return i > 0 ? process.argv[i + 1] || '' : ''; }
const STATE = arg('--state');
// --check with --state: the report of /כלי-וידאו, after the "already running" checks below.
const STATUS = process.argv.includes('--check') && Boolean(STATE);
const FROM = arg('--from');
// How to try again, in the messages: the prep at home (--from-prep, SPEC 5.23) runs again from its
// own sentence; in the work folder it is /כלי-וידאו (SPEC 5.25, 1.1).
const AGAIN = process.argv.includes('--from-prep')
  ? 'כותבים שוב ל-Claude "תכין את המחשב לסוכני העל"'
  : 'כותבים /כלי-וידאו';
// extras.json of the extras kit, next to the video folder (SPEC 5.23, 3.1).
const EXTRAS = path.join(path.dirname(HOME), 'extras.json');
// Rough download sizes, for the question of /כלי-וידאו ("בערך"): 400MB in all, like the prep.
const MB = { ytdlp: 20, ffmpeg: 80, ffprobe: 0, hyperframes: 150, browser: 150 };

// ---------- state, for the manager in the second window and for /בדיקה ----------

// The file is .kit/state/video-install.json in the work folder (the manager block, 1.7, and
// /התחלה read it): "status" is running | ready | stopped | failed, "reason" (when not ready) is
// disk | network | failed | declined (SPEC 5.25, 1.2), "done" and "failed" hold the tools by
// their keys in tools.json (ytdlp, ffmpeg, hyperframes, browser), "updatedAt" is local
// "YYYY-MM-DD HH:mm", refreshed at least every 30 seconds while it runs, and "askedAt" is when the
// manager asked once on its own (5.25, 2.3): kept from the file through every run.
const readState = () => { try { return STATE ? JSON.parse(fs.readFileSync(STATE, 'utf8')) : {}; } catch { return {}; } };
const prevState = readState();
const state = { status: 'running', reason: '', step: '', done: [], failed: [], message: '', pid: process.pid, startedAt: '', updatedAt: '' };
if (prevState.askedAt) state.askedAt = prevState.askedAt;
const stamp = () => {
  const d = new Date();
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
};
state.startedAt = stamp();
function writeState(patch = {}) {
  Object.assign(state, patch, { updatedAt: stamp() });
  if (!STATE) return;
  try { fs.mkdirSync(path.dirname(STATE), { recursive: true }); fs.writeFileSync(STATE, JSON.stringify(state, null, 2) + '\n'); } catch { /* the install goes on */ }
}
// extras.json follows the video tools (5.25, 3.8), so the next summary line and /בדיקה agree.
// Only an existing file, only its video part and its status, and never a failure of the run.
function updateExtras(video) {
  let x;
  try { x = JSON.parse(fs.readFileSync(EXTRAS, 'utf8')); } catch { return; }
  if (!x || typeof x !== 'object') return;
  x.parts = x.parts || {};
  x.parts.video = video;
  const others = Object.entries(x.parts).filter(([k]) => k !== 'video');
  if (video.status === 'installed' && x.status === 'ready-without-video' && others.every(([, p]) => p?.status === 'installed')) x.status = 'ready';
  try { fs.writeFileSync(EXTRAS, JSON.stringify(x, null, 2)); } catch { /* the state file is what counts */ }
}
// The lock of HOME (see "one download at a time"): ours from the moment we take it.
let ownLock = false;
function releaseLock() {
  if (!ownLock) return;
  try { if (fs.readFileSync(LOCK, 'utf8').trim() === String(process.pid)) fs.rmSync(LOCK, { force: true }); } catch { /* stale after 3 minutes anyway */ }
}
const heartbeat = setInterval(() => {
  if (state.status === 'running') writeState();
  if (ownLock) { try { const now = new Date(); fs.utimesSync(LOCK, now, now); } catch { /* the install goes on */ } }
}, 30000);
heartbeat.unref();
function finish(status, message, code, reason = '') {
  writeState({ status, reason, step: '', message });
  if (status === 'ready') updateExtras({ status: 'installed' });
  releaseLock();
  console.log(code ? `✗ ${message}` : message);
  process.exit(code);
}

// ---------- the browser already on the computer ----------

// Chrome, then Edge, in the places they install to. The tests pass their own list.
function systemBrowser() {
  const env = process.env;
  const list = env.SUPER_AGENTS_TEST_BROWSERS !== undefined
    ? env.SUPER_AGENTS_TEST_BROWSERS.split(path.delimiter).filter(Boolean)
    : isWin
      ? [
        path.join(env.ProgramW6432 || env.PROGRAMFILES || 'C:\\Program Files', 'Google', 'Chrome', 'Application', 'chrome.exe'),
        path.join(env['PROGRAMFILES(X86)'] || 'C:\\Program Files (x86)', 'Google', 'Chrome', 'Application', 'chrome.exe'),
        ...(env.LOCALAPPDATA ? [path.join(env.LOCALAPPDATA, 'Google', 'Chrome', 'Application', 'chrome.exe')] : []),
        path.join(env['PROGRAMFILES(X86)'] || 'C:\\Program Files (x86)', 'Microsoft', 'Edge', 'Application', 'msedge.exe'),
        path.join(env.ProgramW6432 || env.PROGRAMFILES || 'C:\\Program Files', 'Microsoft', 'Edge', 'Application', 'msedge.exe'),
      ]
      : [
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        path.join(os.homedir(), 'Applications', 'Google Chrome.app', 'Contents', 'MacOS', 'Google Chrome'),
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
      ];
  return list.find((p) => { try { return fs.statSync(p).isFile(); } catch { return false; } }) || null;
}

if (process.argv.includes('--pick-browser')) { console.log(`browser: ${systemBrowser() || 'none'}`); process.exit(0); }

// ---------- tools.json: written after every step, so what is ready can be used at once ----------

function readTools() { try { return JSON.parse(fs.readFileSync(TOOLS, 'utf8')); } catch { return {}; } }
function present(t) { return KEYS.filter((k) => t[k] && fs.existsSync(t[k])); }
function saveTools(patch) {
  const t = { ...readTools(), ...patch, pins: PINS, platform: PLATFORM, updatedAt: new Date().toISOString() };
  fs.mkdirSync(HOME, { recursive: true });
  fs.writeFileSync(TOOLS, JSON.stringify(t, null, 2) + '\n');
  return t;
}

if (process.argv.includes('--check') && !STATUS) { console.log(present(readTools()).length === KEYS.length ? 'video: ready' : 'video: missing'); process.exit(0); }

// ---------- --pack: the backup USB stick ----------

if (process.argv.includes('--pack')) {
  const outRoot = arg('--pack');
  if (!outRoot) { console.log('✗ חסר לאן לארוז: --pack <תיקייה>'); process.exit(2); }
  if (present(readTools()).filter((k) => k !== 'browser').length < KEYS.length - 1) { console.log('✗ כלי הווידאו לא מותקנים במחשב הזה, אז אין מה לארוז. מתקינים קודם.'); process.exit(1); }
  const out = path.join(outRoot, 'video-tools', PLATFORM);
  fs.rmSync(out, { recursive: true, force: true });
  fs.mkdirSync(out, { recursive: true });
  for (const part of ['package.json', 'node_modules', 'bin']) {
    const from = path.join(HOME, part);
    if (fs.existsSync(from)) fs.cpSync(from, path.join(out, part), { recursive: true });
  }
  fs.writeFileSync(path.join(out, 'pack.json'), JSON.stringify({ platform: PLATFORM, pins: PINS, packedAt: new Date().toISOString() }, null, 2) + '\n');
  console.log(`video: packed ${out}`);
  process.exit(0);
}

// ---------- --asked: the manager asked once on its own (SPEC 5.25, 2.3) ----------

if (process.argv.includes('--asked')) {
  if (!STATE) { console.log('✗ חסר --state.'); process.exit(2); }
  const s = { ...prevState, askedAt: stamp() };
  fs.mkdirSync(path.dirname(STATE), { recursive: true });
  fs.writeFileSync(STATE, JSON.stringify(s, null, 2) + '\n');
  console.log('video: asked');
  process.exit(0);
}
if (['--declined', '--sync'].some((f) => process.argv.includes(f)) && !STATE) { console.log('✗ חסר --state.'); process.exit(2); }

if (present(readTools()).length === KEYS.length) {
  writeState({ status: 'ready', reason: '', done: KEYS, message: 'כלי הווידאו כבר מותקנים.' });
  updateExtras({ status: 'installed' });
  console.log(STATUS || process.argv.includes('--sync') ? 'video: ready' : 'video: kept');
  process.exit(0);
}

// ---------- one download at a time ----------

// /כלי-וידאו while another download still runs would start a second npm into the same folder.
// Alive = its process answers and it wrote within the last 3 minutes (the heartbeat is 30 s).
const alivePid = (pid) => {
  if (!Number.isInteger(pid) || pid === process.pid) return false;
  try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; }
};
if (STATE) {
  let prev = {};
  try { prev = JSON.parse(fs.readFileSync(STATE, 'utf8')); } catch { /* no state yet */ }
  const m = /^(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d)$/.exec(prev.updatedAt || '');
  const fresh = m && Date.now() - new Date(+m[1], m[2] - 1, +m[3], +m[4], +m[5]).getTime() < 3 * 60000;
  if (prev.status === 'running' && fresh && alivePid(prev.pid)) { console.log('video: running'); process.exit(0); }
}

// The prep at home and stage 2 of the install each write their own state file, but both install
// into HOME (SPEC 5.23). A lock there, created exclusively and refreshed by the heartbeat, keeps
// one download at a time. A run that finds it held waits, writing "running" to its own state
// file, and then goes on from what the other run left.
const LOCK = path.join(HOME, 'install.lock');
function lockHeld() {
  try {
    if (Date.now() - fs.statSync(LOCK).mtimeMs >= 3 * 60000) return false;
    return alivePid(Number(fs.readFileSync(LOCK, 'utf8').trim()));
  } catch { return false; }
}
function takeLock() {
  const create = () => { fs.writeFileSync(LOCK, String(process.pid), { flag: 'wx' }); return true; };
  fs.mkdirSync(HOME, { recursive: true });
  try { return create(); } catch (e) { if (e.code !== 'EEXIST') return true; /* no lock possible here: as before */ }
  if (lockHeld()) return false;
  try { fs.rmSync(LOCK, { force: true }); return create(); } catch { return false; }
}

// ---------- --check --state and --declined: /כלי-וידאו, before any download (SPEC 5.25, 3) ----------

function freeGb() {
  try {
    let d = HOME;
    while (!fs.existsSync(d) && path.dirname(d) !== d) d = path.dirname(d);
    if (process.env.SUPER_AGENTS_TEST_FREE_GB) return Number(process.env.SUPER_AGENTS_TEST_FREE_GB);
    const s = fs.statfsSync(d);
    return (s.bavail * s.bsize) / 2 ** 30;
  } catch { return null; }
}
// Another download into HOME (the prep at home, or a run with another state file) also counts.
if ((STATUS || ['--declined', '--sync'].some((f) => process.argv.includes(f))) && lockHeld()) { console.log('video: running'); process.exit(0); }
// The names the participant sees in the question (the manager, 1.8, step 3). ffprobe comes with FFmpeg.
const NAMES = { ytdlp: 'yt-dlp', ffmpeg: 'FFmpeg', ffprobe: 'FFmpeg', hyperframes: 'HyperFrames', browser: 'דפדפן לרינדור' };
if (STATUS) {
  const have = present(readTools());
  const missing = KEYS.filter((k) => !have.includes(k));
  const free = freeGb();
  // The download needs the space only when nothing is here yet, like its own check (TS11).
  const need = have.length ? 0 : NEED_GB;
  // Short of space: the state file says so, like a download that stopped on it (5.25, 3.2).
  if (free !== null && free < need) {
    const s = { ...prevState, status: 'stopped', reason: 'disk', step: '', message: `אין מספיק מקום בדיסק לכלי הווידאו: צריך בערך ${NEED_GB}GB, ויש ${free.toFixed(1)}GB. הערכה עובדת גם בלעדיהם, ואפשר להשלים אחרי שמפנים מקום.`, updatedAt: stamp() };
    delete s.pid;
    fs.mkdirSync(path.dirname(STATE), { recursive: true });
    fs.writeFileSync(STATE, JSON.stringify(s, null, 2) + '\n');
  }
  console.log([
    'video: missing',
    `MISSING: ${[...new Set(missing.map((k) => NAMES[k]))].join(', ')}`,
    `SIZE_MB: ${missing.reduce((a, k) => a + MB[k], 0)}`,
    `FREE_GB: ${free === null ? need : free.toFixed(1)}`,
    `NEED_GB: ${need}`,
  ].join('\n'));
  process.exit(0);
}
if (process.argv.includes('--declined')) {
  const s = { ...prevState, status: 'stopped', reason: 'declined', step: '', message: 'כלי הווידאו לא הותקנו, כי בחרת לא להתקין אותם. הצוות עובד גם בלעדיהם.', updatedAt: stamp() };
  delete s.pid;
  fs.mkdirSync(path.dirname(STATE), { recursive: true });
  fs.writeFileSync(STATE, JSON.stringify(s, null, 2) + '\n');
  updateExtras({ status: 'missing', reason: 'declined' });
  console.log('video: declined');
  process.exit(0);
}

// ---------- --sync: the end of the agents' install (SPEC 5.23, 5.25) ----------

// Nothing downloads here. The state file says why the tools are missing: the reason extras.json
// holds, else the one already in the file (a "no" given to /כלי-וידאו), else "missing". askedAt
// stays, so the manager does not ask again after an update (5.25, 2.3). Prints the reason and
// the sentence for the end of the install.
if (process.argv.includes('--sync')) {
  let extrasWhy = '';
  try { extrasWhy = JSON.parse(fs.readFileSync(EXTRAS, 'utf8'))?.parts?.video?.reason || ''; } catch { /* no extras kit state */ }
  const WHY = { disk: 'אין מספיק מקום בדיסק', network: 'האינטרנט נתקע', failed: 'ההורדה נכשלה', declined: 'בחרת לא להתקין אותם', missing: 'לא נמצאו במחשב' };
  const reason = WHY[extrasWhy] ? extrasWhy : (WHY[prevState.reason] ? prevState.reason : 'missing');
  const message = reason === 'declined'
    ? 'כלי הווידאו לא הותקנו, כי בחרת לא להתקין אותם. הצוות עובד גם בלעדיהם.'
    : `כלי הווידאו לא הותקנו (${WHY[reason]}). הצוות עובד גם בלעדיהם.`;
  const s = { status: 'stopped', reason, step: '', done: [], failed: [], message, updatedAt: stamp() };
  if (prevState.askedAt) s.askedAt = prevState.askedAt;
  fs.mkdirSync(path.dirname(STATE), { recursive: true });
  fs.writeFileSync(STATE, JSON.stringify(s, null, 2) + '\n');
  console.log(`video: missing ${reason}`);
  console.log(reason === 'declined' ? `${message} כשתרצה לערוך וידאו, כותבים /כלי-וידאו.` : `${message} כדי להשלים, כותבים /כלי-וידאו.`);
  process.exit(0);
}

// ---------- --detach: from a Claude session ----------

// The same run in a process of its own, so it goes on after the session ends. On Windows it is
// created through WMI, like stage 2 in install.ps1: outside the job of the command that ran us,
// which may end its children. This process writes no state, so the child does not see itself
// as "already running".
if (process.argv.includes('--detach')) {
  const script = process.argv[1];
  const rest = process.argv.slice(2).filter((a) => a !== '--detach');
  const log = path.join(path.dirname(HOME), 'video-install.log');
  fs.mkdirSync(path.dirname(log), { recursive: true });
  let started = false;
  if (isWin && !process.env.SUPER_AGENTS_TEST_NO_WMI) {
    const q = (s) => `"${s}"`;
    // A process made through WMI gets the user's environment, not ours: the tests' folder goes along.
    const home = process.env.SUPER_AGENTS_VIDEO_HOME ? `set ${q(`SUPER_AGENTS_VIDEO_HOME=${HOME}`)} && ` : '';
    const line = `cmd.exe /c "${home}${[process.execPath, script, ...rest].map(q).join(' ')} > ${q(log)} 2>&1"`;
    const ps = `$r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = '${line.replace(/'/g, "''")}'; CurrentDirectory = '${process.cwd().replace(/'/g, "''")}' }; exit $r.ReturnValue`;
    const r = spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], { windowsHide: true, timeout: 60000 });
    started = r.status === 0;
  }
  if (!started) {
    const out = fs.openSync(log, 'w');
    const child = spawn(process.execPath, [script, ...rest], { detached: true, stdio: ['ignore', out, out], windowsHide: true });
    child.unref();
    started = Boolean(child.pid);
  }
  console.log(started ? 'video: started' : '✗ כלי הווידאו לא התחילו לרדת. מריצים שוב את ההתקנה.');
  process.exit(started ? 0 : 1);
}

writeState();
while (!takeLock()) {
  writeState({ step: 'מחכה להורדה של כלי הווידאו שכבר רצה' });
  await new Promise((r) => setTimeout(r, 10000));
}
ownLock = true;
// The other run may have installed everything in the meantime.
if (present(readTools()).length === KEYS.length) {
  writeState({ status: 'ready', reason: '', step: '', done: KEYS, message: 'כלי הווידאו כבר מותקנים.' });
  updateExtras({ status: 'installed' });
  releaseLock();
  console.log('video: kept');
  process.exit(0);
}

// ---------- disk space first (TS11) ----------

// The same measure as --check --state (Maya, VT-01), so a test can set it. No statfs: go on.
{
  const free = freeGb();
  if (free !== null && free < NEED_GB && !present(readTools()).length) {
    finish('stopped', `אין מספיק מקום בדיסק לכלי הווידאו: צריך בערך ${NEED_GB}GB, ויש ${free.toFixed(1)}GB. הערכה עובדת גם בלעדיהם, ואפשר להשלים אחרי שמפנים מקום.`, 1, 'disk');
  }
}

fs.mkdirSync(path.join(HOME, 'bin'), { recursive: true });
const pkg = path.join(HOME, 'package.json');
if (!fs.existsSync(pkg)) fs.writeFileSync(pkg, JSON.stringify({ private: true, description: 'video tools of the agent kit' }, null, 2) + '\n');

// ---------- --from: the tools from a folder (the USB stick), instead of the internet ----------

if (FROM) {
  const src = path.join(FROM, 'video-tools', PLATFORM);
  if (!fs.existsSync(src)) {
    finish('stopped', `בתיקייה ${FROM} אין כלי וידאו למחשב הזה (${PLATFORM}). בודקים שזה הדיסק הנכון.`, 1, 'failed');
  }
  writeState({ step: 'מעתיק מהדיסק' });
  // Not cpSync: a slow stick takes minutes, and the heartbeat must keep the lock fresh meanwhile.
  for (const part of ['package.json', 'node_modules', 'bin']) {
    const from = path.join(src, part);
    if (fs.existsSync(from)) await fs.promises.cp(from, path.join(HOME, part), { recursive: true, force: true });
  }
}

// ---------- the steps ----------

const req = createRequire(pkg);
const installed = (n) => { try { return JSON.parse(fs.readFileSync(req.resolve(`${n}/package.json`), 'utf8')).version === PINS[n]; } catch { return false; } };
let stalled = false;

// npm runs the packages' install scripts with "node" from the PATH (ffmpeg-static: "node
// install.js"). A Claude window opened before the prep installed Node has no node there (Maya,
// 8.12, two clean sandboxes): the folder of the Node that runs the step goes first. On Windows
// the copied environment keeps the key as it was ("Path"), so that key is the one updated.
function withNodeOnPath(env, node = process.execPath) {
  const out = { ...env };
  const key = Object.keys(out).find((k) => k.toUpperCase() === 'PATH') || 'PATH';
  out[key] = [path.dirname(node), out[key]].filter(Boolean).join(path.delimiter);
  return out;
}

function npmCli() {
  // The tests pass a stand-in that runs "node" like an install script does.
  if (process.env.SUPER_AGENTS_TEST_NPM) return process.env.SUPER_AGENTS_TEST_NPM;
  const dir = path.dirname(process.execPath);
  const places = [
    path.join(dir, 'node_modules', 'npm', 'bin', 'npm-cli.js'),
    path.join(dir, '..', 'lib', 'node_modules', 'npm', 'bin', 'npm-cli.js'),
  ];
  return places.find((p) => fs.existsSync(p)) || null;
}

// Runs a command and stops it when it prints nothing for STALL_MS. npm at --loglevel=http
// prints a line for every package it fetches, so silence means the network stopped.
function runWatched(cmd, args, env) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, { env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let last = Date.now();
    const tick = () => { last = Date.now(); };
    child.stdout.on('data', tick);
    child.stderr.on('data', tick);
    const timer = setInterval(() => {
      if (Date.now() - last > STALL_MS) { stalled = true; child.kill(); }
    }, Math.min(5000, STALL_MS / 4));
    child.on('close', (code) => { clearInterval(timer); resolve(code); });
    child.on('error', () => { clearInterval(timer); resolve(1); });
  });
}

// A download that stops when no bytes arrive for STALL_MS.
async function download(url) {
  const ctrl = new AbortController();
  let last = Date.now();
  const timer = setInterval(() => { if (Date.now() - last > STALL_MS) { stalled = true; ctrl.abort(); } }, Math.min(5000, STALL_MS / 4));
  try {
    const res = await fetch(url, { signal: ctrl.signal });
    if (!res.ok) throw new Error(String(res.status));
    const chunks = [];
    for await (const c of res.body) { chunks.push(c); last = Date.now(); }
    return Buffer.concat(chunks);
  } finally { clearInterval(timer); }
}

async function stepYtdlp() {
  const ytName = isWin ? 'yt-dlp.exe' : (process.platform === 'darwin' ? 'yt-dlp_macos' : 'yt-dlp');
  const ytdlp = path.join(HOME, 'bin', isWin ? 'yt-dlp.exe' : 'yt-dlp');
  const have = (() => { try { return fs.statSync(ytdlp).size > 1024 * 1024; } catch { return false; } })();
  if (!have) {
    // The official release binary, checked against the release's own checksum file.
    const base = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download';
    const sums = (await download(`${base}/SHA2-256SUMS`)).toString('utf8');
    const want = (sums.split('\n').find((l) => l.trim().endsWith(` ${ytName}`)) || '').split(/\s+/)[0];
    if (!want) throw new Error('checksum list');
    const buf = await download(`${base}/${ytName}`);
    if (crypto.createHash('sha256').update(buf).digest('hex') !== want.toLowerCase()) throw new Error('checksum');
    fs.writeFileSync(ytdlp, buf);
    if (!isWin) fs.chmodSync(ytdlp, 0o755);
  }
  saveTools({ ytdlp });
}

async function stepNpm(names) {
  if (names.every(installed)) return;
  const npm = npmCli();
  if (!npm) throw new Error('npm');
  const specs = names.map((n) => `${n}@${PINS[n]}`);
  const code = await runWatched(process.execPath, [npm, 'install', '--prefix', HOME, '--no-audit', '--no-fund', '--omit=dev', '--loglevel=http', ...specs], withNodeOnPath({ ...process.env, ...QUIET }));
  if (code !== 0 || !names.every(installed)) throw new Error('npm install');
}

function stepFfmpeg() {
  const ffmpeg = req('ffmpeg-static');
  const ffprobe = req('@ffprobe-installer/ffprobe').path;
  if (!fs.existsSync(ffmpeg) || !fs.existsSync(ffprobe)) throw new Error('ffmpeg missing');
  saveTools({ ffmpeg, ffprobe });
}

function stepHyperframes() {
  const pj = req.resolve('hyperframes/package.json');
  const hyperframes = path.join(path.dirname(pj), JSON.parse(fs.readFileSync(pj, 'utf8')).bin?.hyperframes || 'dist/cli.js');
  if (!fs.existsSync(hyperframes)) throw new Error('hyperframes missing');
  saveTools({ hyperframes });
}

// HyperFrames needs Node 22.19+: when this Node is older, the kit's own Node runs it.
function nodeForHyperframes() {
  const [a, b] = process.versions.node.split('.').map(Number);
  if (a > 22 || (a === 22 && b >= 19)) return process.execPath;
  const own = path.join(os.homedir(), '.tzevet-hasochnim', 'node', isWin ? 'node.exe' : path.join('bin', 'node'));
  return fs.existsSync(own) ? own : process.execPath;
}

// First a browser already on the computer (sandbox test, 4.12): Chrome, else Edge. Tested with
// both: the same frames as with HyperFrames' own browser. Its own download is the fallback;
// "browserOwned" tells the uninstaller whether the kit downloaded it.
async function stepBrowser() {
  const prev = readTools();
  let browser = systemBrowser();
  if (browser) { saveTools({ browser, browserOwned: false }); return; }
  const t = readTools();
  if (!t.hyperframes) throw new Error('hyperframes first');
  const env = withNodeOnPath({ ...process.env, ...QUIET, HYPERFRAMES_FFMPEG_PATH: t.ffmpeg || '', HYPERFRAMES_FFPROBE_PATH: t.ffprobe || '' }, nodeForHyperframes());
  const pathOf = () => {
    const out = spawnSync(nodeForHyperframes(), [t.hyperframes, 'browser', 'path'], { encoding: 'utf8', env, windowsHide: true, timeout: 60000 });
    const line = String(out.stdout || '').trim().split(/\r?\n/).reverse().find((l) => l.trim() && fs.existsSync(l.trim()));
    return out.status === 0 && line ? line.trim() : null;
  };
  browser = pathOf();
  let owned = Boolean(prev.browserOwned) && prev.browser === browser;
  if (!browser) {
    await runWatched(nodeForHyperframes(), [t.hyperframes, 'browser', 'ensure'], env);
    browser = pathOf();
    owned = Boolean(browser);
  }
  if (!browser) throw new Error('browser');
  saveTools({ browser, browserOwned: owned });
}

const STEPS = [
  ['ytdlp', 'מוריד את yt-dlp', stepYtdlp],
  ['ffmpeg', 'מוריד את FFmpeg', async () => { await stepNpm(NPM_GROUPS[0]); stepFfmpeg(); }],
  ['hyperframes', 'מוריד את HyperFrames', async () => { await stepNpm(NPM_GROUPS[1]); stepHyperframes(); }],
  ['browser', 'מחפש דפדפן לרינדור', stepBrowser],
];

for (const [name, doing, run] of STEPS) {
  if (stalled) { state.failed.push(name); continue; }
  writeState({ step: doing });
  try {
    await run();
    state.done.push(name);
  } catch {
    state.failed.push(name);
  }
  writeState();
}

const ok = present(readTools()).length === KEYS.length;
if (ok) finish('ready', 'video: installed', 0);
if (stalled) {
  finish('stopped', `כלי הווידאו לא הספיקו לרדת, כי ההורדה לא התקדמה ${Math.round(STALL_MS / 60000)} דקות. הערכה עובדת גם בלעדיהם. ${AGAIN}, וההורדה ממשיכה מאיפה שעצרה.`, 1, 'network');
}
finish('failed', `חלק מכלי הווידאו לא הותקנו (${state.failed.join(', ')}). מה שירד נשאר. בודקים שיש אינטרנט, ו${AGAIN}. מה שכבר ירד לא יורד שוב.`, 1, 'failed');
