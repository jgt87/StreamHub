// Rendered check: every row of controls has one height and its text on one line (rules/ui.md "One
// height per bar and per control kind ..."; docs/17 §2). Opens each page in headless Edge or Chrome
// over the DevTools protocol, at each width, twice: a mouse pass, and a touch pass with touch
// emulation on, so `(pointer: coarse)` rules apply (the pass is named with each failure). It groups
// the visible items into rows: same parent element and same box centre line (6px bands). Two rules:
//  - height: the controls of a row (--selector) render at one height. Origin: a PowerShell tool's
//    web UI, 2026-11-13: an <a class="btn"> rendered 34px next to 32px <button>s (no box-sizing),
//    and an edit form put 28px small buttons beside 32px fields; screenshots by eye missed both.
//  - text: the text of a row's items has one vertical centre (within 1px), measured over the
//    element's own text nodes (a Range per node, so icons and padding do not count). The items are
//    the controls plus plain links (`a[href]`) and `[role=tab]` whose parent is a flex or grid
//    container: a link in running text sits in a paragraph's line box and is not a control, so
//    links join only where their parent lays them out as a row (a nav, a tab bar). Links stay out
//    of the height rule, so ordinary text links never fail it. Origin: a site header, 28 Nov 2026,
//    found on a phone: two nav links and a button had `min-height: 44px` under `(pointer: coarse)`
//    only; the links, blockified by the flex row, kept their text at the top of the 44px box while
//    the button centred its label, 4px lower. Heights were equal and no pass emulated touch.
//
//   node scripts/check-control-rows.mjs <url> [<url> ...] [--widths 1440,390] [--port 9558]
//        [--wait 1500] [--selector "<css>"] [--ignore "<css>"] [--browser <path>] [--config <file>]
//   node scripts/check-control-rows.mjs --self-test     proves both rules in both passes
//
// --config design-check.json: its "api" answers the app's data as in every other browser check, and
// a write (POST/PUT/PATCH/DELETE) to a path it does not list is blocked and listed (api-stubs.mjs,
// which sits beside this file). Without it, writes are still blocked. The row check once opened the
// app with no stubs at all while the other checks answered "api" (a test audit, 24 Nov 2026).
//
// Run it against the dev server or the built app on a test port, never the person's live instance.
// Pages that need clicks to reach a state (a dialog, an edit form): copy this file and add the steps
// in `visit()` (open, click, then scan), as the origin project did for its graph, list and dialogs.
// Exit 0 = every row passes both rules in both passes; 1 = a row fails one (named with its pass,
// heights or text centres); 2 = setup (a touch pass where `(pointer: coarse)` does not match is one).
// No dependencies (Node 22+: global WebSocket and fetch). Writes nothing but a temp browser profile.
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { blockedReport, stubs } from './api-stubs.mjs';

const DEFAULT_SELECTOR = 'button, select, input:not([type=checkbox]):not([type=radio]):not([type=range]):not([type=hidden]), a[class*="btn"], a[class*="button"], [role="button"], .field';
// Joins the text rule only, and only with a flex or grid parent (see the header).
const ROW_ITEM_SELECTOR = 'a[href], [role="tab"]';
const PASSES = ['mouse', 'touch'];
const BROWSERS = [
  process.env.CHROME_PATH,
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/usr/bin/google-chrome', '/usr/bin/chromium', '/usr/bin/microsoft-edge',
].filter(Boolean);

// The value flags: each names its option and how to read the value. Any other argument but
// --self-test is a page to check.
const asIs = (v) => v;
const VALUE_ARGS = {
  '--widths': ['widths', (v) => v.split(',').map(Number).filter(Boolean)], '--port': ['port', Number], '--wait': ['wait', Number],
  '--selector': ['selector', asIs], '--ignore': ['ignore', asIs], '--browser': ['browser', asIs], '--config': ['config', asIs],
};

