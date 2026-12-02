// Hydra's own hidden browser: a headless Chrome (or Edge) that chats can use to
// look things up and click around, without touching the user's screen or mouse.
// One browser for all chats, one tab per chat, driven over the DevTools protocol
// with Node's built-in WebSocket (no Playwright, no download). Its profile lives in
// the data folder, so a site signed into once stays signed in.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { createSdkMcpServer, tool } from '@anthropic-ai/claude-agent-sdk';
import { z } from 'zod';
import { DATA_DIR } from './me.mjs';

export const BROWSER_PREFIX = 'mcp__browser__';
const PROFILE = path.join(DATA_DIR, 'browser');
const W = 1024, H = 640;            // page size = screenshot size, so clicks need no scaling
const TAB_IDLE = 30 * 60 * 1000;    // a chat's tab closes after this long unused
const EXES = [
  process.env.HYDRA_BROWSER,
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  'C:/Program Files/Microsoft/Edge/Application/msedge.exe',
].filter(Boolean);

const sleep = ms => new Promise(r => setTimeout(r, ms));
let proc = null, ws = null, starting = null, nextId = 1;
const pending = new Map();          // message id -> { resolve, reject }
const listeners = new Set();        // (msg) => void, for events
const tabs = new Map();             // chat key -> { targetId, sessionId, used }

function launch() {
  const exe = EXES.find(p => fs.existsSync(p));
  if (!exe) throw new Error('No Chrome or Edge found. Set HYDRA_BROWSER to a chrome.exe path.');
  fs.mkdirSync(PROFILE, { recursive: true });
  const portFile = path.join(PROFILE, 'DevToolsActivePort');
  try { fs.unlinkSync(portFile); } catch {}
  proc = spawn(exe, ['--headless=new', '--remote-debugging-port=0', `--user-data-dir=${PROFILE}`,
    `--window-size=${W},${H}`, '--no-first-run', '--no-default-browser-check', '--mute-audio', 'about:blank'],
    { windowsHide: true, stdio: 'ignore' });
  const me = proc;
  me.on('exit', () => { if (proc === me) { proc = null; ws?.close(); ws = null; tabs.clear(); } });
  return portFile;
}

async function connect() {
  if (ws && ws.readyState === 1) return;
  if (starting) return starting;
  starting = (async () => {
    const portFile = launch();
    let lines = null;
    for (let i = 0; i < 100 && !lines; i++) {
      await sleep(100);
      try { const t = fs.readFileSync(portFile, 'utf8').trim().split('\n'); if (t.length >= 2) lines = t; } catch {}
    }
    if (!lines) throw new Error('The hidden browser did not start.');
    const sock = new WebSocket(`ws://127.0.0.1:${lines[0].trim()}${lines[1].trim()}`);
    await new Promise((res, rej) => { sock.onopen = res; sock.onerror = () => rej(new Error('Could not reach the hidden browser.')); });
    sock.onmessage = ev => {
      const m = JSON.parse(ev.data);
      if (m.id && pending.has(m.id)) {
        const p = pending.get(m.id); pending.delete(m.id);
        m.error ? p.reject(new Error(m.error.message)) : p.resolve(m.result);
      } else for (const l of listeners) l(m);
    };
    sock.onclose = () => { if (ws === sock) { ws = null; tabs.clear(); } for (const p of pending.values()) p.reject(new Error('The hidden browser closed.')); pending.clear(); };
    ws = sock;
  })().finally(() => { starting = null; });
  return starting;
}

function send(method, params = {}, sessionId, timeoutMs = 30000) {
  const id = nextId++;
  return new Promise((resolve, reject) => {
    const t = setTimeout(() => { pending.delete(id); reject(new Error(`The hidden browser did not answer (${method}).`)); }, timeoutMs);
    pending.set(id, { resolve: v => { clearTimeout(t); resolve(v); }, reject: e => { clearTimeout(t); reject(e); } });
    ws.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
  });
}

async function tab(key) {
  await connect();
  let t = tabs.get(key);
  if (!t) {
    const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
    t = { targetId, sessionId, used: Date.now() };
    tabs.set(key, t);
    await send('Page.enable', {}, sessionId);
    await send('Emulation.setDeviceMetricsOverride', { width: W, height: H, deviceScaleFactor: 1, mobile: false }, sessionId);
  }
  t.used = Date.now();
  return t;
}

// Close tabs nobody has used for a while, and the browser once no tabs are left.
setInterval(() => {
  for (const [k, t] of tabs) if (Date.now() - t.used > TAB_IDLE) { tabs.delete(k); send('Target.closeTarget', { targetId: t.targetId }).catch(() => {}); }
  if (proc && !tabs.size && !starting) stopBrowser();
}, 60000).unref();

export function stopBrowser() { try { ws?.close(); } catch {} ws = null; try { proc?.kill(); } catch {} proc = null; tabs.clear(); }

