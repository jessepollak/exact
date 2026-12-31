/** `wakelock` in a page that hides and shows, with a stand-in for the screen's lock. */
import { afterAll, beforeAll, expect, test } from 'bun:test';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { suiteBrowser } from '../../tools/browser/launch.mjs';
import { publishedPage, until } from './support/browser.mjs';

const engine = process.env.EXACT_WINDOW_BROWSER ?? 'chromium';
const source = `routes nav:
  home "/" Home
  detail "/detail" Detail
  sheet "/sheet" modal Sheet
  notfound Missing
component App:
  state on = false
  state second = false
  state shown = true
  state painted = true
  action toggle:
    on = !on
  action also:
    second = !second
  action hide:
    shown = !shown
  action blank:
    painted = !painted
  action open(url: string):
    nav = push(nav, url)
  action close:
    nav = back(nav)
  provide:
    on = on
    second = second
    shown = shown
    painted = painted
    close = close
  view:
    column:
      button "toggle" press=toggle
      button "also" press=also
      button "hide" press=hide
      button "blank" press=blank
      button "detail" press=open("/detail")
      button "sheet" press=open("/sheet")
      button "back" press=close
      main position="relative" height=300 width=400:
        outlet
component Home:
  inject:
    on: bool
    second: bool
    shown: bool
    painted: bool
  view:
    column:
      column display=(shown ? "flex" : "none") visibility=(painted ? "visible" : "hidden"):
        text "Player" wakelock=(on ? "screen" : "none")
      if second:
        text "Second" wakelock="screen"
component Detail:
  view:
    text "Detail page"
component Sheet:
  inject:
    close: action
  view:
    column:
      button "done" press=close
component Missing:
  props:
    url: string
  view:
    text url
`;
let work, browser, site = 0;
beforeAll(async () => {
  work = mkdtempSync(join(tmpdir(), 'wake-lock-'));
  mkdirSync(join(work, 'app'));
  writeFileSync(join(work, 'app/app.contract'), source);
  writeFileSync(join(work, 'app/app.json'), '{"app":{"name":"Wake","id":"org.example.wake"}}');
  browser = await suiteBrowser(engine);
}, 120000);
afterAll(async () => {
  await browser?.close();
  if (work) rmSync(work, { recursive: true, force: true });
});

/** Counts the requests and the locks in force. `gate` holds a request, and `refuse` fails it. */
function screenLock() {
  const state = window.state = { asked: 0, held: 0, visible: 'visible' };
  Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => state.visible });
  window.show = visible => {
    state.visible = visible ? 'visible' : 'hidden';
    // The browser ends every lock of a page that it hides.
    if (!visible) state.lock?.release();
    document.dispatchEvent(new Event('visibilitychange'));
  };
  const wakeLock = {
    async request() {
      state.asked++;
      await window.gate;
      if (window.refuse) throw new DOMException('no', 'NotAllowedError');
      state.held++;
      return state.lock = {
        released: false,
        async release() {
          if (!this.released) state.held--;
          this.released = true;
        },
      };
    },
  };
  Object.defineProperty(Navigator.prototype, 'wakeLock', { configurable: true, get: () => wakeLock });
}

async function open(run, init = screenLock) {
  const page = await publishedPage(join(work, 'app'), join(work, `site${site++}`), browser, { init });
  const errors = [], warnings = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => message.text().startsWith('wakelock') && warnings.push(message.text()));
  const press = name => page.getByRole('button', { name, exact: true }).click();
  // A frame ends the mutation callbacks and the stand-in's promises.
  const read = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => done([window.state.asked, window.state.held]))));
  try {
    await run({ page, press, read, warnings });
    expect(errors).toEqual([]);
  } finally {
    await page.close();
  }
}

test.serial('one lock lasts while any shown element asks for it', () => open(async ({ page, press, read, warnings }) => {
  expect(await read()).toEqual([0, 0]);
  for (const [name, state] of [
    ['toggle', [1, 1]], ['also', [1, 1]], ['toggle', [1, 1]], ['also', [1, 0]],
    ['toggle', [2, 1]], ['hide', [2, 0]], ['hide', [3, 1]], ['blank', [3, 0]], ['blank', [4, 1]],
    // A covered page lets go. A sheet leaves the page under it shown.
    ['detail', [4, 0]], ['back', [5, 1]], ['sheet', [5, 1]], ['done', [5, 1]],
  ]) {
    await press(name);
    expect(await read(), name).toEqual(state);
  }
  await page.evaluate(() => show(false));
  expect(await read()).toEqual([5, 0]);
  await page.evaluate(() => show(true));
  expect(await read()).toEqual([6, 1]);
  expect(warnings).toEqual([]);
}), 60000);

test.serial('a request withdrawn before its answer leaves no lock', () => open(async ({ page, press, read }) => {
  await page.evaluate(() => { window.gate = new Promise(done => window.answer = done); });
  await press('toggle');
  await press('toggle');
  expect(await read()).toEqual([1, 0]);
  await page.evaluate(() => answer());
  expect(await read()).toEqual([1, 0]);
}), 60000);

test.serial('a refused request is reported once and asked again when the page is shown', () => open(async ({ page, press, read, warnings }) => {
  await page.evaluate(() => { window.refuse = true; });
  await press('toggle');
  await press('also');
  expect(await read()).toEqual([1, 0]);
  await until(() => warnings.length > 0, 'the refusal in the console');
  expect(warnings).toHaveLength(1);
  await page.evaluate(() => { window.refuse = false; show(false); show(true); });
  expect(await read()).toEqual([2, 1]);
}), 60000);

test.serial('a request refused after the page was hidden and shown is asked again once', () => open(async ({ page, press, read, warnings }) => {
  for (const [refuse, state] of [[false, [2, 1]], [true, [4, 0]]]) {
    await page.evaluate(() => { window.gate = new Promise((_, fail) => window.fail = fail); });
    await press('toggle');
    await page.evaluate(() => { show(false); show(true); });
    expect(await read()).toEqual([state[0] - 1, 0]);
    // Only the request in progress waits at the gate. `refuse` answers the next one.
    await page.evaluate(refuse => { window.gate = undefined; window.refuse = refuse; fail(new DOMException('no', 'NotAllowedError')); }, refuse);
    expect(await read()).toEqual(state);
    expect(warnings).toHaveLength(refuse ? 1 : 0);
    await press('toggle');
  }
}), 60000);

test.serial('a browser without the lock keeps the page working', () => open(async ({ page, press, warnings }) => {
  await press('toggle');
  await page.getByText('Player').waitFor();
  await until(() => warnings.length > 0, 'the warning in the console');
  expect(warnings).toEqual(['wakelock: this browser cannot keep the screen on.']);
}, () => Object.defineProperty(Navigator.prototype, 'wakeLock', { configurable: true, get: () => undefined })), 60000);