export function parseArgs(argv) {
  const o = { urls: [], widths: [1440, 390], port: 9558, wait: 1500, selector: DEFAULT_SELECTOR, ignore: '', browser: '', selfTest: false, config: '' };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (Object.hasOwn(VALUE_ARGS, a)) { const [key, read] = VALUE_ARGS[a]; o[key] = read(argv[++i]); }
    else if (a === '--self-test') o.selfTest = true;
    else o.urls.push(a);
  }
  return o;
}

// Runs in the page: { coarse, bad }, where bad lists the rows that fail the height or the text rule.
// A text centre is the middle of the union of the rects of the element's own visible text nodes;
// text in an svg or in a box of 1px or less (visually hidden labels) is left out.
const scanSource = (selector, ignore) => `(() => {
  const ignore = ${JSON.stringify(ignore)};
  const shown = (e) => {
    if ((ignore && e.matches(ignore)) || e.closest('svg') || !e.parentElement) return false;
    const r = e.getBoundingClientRect();
    const s = getComputedStyle(e);
    return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'contents';
  };
  const rowParent = (e) => /^(inline-)?(flex|grid)$/.test(getComputedStyle(e.parentElement).display);
  const controls = new Set([...document.querySelectorAll(${JSON.stringify(selector)})].filter(shown));
  const items = [...document.querySelectorAll(${JSON.stringify(ROW_ITEM_SELECTOR)})].filter((e) => !controls.has(e) && shown(e) && rowParent(e));
  const range = document.createRange();
  const textCentre = (e) => {
    if (e.matches('input, select, textarea')) return null;
    let top = Infinity, bottom = -Infinity;
    const w = document.createTreeWalker(e, NodeFilter.SHOW_TEXT);
    for (let n = w.nextNode(); n; n = w.nextNode()) {
      const box = n.parentElement.getBoundingClientRect();
      if (!n.textContent.trim() || n.parentElement.closest('svg') || box.width <= 1 || box.height <= 1) continue;
      range.selectNodeContents(n);
      for (const r of range.getClientRects()) if (r.width > 0 && r.height > 0) { top = Math.min(top, r.top); bottom = Math.max(bottom, r.bottom); }
    }
    return top === Infinity ? null : Math.round((top + bottom) * 5) / 10;
  };
  const rows = new Map();
  let parents = 0;
  const byPlace = (a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1);
  for (const e of [...controls, ...items].sort(byPlace)) {
    const r = e.getBoundingClientRect();
    const p = e.parentElement;
    if (!p.__rowId) p.__rowId = (p.className && typeof p.className === 'string' ? p.className.trim().split(/\\s+/)[0] : p.tagName.toLowerCase()) + '#' + (++parents);
    const key = p.__rowId + '|' + Math.round((r.top + r.height / 2) / 6);
    if (!rows.has(key)) rows.set(key, []);
    const name = (e.getAttribute('aria-label') || e.textContent.trim() || e.getAttribute('placeholder') || e.tagName).replace(/\\s+/g, ' ').slice(0, 20);
    rows.get(key).push({ name, control: controls.has(e), h: Math.round(r.height * 10) / 10, t: textCentre(e) });
  }
  const bad = [];
  for (const [key, list] of rows) {
    const row = key.split('|')[0].replace(/#\\d+$/, '');
    const sized = list.filter((x) => x.control);
    if (sized.length > 1 && new Set(sized.map((x) => x.h)).size > 1) bad.push(row + ': ' + sized.map((x) => x.name + '=' + x.h + 'px').join(', '));
    const texts = list.filter((x) => x.t !== null);
    const off = texts.length > 1 ? Math.max(...texts.map((x) => x.t)) - Math.min(...texts.map((x) => x.t)) : 0;
    if (off > 1) bad.push(row + ': text centres ' + texts.map((x) => x.name + '=' + x.t + 'px').join(', ') + ' (' + Math.round(off * 10) / 10 + 'px apart)');
  }
  return JSON.stringify({ coarse: matchMedia('(pointer: coarse)').matches, bad });
})()`;