async function evaluate(t, expression) {
  const r = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true }, t.sessionId);
  if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text);
  return r.result.value;
}

// Wait for the page to finish loading (up to 15 s), plus a moment for scripts.
async function settle(t, ms = 15000) {
  await sleep(250);
  const end = Date.now() + ms;
  while (Date.now() < end) {
    try { if (await evaluate(t, 'document.readyState') === 'complete') break; } catch {}
    await sleep(250);
  }
  await sleep(400);
}

async function summary(t, chars = 3000) {
  const r = await evaluate(t, `({ title: document.title, url: location.href, text: (document.body?.innerText || '').replace(/\\n{3,}/g, '\\n\\n') })`);
  const more = r.text.length > chars ? `\n…(${r.text.length - chars} more characters: use read with offset ${chars})` : '';
  return `${r.title}\n${r.url}\n\n${r.text.slice(0, chars)}${more}`;
}

// Numbers every visible link, button and box on the page, so clicks can say "number 12".
const ELEMENTS = `(() => {
  const sel = 'a[href],button,input:not([type=hidden]),select,textarea,summary,[role=button],[role=link],[role=tab],[role=menuitem],[role=checkbox],[contenteditable=true],[onclick]';
  const out = []; let n = 0;
  document.querySelectorAll('[data-hydra]').forEach(e => e.removeAttribute('data-hydra'));
  for (const e of document.querySelectorAll(sel)) {
    const r = e.getBoundingClientRect(), s = getComputedStyle(e);
    if (r.width < 2 || r.height < 2 || s.visibility === 'hidden' || s.display === 'none') continue;
    e.setAttribute('data-hydra', ++n);
    const label = (e.innerText || e.value || e.placeholder || e.getAttribute('aria-label') || e.title || e.alt || e.name || '').trim().replace(/\\s+/g, ' ').slice(0, 70);
    const kind = e.tagName === 'A' ? 'link' : e.tagName === 'INPUT' ? 'input:' + (e.type || 'text') : e.tagName.toLowerCase();
    const where = r.bottom < 0 ? ' (above)' : r.top > innerHeight ? ' (below)' : '';
    out.push(n + ' ' + kind + ' "' + label + '"' + where);
    if (n >= 250) break;
  }
  return out.join('\\n');
})()`;

async function point(t, a) {
  if (a.number != null) {
    const r = await evaluate(t, `(() => { const e = document.querySelector('[data-hydra="${Number(a.number)}"]'); if (!e) return null;
      e.scrollIntoView({ block: 'center', inline: 'center' }); const b = e.getBoundingClientRect(); return [b.x + b.width / 2, b.y + b.height / 2]; })()`);
    if (!r) throw new Error(`No element number ${a.number}. Run elements again (numbers change when the page does).`);
    return r;
  }
  if (a.x == null || a.y == null) throw new Error('Give number (from elements) or x and y (from screenshot).');
  return [a.x, a.y];
}

async function click(t, x, y, count = 1) {
  const base = { x, y, button: 'left' };
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y }, t.sessionId);
  for (let i = 1; i <= count; i++) {
    await send('Input.dispatchMouseEvent', { ...base, type: 'mousePressed', clickCount: i }, t.sessionId);
    await send('Input.dispatchMouseEvent', { ...base, type: 'mouseReleased', clickCount: i }, t.sessionId);
  }
}

const KEYS = { enter: ['Enter', 13, '\r'], tab: ['Tab', 9], escape: ['Escape', 27], esc: ['Escape', 27], backspace: ['Backspace', 8],
  delete: ['Delete', 46], up: ['ArrowUp', 38], down: ['ArrowDown', 40], left: ['ArrowLeft', 37], right: ['ArrowRight', 39],
  home: ['Home', 36], end: ['End', 35], pageup: ['PageUp', 33], pagedown: ['PageDown', 34], space: [' ', 32, ' '] };
const MODS = { alt: 1, ctrl: 2, control: 2, meta: 4, shift: 8 };
async function key(t, combo) {
  const parts = combo.toLowerCase().split('+').map(s => s.trim()).filter(Boolean);
  let modifiers = 0, main = null;
  for (const p of parts) if (MODS[p]) modifiers |= MODS[p]; else main = p;
  if (!main) throw new Error('No key given');
  const k = KEYS[main] || (main.length === 1 ? [main, main.toUpperCase().charCodeAt(0), modifiers & 2 ? undefined : main] : null);
  if (!k) throw new Error(`Unknown key "${main}"`);
  const [name, vk, text] = k;
  const code = main.length === 1 && /[a-z]/.test(main) ? 'Key' + main.toUpperCase() : name;
  await send('Input.dispatchKeyEvent', { type: text ? 'keyDown' : 'rawKeyDown', key: name, code, windowsVirtualKeyCode: vk, modifiers, ...(text ? { text } : {}) }, t.sessionId);
  await send('Input.dispatchKeyEvent', { type: 'keyUp', key: name, code, windowsVirtualKeyCode: vk, modifiers }, t.sessionId);
}

