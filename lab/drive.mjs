// Uploads files with copyparty's own up2k.js in a real Chromium and records what happened to each request.
// node drive.mjs '{"url":..,"dir":..,"user":..,"pw":..,"nthread":6,"max":600,"hook":"file.js","label":".."}'
import { createRequire } from 'module';
import fs from 'fs';
import path from 'path';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright-core');
const o = JSON.parse(process.argv[2]);
const files = fs.readdirSync(o.dir).sort().map(f => path.join(o.dir, f));
const total = files.reduce((a, f) => a + fs.statSync(f).size, 0);
const args = ['--ignore-certificate-errors', '--no-sandbox', ...(o.args || [])];
const b = await chromium.launch({ executablePath: o.chrome || undefined, headless: true, args });
const ctx = await b.newContext({ ignoreHTTPSErrors: true, ...(o.ctx || {}) });
const ls = { ask_up: '0', ...(o.nthread ? { nthread: '' + o.nthread } : {}), ...(o.ls || {}) };
await ctx.addInitScript(({ ls }) => {
	for (const k in ls) localStorage[k] = ls[k];
	// passive: only listens, never sets anything on the request
	const rec = window.__rec = [], send = XMLHttpRequest.prototype.send, srh = XMLHttpRequest.prototype.setRequestHeader;
	XMLHttpRequest.prototype.setRequestHeader = function (k, v) { if (k == 'X-Up2k-Hash') this.__chunk = 1; return srh.apply(this, arguments); };
	XMLHttpRequest.prototype.send = function (body) {
		if (this.__chunk) {
			const r = { sz: body.size, t0: Date.now(), sent: 0, end: 0, how: '', st: 0, tmo: 0 }, x = this;
			rec.push(r);
			x.upload.addEventListener('load', () => { r.sent = Date.now(); });
			x.upload.addEventListener('progress', e => { r.lp = Date.now(); r.ln = e.loaded; });
			for (const ev of ['load', 'timeout', 'error', 'abort'])
				x.addEventListener(ev, () => { if (!r.how) { r.how = ev; r.end = Date.now(); r.st = x.status; r.tmo = x.timeout; } });
		}
		return send.apply(this, arguments);
	};
}, { ls });
if (o.hook) await ctx.addInitScript({ path: o.hook });
const rw = JSON.parse(process.env.REWRITE || '[]');
let rwn = 0;
if (rw.length) await ctx.route(/\/up2k\.js/, async rt => { const r = await rt.fetch(); let t = await r.text(); for (const [a, b] of rw) { rwn += t.split(a).length - 1; t = t.split(a).join(b); } const h = { ...r.headers() }; delete h['content-encoding']; delete h['content-length']; await rt.fulfill({ response: r, headers: h, body: t }); });
const page = await ctx.newPage();
const errs = [];
page.on('pageerror', e => errs.push('' + e));
let bad = 0;
page.on('response', r => { if (r.status() >= 400 && errs.length < 20) { bad++; errs.push(r.status() + ' ' + r.request().method() + ' ' + new URL(r.url()).pathname.slice(0, 60)); } });
for (let i = 0; ; i++) {
	try {
		const r = await ctx.request.post(o.url, { multipart: { act: 'login', uname: o.user, cppwd: o.pw }, headers: { Origin: new URL(o.url).origin }, timeout: 20000 });
		if (r.status() < 400) break;
		if (i > 10) throw new Error('login ' + r.status() + ' ' + (await r.text()).slice(0, 200));
	} catch (ex) { if (i > 10) throw ex; }
	await new Promise(r => setTimeout(r, 2000));
}
await page.goto(o.url + '?u', { waitUntil: 'load', timeout: 60000 });
await page.waitForFunction(() => window.up2k && window.up2k.st && document.querySelector('input[id^=file][type=file]'), null, { timeout: 60000 });
const conf = await page.evaluate(() => ({ u2sz: window.u2sz, u2j: window.u2j, nthread: document.getElementById('nthread').value, proto: performance.getEntriesByType('navigation')[0].nextHopProtocol }));
const t0 = Date.now();
await page.locator('input[id^=file][type=file]').last().setInputFiles(files);
let st, tl = [], lastlog = 0;
while (true) {
	await page.waitForTimeout(250);
	st = await page.evaluate(() => { const s = up2k.st; return { n: s.files.length, done: s.files.filter(f => f.done).length, fin: s.bytes.finished, tot: s.bytes.total, busy: s.is_busy, deaf: !!s.deaf, up: s.busy.upload.length, r: __rec.length, bad: __rec.filter(r => r.how && !(r.how == 'load' && r.st == 200)).length }; });
	const t = (Date.now() - t0) / 1000;
	if (t - lastlog >= (o.every || 15)) { lastlog = t; tl.push([Math.round(t), Math.round(st.fin / 1048576), st.r, st.bad]); }
	if (st.n == files.length && st.done == files.length) break;
	if (t > o.max) break;
}
const secs = (Date.now() - t0) / 1000;
const rec = await page.evaluate(() => __rec);
await b.close();
const ok = rec.filter(r => r.how == 'load' && r.st == 200), fail = rec.filter(r => r.how && !(r.how == 'load' && r.st == 200));
const q = (a, p) => { a = a.slice().sort((x, y) => x - y); return a.length ? a[Math.min(a.length - 1, Math.floor(p * a.length))] : null; };
const lag = ok.filter(r => r.sent).map(r => r.end - r.sent);
const res = {
	label: o.label, rwn, ...conf, files: files.length, totalMiB: Math.round(total / 1048576), complete: st.done == files.length, filesDone: st.done, secs: +secs.toFixed(1),
	mbit: +(st.fin * 8 / 1e6 / secs).toFixed(2), doneMiB: Math.round(st.fin / 1048576), deaf: st.deaf,
	reqs: rec.length, ok: ok.length, failed: fail.length, how: fail.reduce((a, r) => { const k = r.how + (r.st ? r.st : ''); a[k] = (a[k] || 0) + 1; return a; }, {}),
	wastedMiB: Math.round(fail.reduce((a, r) => a + (r.ln || 0), 0) / 1048576), reqMiB: { med: +(q(rec.map(r => r.sz), .5) / 1048576).toFixed(2), max: +(q(rec.map(r => r.sz), 1) / 1048576).toFixed(2) },
	lagMs: { med: q(lag, .5), p95: q(lag, .95), max: q(lag, 1) }, failLagMs: { med: q(fail.filter(r => r.sent).map(r => r.end - r.sent), .5) , max: q(fail.filter(r => r.sent).map(r => r.end - r.sent), 1)}, failBeforeSent: fail.filter(r => !r.sent).length,
	errs: errs.slice(0, 5), tl,
};
console.log('RESULT ' + JSON.stringify(res));
if (o.raw) fs.writeFileSync(o.raw, JSON.stringify(rec));
process.exit(0);