// "bad"/"ok": the height rule (a link button without box-sizing). "nav-broken"/"nav-fixed": the text
// rule, the site header of 28 Nov 2026: two links and a button, 44px only under a coarse pointer; the
// broken links keep their text at the top, the fixed ones centre it. Same heights in every pass.
const SELF_TEST_PAGE = 'data:text/html,' + encodeURIComponent(`<!doctype html><style>
  .btn { display: inline-flex; height: 32px; padding: 0 12px; border: 1px solid #888; align-items: center; font: 13px sans-serif; }
  .ok .btn { box-sizing: border-box; }
  nav { display: flex; align-items: center; gap: 12px; }
  nav a, nav button { font: 14px/20px sans-serif; color: inherit; text-decoration: none; }
  nav button { display: inline-flex; align-items: center; border: 0; padding: 0 8px; background: none; }
  .nav-fixed a { display: inline-flex; align-items: center; }
  @media (pointer: coarse) { nav a, nav button { min-height: 44px; } }
</style>
<div class="bad"><button class="btn">Button</button><a class="btn" href="#">Link button</a></div>
<div class="ok"><button class="btn">Button</button><a class="btn" href="#">Link button</a></div>
<nav class="nav-broken"><a href="#">Home</a><a href="#">Pricing</a><button>Sign in</button></nav>
<nav class="nav-fixed"><a href="#">Home</a><a href="#">Pricing</a><button>Sign in</button></nav>
<p>Running text with <a href="#">a link</a> and <a href="#">another</a> is not a row.</p>`);

// Closes the browser through its debug connection. The process spawn() starts is only the launcher:
// Edge starts the real browser and the launcher exits, so proc.kill() reached nothing and every run
// left the browser and its helpers running (12 processes after one self-test on Windows, 15 Nov 2026).
async function closeBrowser(ws, wait) {
  if (!ws || ws.readyState !== WebSocket.OPEN) return;
  const closed = new Promise((r) => ws.addEventListener('close', r));
  try { ws.send(JSON.stringify({ id: 1e9, method: 'Browser.close' })); } catch { return; }
  await Promise.race([closed, wait(3000)]);
}

// Deletes the temp profile, retrying for up to 20 s while the closing browser releases its files;
// after 1 s it stops any process still running with this profile (Windows). One try left a profile
// of up to 17 MB behind on most runs (19 Nov 2026: 304 folders, 1.5 GB in TEMP). 5 s was still too
// short: on Windows the folder refused deletion (EPERM) for about 8 s in 2 of 6 runs with no process
// holding it, then went (11 Dec 2026: 53 folders, 821 MB in TEMP). It returns once the folder is
// gone, so a normal run does not wait. Says so when it stays.
async function removeProfile(profile, wait) {
  for (let k = 0; k < 80; k++) {
    if (k === 4 && process.platform === 'win32') {
      const p = profile.replace(/'/g, "''");
      spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
        `Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -and $_.CommandLine.Contains('${p}') } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }`], { stdio: 'ignore' });
    }
    try { rmSync(profile, { recursive: true, force: true }); } catch { /* still in use */ }
    if (!existsSync(profile)) return;
    await wait(250);
  }
  console.error(`Could not delete the temp browser profile ${profile}; delete it by hand.`);
}

/** A DevTools client: send(method, params, sessionId) resolves with the result; a paused request is
 *  answered from "api" or blocked as a write (api-stubs.mjs). */
