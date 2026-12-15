// Offline runtime smoke test via worker_threads. Tests the same guest, bridge,
// packaged scripts and pinned assets as phone_linux_fixture, not WebKit or iOS.
// Run in a disposable networkless Node container with read-only code and assets.
"use strict";
const fs = require("node:fs");
const {resolveObjectURL} = require("node:buffer");
const {Worker} = require("node:worker_threads");
const {execFileSync} = require("node:child_process");
const path = require("node:path");
const vm = require("node:vm");
const os = require("node:os");
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "guest-check-"));
const file = path.join(dir, "test.html");
class Guest {
    constructor(url) {
        this.source = resolveObjectURL(url).text();
    }
    async postMessage(data) {
        const source = await this.source;
        if (this.closed) return;
        const shim = "const {parentPort} = require('node:worker_threads');\n" +
            "globalThis.self=globalThis; globalThis.postMessage=v=>parentPort.postMessage(v);\n" +
            "parentPort.on('message', data=>self.onmessage({data}));\n";
        // The pinned UMD bundle exports V86 through module.exports in Node.
        const worker = new Worker(shim + source + "\nglobalThis.V86=module.exports.V86;", {eval: true});
        this.worker = worker;
        worker.on("message", data => this.onmessage({data}));
        worker.on("error", err => this.onerror({message: err.message, preventDefault(){}}));
        worker.postMessage(data);
    }
    terminate() {
        this.closed = true;
        this.worker?.terminate();
    }
}
(async () => {
    try {
        execFileSync(process.execPath, [path.join(__dirname, "phone_linux_fixture.cjs"), process.argv[2], file]);
        const html = fs.readFileSync(file, "utf8");
        const script = html.slice(html.indexOf("<script>") + 8, html.indexOf("</script>"));
        const window = {};
        vm.runInNewContext(script, {window, document:{body:{}}, setTimeout, clearTimeout, Blob, Worker:Guest, URL, crypto});
        console.log(await window.tests);
    } finally {
        if (fs.existsSync(file)) fs.unlinkSync(file);
        fs.rmdirSync(dir);
    }
})().catch(err => { console.error(err.message); process.exitCode = 1; });