async function shot(t) {
  const r = await send('Page.captureScreenshot', { format: 'jpeg', quality: 70 }, t.sessionId);
  return { content: [{ type: 'image', data: r.data, mimeType: 'image/jpeg' }, { type: 'text', text: `Hidden browser page, ${W}x${H}. Click with these x/y, or better by number from elements.` }] };
}

const text = s => ({ content: [{ type: 'text', text: s }] });
const wrap = fn => async a => { try { return await fn(a); } catch (e) { return { content: [{ type: 'text', text: 'Did not work: ' + (e.message || e) }], isError: true }; } };

// A fresh server per chat (one server object cannot serve two conversations); key = whose tab.
export function makeBrowserServer(key) {
  const T = () => tab(key);
  const N = { number: z.number().int().optional().describe('Element number from elements'), x: z.number().optional(), y: z.number().optional() };
  return createSdkMcpServer({
    name: 'browser', version: '1.0.0',
    instructions: "A hidden browser of Hydra's own (headless Chrome). It never shows on the user's screen and never moves their mouse, so use it freely to look things up and click through websites. Prefer text (go, read, elements) over screenshots: they are much cheaper.",
    tools: [
      tool('go', 'Open a web address, or search the web if given words instead of an address. Returns the page title, address and the start of its text.',
        { url: z.string().describe('An address (https://…) or search words') },
        wrap(async a => {
          const t = await T();
          const u = /^[a-z]+:\/\//i.test(a.url) ? a.url : /^[\w-]+(\.[\w-]+)+(\/|$)/.test(a.url) ? 'https://' + a.url : 'https://www.bing.com/search?q=' + encodeURIComponent(a.url);
          await send('Page.navigate', { url: u }, t.sessionId);
          await settle(t);
          return text(await summary(t));
        })),
      tool('read', 'Read the text of the current page (6000 characters at a time).',
        { offset: z.number().int().min(0).optional() },
        wrap(async a => {
          const t = await T(); const o = a.offset || 0;
          const s = await evaluate(t, `(document.body?.innerText || '').replace(/\\n{3,}/g, '\\n\\n')`);
          return text(s.slice(o, o + 6000) + (s.length > o + 6000 ? `\n…(more: offset ${o + 6000})` : '\n(end of page)'));
        }), { annotations: { readOnlyHint: true } }),
      tool('elements', 'List the links, buttons and boxes on the page, numbered. Use the numbers with click and type.', {},
        wrap(async () => { const t = await T(); return text(await evaluate(t, ELEMENTS) || 'Nothing clickable found.'); })),
      tool('click', 'Click an element by its number (from elements), or at x/y in the last screenshot. Returns the page start afterwards.',
        { ...N, double: z.boolean().optional() },
        wrap(async a => {
          const t = await T(); const [x, y] = await point(t, a);
          await click(t, x, y, a.double ? 2 : 1); await settle(t, 8000);
          return text(await summary(t, 1500));
        })),
      tool('type', 'Type text, into an element by number (clicked first) or into whatever has focus. enter=true presses Enter after.',
        { ...N, text: z.string(), clear: z.boolean().optional().describe('Empty the box first'), enter: z.boolean().optional() },
        wrap(async a => {
          const t = await T();
          if (a.number != null || a.x != null) { const [x, y] = await point(t, a); await click(t, x, y); }
          if (a.clear) { await key(t, 'ctrl+a'); await key(t, 'backspace'); }
          await send('Input.insertText', { text: a.text }, t.sessionId);
          if (a.enter) { await key(t, 'enter'); await settle(t, 8000); return text(await summary(t, 1500)); }
          return text('Typed.');
        })),
      tool('key', 'Press a key or shortcut in the page: enter, tab, esc, backspace, up, down, pagedown, ctrl+a…',
        { keys: z.string() }, wrap(async a => { const t = await T(); await key(t, a.keys); await sleep(300); return text('Pressed.'); })),
      tool('scroll', 'Scroll the page.', { direction: z.enum(['up', 'down']), pages: z.number().min(0.1).max(20).optional().describe('Default 1') },
        wrap(async a => { const t = await T(); await evaluate(t, `scrollBy(0, ${(a.direction === 'up' ? -1 : 1) * (a.pages || 1)} * innerHeight * 0.9)`); await sleep(300); return text('Scrolled.'); })),
      tool('back', 'Go back a page.', {}, wrap(async () => { const t = await T(); await evaluate(t, 'history.back()'); await settle(t, 8000); return text(await summary(t, 1500)); })),
      tool('screenshot', 'See the page as a picture (costs much more than read/elements; use it when layout or images matter).', {},
        wrap(async () => shot(await T())), { annotations: { readOnlyHint: true } }),
    ],
  });
}
