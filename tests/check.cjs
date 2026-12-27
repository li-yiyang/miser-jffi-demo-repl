// From the repl repo root: node tests/check.cjs [chrome|safari]
// Serves the built site on loopback. Set XTERM_MODULES to a node_modules
// directory with @xterm/xterm and @xterm/addon-fit for offline runs.
const {createServer} = require('node:http');
const {spawn} = require('node:child_process');
const {readFile} = require('node:fs/promises');
const assert = require('node:assert/strict');
const safari = process.argv[2] === 'safari';
let safariTest, report;
let requests = 0;
const server = createServer(async (req, res) => {
    try {
        if (req.url === '/report' && safari) {
            let body = '';
            for await (const chunk of req) body += chunk;
            report(JSON.parse(body));
            return res.end();
        }
        const file = req.url === '/' ? '/index.html' : req.url;
        if (file === '/favicon.ico') return res.writeHead(204).end();
        if (!/^\/[@\w./-]+$/.test(file) || file.includes('..')) throw Error();
        if (file === '/miser/ed.tape') requests++;
        const root = file.startsWith('/@xterm/') ? process.env.XTERM_MODULES : 'build/www';
        let data = await readFile(root + file);
        if (file === '/index.html') {
            data = data.toString().replace('term.loadAddon', 'window.testTerm = term; term.loadAddon');
            if (safari) data += `<script>window.onload = () => {
                const send = result => fetch('/report', {method:'POST', body:JSON.stringify(result)});
                (${safariTest})().then(times => send({times, ua:navigator.userAgent}),
                    error => send({error:String(error)}));
            }</script>`;
            if (process.env.XTERM_MODULES)
                data = data.replaceAll(/https:\/\/cdn.jsdelivr.net\/npm\/(@xterm\/[\w-]+)@[\d.]+/g, '/$1');
        }
        const types = {html: 'text/html', css: 'text/css', js: 'text/javascript', wasm: 'application/wasm'};
        res.setHeader('Content-Type', types[file.split('.').pop()] || 'application/octet-stream');
        res.end(data);
    } catch { res.writeHead(404).end(); }
});

async function check(run) {
    const script = async () => {
        const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
        const term = window.testTerm;
        const text = () => {
            const b = term.buffer.active;
            return Array.from({length: term.rows}, (_, i) =>
                b.getLine(b.viewportY + i)?.translateToString(true) ?? '').join('\n').trimEnd();
        };
        const times = {};
        async function wait(pattern, name, start = 0) {
            const timeout = performance.now() + 30000;
            while (!pattern.test(text())) {
                if (performance.now() > timeout || /; Input error:|; Editor error:/.test(text()))
                    throw Error(`Expected ${pattern}: ${text()}`);
                await sleep(10);
            }
            if (name) times[name] = Math.round(performance.now() - start);
        }
        async function send(input, pattern, name) {
            const start = performance.now();
            term.input(input, true);
            if (pattern) await wait(pattern, name, start);
        }

        await wait(/CL-USER> *$/, 'startup');
        // Exercise the xterm.js resize event before loading the editor.
        const {cols, rows} = term;
        term.resize(cols - 1, rows);
        term.resize(cols, rows);
        if (performance.getEntriesByType('resource').some(r => r.name.endsWith('/ed.tape')))
            throw Error('ED loaded before first use');

        // Minimal default readline: printable input, backspace, Enter.
        await send('(+ 1 3\x7f2)\r', /CL-USER> \(\+ 1 2\)\n3\nCL-USER> *$/);
        // Arrow/history sequences are ignored: the line is just "7".
        await send('\x1b[A7\r', /CL-USER> 7\n7\nCL-USER> *$/);

        await send('(ed)\r', /Climacs  L1 C0  <unnamed> \(Fundamental\)/, 'firstED');
        if (term.buffer.active.type !== 'alternate') throw Error('ED not on alternate screen');
        if (term.modes.mouseTrackingMode === 'none') throw Error('ED mouse tracking off');
        if (!term.options.macOptionIsMeta) throw Error('Option is not Meta in ED');

        await send('abc', /abc/);
        await wait(/L1 C3/, 'edit');
        await send('\x1b[D', /L1 C2/);
        await send('X', /abXc/);
        await send('\x1b[3~', /abX/);
        await send('\x01', /L1 C0/);
        await send('\x05', /L1 C3/);

        // C-x C-c quits only the frontend; buffers survive for the next ED.
        await send('\x18\x03', /CL-USER> *$/);
        if (term.buffer.active.type !== 'normal') throw Error('Did not leave alternate screen');
        if (term.modes.mouseTrackingMode !== 'none') throw Error('Mouse tracking still on');
        if (term.options.macOptionIsMeta) throw Error('Option still mapped in REPL');

        // (ed) resumes the persistent session and point.
        await send('(ed)\r', /Climacs  L1 C3  <unnamed>/, 'reenterED');
        await wait(/abX/);
        await send('\x18\x03', /CL-USER> *$/);

        // File targets keep their existing behavior; (ed nil) only resumes.
        await send('(ed "notes.lisp")\r', /Climacs  L1 C0  notes\.lisp/, 'nextED');
        await send('Z', /L1 C1/);
        await send('\x18\x03', /CL-USER> *$/);
        await send('(ed nil)\r', /Climacs  L1 C1  notes\.lisp/, 'resumeNil');
        await wait(/Z/);
        await send('\x18\x03', /CL-USER> *$/);

        // A symbol target opens its Miser DEFINITION-SOURCE file and position.
        await send("(ed 'car)\r", /L15 C0  lists\.lisp/, 'symbolTarget');
        await wait(/\(defun car/);
        await send('\x18\x03', /CL-USER> *$/);
        return times;
    };
    console.log(await run(script), 'ms; ed.tape fetches:', requests);
    assert.equal(requests, 1);
}

async function main() {
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    const url = `http://127.0.0.1:${server.address().port}/`;
    if (!safari) {
        let chromium;
        try { ({chromium} = require('playwright')); }
        catch { ({chromium} = require('playwright-core')); }
        const browser = await chromium.launch({executablePath: process.env.CHROME || chromium.executablePath()});
        try {
            console.log('Chrome', browser.version());
            const page = await browser.newPage();
            page.on('pageerror', error => { throw error; });
            page.on('console', msg => { if (msg.type() === 'error' && !/404/.test(msg.text())) console.error(msg.text()); });
            await page.goto(url);
            await check(fn => page.evaluate(fn));
        } finally { await browser.close(); }
        return;
    }
    // Run in real Safari without requiring Remote Automation.
    await check(async fn => {
        safariTest = fn;
        const result = new Promise((resolve, reject) => {
            report = resolve;
            setTimeout(() => reject(Error('No report from Safari')), 90000).unref();
        });
        spawn('open', ['-a', 'Safari', url], {stdio: 'inherit'});
        const {times, ua, error} = await result;
        if (error) throw Error(error);
        console.log(ua);
        return times;
    });
}
main().catch(e => { console.error(e); process.exitCode = 1; }).finally(() => server.close());