function devtools(ws, stub) {
  let id = 0;
  const pending = new Map();
  const send = (method, params = {}, sessionId) => new Promise((resolve, reject) => { const i = ++id; pending.set(i, { resolve, reject }); ws.send(JSON.stringify({ id: i, method, params, sessionId })); });
  ws.addEventListener('message', (e) => {
    const m = JSON.parse(e.data);
    if (m.method === 'Fetch.requestPaused') { stub.paused(send, m); return; }
    if (!m.id || !pending.has(m.id)) return;
    const p = pending.get(m.id); pending.delete(m.id);
    if (m.error) p.reject(new Error(m.error.message)); else p.resolve(m.result);
  });
  return send;
}

/** The config's "api" (--config), or none. */
const configApi = (o) => (o.config ? JSON.parse(readFileSync(o.config, 'utf8')).api ?? null : null);

/** The browser to run: --browser, else the first one installed. Exits 2 (setup) when there is none. */
function findBrowser(o) {
  const exe = o.browser || BROWSERS.find((p) => existsSync(p));
  if (!exe) { console.error('No Edge or Chrome found: pass --browser <path> or set CHROME_PATH.'); process.exit(2); }
  if (!existsSync(exe)) { console.error(`No browser at ${exe}: pass --browser <path> or set CHROME_PATH.`); process.exit(2); }
  return exe;
}

/** Waits up to 15 s for the browser's debug port, then opens its socket. */
export async function connect(port, wait) {
  let info;
  for (let i = 0; i < 60 && !info; i++) { try { info = await (await fetch(`http://127.0.0.1:${port}/json/version`)).json(); } catch { await wait(250); } }
  if (!info) throw new Error(`the browser did not open its debug port ${port}`);
  const ws = new WebSocket(info.webSocketDebuggerUrl);
  await new Promise((res, rej) => { ws.addEventListener('open', res); ws.addEventListener('error', rej); });
  return ws;
}

async function withBrowser(o, fn) {
  const stub = stubs(configApi(o));
  const exe = findBrowser(o);
  const profile = mkdtempSync(join(tmpdir(), 'control-rows-'));
  const proc = spawn(exe, ['--headless=new', `--remote-debugging-port=${o.port}`, `--user-data-dir=${profile}`, '--no-first-run', '--no-default-browser-check', 'about:blank'], { stdio: 'ignore' });
  // A browser that cannot start is reported, never thrown at the process: an unhandled 'error' on a
  // child kills the caller (L-WIN). The connection wait below then fails with its own message.
  proc.on('error', (e) => console.error('could not start the browser: ' + e.message));
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  let ws = null;
  try {
    ws = await connect(o.port, wait);
    const send = devtools(ws, stub);
    const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
    const page = { send: (m, p) => send(m, p, sessionId), wait };
    await stub.enable(page.send);
    return await fn(page);
  } finally {
    if (stub.blocked.length) console.log(blockedReport(stub.blocked));
    await closeBrowser(ws, wait);
    proc.kill();
    await wait(300);
    await removeProfile(profile, wait);
  }
}

// The page is measured once it has loaded, then after the settle time: a fixed wait alone measured
// an unloaded page on a busy CI runner, and the self-test found no rows (24 Nov 2026).
// The old document is marked before navigating, so its own "complete" is not taken for the new one's.
async function loaded(page, ms = 10_000) {
  for (let t = 0; t < ms; t += 100) {
    const r = await page.send('Runtime.evaluate', { expression: '!window.__leaving && document.readyState', returnByValue: true }).catch(() => null);
    if (r?.result?.value === 'complete') return;
    await page.wait(100);
  }
}

// The touch pass turns on touch emulation before the page loads, so `(pointer: coarse)` and
// `(hover: none)` match from the first style; the mouse pass turns it off again.
async function setPointer(page, pass) {
  const touch = pass === 'touch';
  await page.send('Emulation.setTouchEmulationEnabled', touch ? { enabled: true, maxTouchPoints: 5 } : { enabled: false });
  await page.send('Emulation.setEmitTouchEventsForMouse', { enabled: touch, configuration: 'mobile' });
}

/** Scans one page at one width in one pass: { coarse, bad } (see scanSource). */
async function visit(page, url, width, o, pass = 'mouse') {
  await page.send('Emulation.setDeviceMetricsOverride', { width, height: 900, deviceScaleFactor: 1, mobile: width < 600 });
  await setPointer(page, pass);
  await page.send('Page.enable');
  await page.send('Runtime.evaluate', { expression: 'window.__leaving = true' });
  await page.send('Page.navigate', { url });
  await loaded(page);
  await page.wait(o.wait);
  const r = await page.send('Runtime.evaluate', { expression: scanSource(o.selector, o.ignore), returnByValue: true });
  if (r.exceptionDetails) throw new Error(`the scan failed on ${url}: ${r.exceptionDetails.text}`);
  const out = JSON.parse(r.result.value);
  // A touch pass where coarse-pointer rules do not apply would pass every fault it is there to find.
  if (out.coarse !== (pass === 'touch')) throw new Error(`the ${pass} pass on ${url} read (pointer: coarse) as ${out.coarse}`);
  return out;
}

/** The self-test's verdict on one pass: "bad" fails the height rule in both passes, "nav-broken"
 *  fails the text rule in the touch pass only, nothing else fails. */
export function selfTestVerdict(pass, bad) {
  const want = ['bad: ', ...(pass === 'touch' ? ['nav-broken: text centres '] : [])];
  const ok = bad.length === want.length && want.every((w) => bad.some((b) => b.startsWith(w)));
  const row = (name, rule) => { const hit = bad.find((b) => b.startsWith(`${name}: ${rule}`)); return `  ${pass}  ${name}: ${hit ? `fail (${hit.slice(name.length + 2)})` : 'pass'}`; };
  return { ok, lines: [row('bad', ''), row('ok', ''), row('nav-broken', 'text'), row('nav-fixed', 'text')] };
}

async function selfTest(o) {
  const results = await withBrowser(o, async (page) => {
    const out = [];
    for (const pass of PASSES) out.push({ pass, ...(await visit(page, SELF_TEST_PAGE, 390, { ...o, wait: 300 }, pass)) });
    return out;
  });
  let ok = true;
  for (const { pass, coarse, bad } of results) {
    const v = selfTestVerdict(pass, bad);
    ok &&= v.ok;
    console.log(`${pass} pass @390px, (pointer: coarse) ${coarse}:\n${v.lines.join('\n')}`);
  }
  console.log(ok ? 'OK: the height rule caught "bad" in both passes; the text rule caught "nav-broken" in the touch pass only and passed "nav-fixed" in both.'
    : 'FAIL: the scan did not give the expected rows (above).');
  process.exit(ok ? 0 : 1);
}

/** Every visit a scan makes, in order: each page, at each width, in each pass. */
export const scanPlan = (o) => o.urls.flatMap((url) => o.widths.flatMap((width) => PASSES.map((pass) => ({ url, width, pass }))));

async function main() {
  const o = parseArgs(process.argv.slice(2));
  if (o.selfTest) return selfTest(o);
  if (!o.urls.length) { console.error('Give at least one page URL (or --self-test).'); process.exit(2); }
  const failures = await withBrowser(o, async (page) => {
    const out = [];
    for (const { url, width, pass } of scanPlan(o)) {
      const { bad } = await visit(page, url, width, o, pass);
      out.push(...bad.map((row) => `${url} @${width}px ${pass}  ${row}`));
    }
    return out;
  });
  if (failures.length) { console.log('Rows whose controls differ in height, or whose text is not on one line:\n' + failures.join('\n')); process.exit(1); }
  console.log(`OK: every row of controls has one height and its text on one line (${o.urls.length} page(s); ${o.widths.join(' and ')} px; mouse and touch).`);
  process.exit(0); // the browser's debug socket would keep the process alive after a pass
}

// Runs only as a program: the test imports parseArgs.
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((e) => { console.error(`check-control-rows: ${e.message}`); process.exit(2); });
}
