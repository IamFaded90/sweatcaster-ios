import Foundation
import WebKit

enum PhoneLinux {
    // Executed inside a dedicated Worker. Terminating that Worker also stops the guest CPU.
    static let worker = #"""
    self.onmessage = async ({data: {files, code, input, sources}}) => {
      let outputTimer, polling = false, phase = 'boot';
      const fail = message => { phase = 'done'; clearInterval(outputTimer); postMessage({ok:false, error:String(message).slice(0,300)}); };
      try {
        const bytes = name => Uint8Array.from(atob(files[name]), c => c.charCodeAt(0)).buffer;
        const machine = new V86({
          bios: {buffer:bytes('bios')}, vga_bios: {buffer:bytes('vga')}, bzimage: {buffer:bytes('kernel')},
          wasm_fn: async imports => (await WebAssembly.instantiate(bytes('wasm'), imports)).instance.exports,
          filesystem:{}, memory_size:64 * 1024 * 1024, autostart:false,
          cmdline:'tsc=reliable mitigations=off random.trust_cpu=on',
          disable_keyboard:true, disable_mouse:true, disable_speaker:true
        });
        const encoder = new TextEncoder();
        const decoder = new TextDecoder('utf-8', {fatal:true});
        let tail = '', boot = '', lastOutput = '';
        const screen = (phase, text, error = '') => postMessage({screen:{phase,text:text.slice(-16000),error:error.slice(-1024)}});
        // Read actual guest output while the script runs. No synthetic typing
        // or progress percentage; a quiet command can leave the screen quiet.
        const snapshot = async () => {
          if (polling || phase !== 'run') return;
          polling = true;
          try {
            const out = await machine.read_file('/out');
            const err = await machine.read_file('/err');
            if (phase !== 'run') return;
            const text = new TextDecoder().decode(out.subarray(0,80000));
            const error = new TextDecoder().decode(err.subarray(0,1024));
            const changed = text + '\u0000' + error;
            if (changed !== lastOutput) { lastOutput = changed; screen('running', text, error); }
          } catch (_) { /* Files may not have been opened by the guest yet. */ }
          finally { polling = false; }
        };
        machine.add_listener('emulator-ready', () => machine.run());
        machine.add_listener('serial0-output-byte', async byte => {
          tail = (tail + String.fromCharCode(byte)).slice(-120);
          if (phase === 'boot') {
            boot = (boot + String.fromCharCode(byte)).slice(-16000);
            if (byte === 10) screen('starting', boot);
          }
          try {
            if (phase === 'boot' && tail.endsWith('~% ')) {
              phase = 'run';
              postMessage({started:true});
              await machine.create_file('/task.sh', encoder.encode(code));
              await machine.create_file('/input.txt', encoder.encode(input));
              for (let i = 0; i < sources.length; i++) {
                await machine.create_file('/file-' + (i + 1) + '.txt', encoder.encode(sources[i].text));
              }
              const index = sources.map((source, i) => ({path:'file-' + (i + 1) + '.txt', name:source.name}));
              await machine.create_file('/files.json', encoder.encode(JSON.stringify(index)));
              await machine.create_file('/out', new Uint8Array());
              await machine.create_file('/err', new Uint8Array());
              screen('running', '');
              outputTimer = setInterval(snapshot, 200);
              // All user-controlled text is written as file contents, independent of the terminal command.
              machine.serial0_send("cd /mnt; (ulimit -f 192; /bin/sh task.sh <input.txt >out 2>err); rc=$?; echo $rc >status; echo FADED-DONE-$((6*7))\n");
            } else if (phase === 'run' && tail.endsWith('\nFADED-DONE-42\r\n')) {
              phase = 'done';
              clearInterval(outputTimer);
              const read = async name => decoder.decode(await machine.read_file('/' + name));
              const status = (await read('status')).trim();
              if (status !== '0') { fail('Linux afsluttede med kode ' + status + '. ' + (await read('err')).trim()); return; }
              const output = await machine.read_file('/out');
              if (output.byteLength > 80000) { fail('Resultatet er større end 80 KB.'); return; }
              const text = output.length ? decoder.decode(output) : 'Kommandoen blev udført uden tekstoutput.';
              screen('completed', text);
              postMessage({ok:true, text});
            }
          } catch (error) { fail(error.message || error); }
        });
      } catch (error) { fail(error.message || error); }
    };
    """#
    static let bridge = #"""
    return await new Promise(resolve => {
      if (window.cancelLinux) window.cancelLinux();
      let worker, address, timer, settled = false;
      const emit = screen => {
        if (settled) return;
        const frame = {id:runID, ...screen};
        window.webkit?.messageHandlers?.computerScreen?.postMessage(frame);
        window.onLinuxScreen?.(frame);
      };
      const finish = value => {
        if (settled) return;
        if (!value.ok) emit({phase:value.error === 'cancelled' ? 'stopped' : 'failed', error:value.error});
        settled = true;
        clearTimeout(timer);
        if (worker) worker.terminate();
        if (address) URL.revokeObjectURL(address);
        window.cancelLinux = null;
        resolve(value);
      };
      window.cancelLinux = () => finish({ok:false,error:'cancelled'});
      const limit = ms => {
        clearTimeout(timer);
        timer = setTimeout(() => finish({ok:false,error:'timeout'}), ms);
      };
      try {
        address = URL.createObjectURL(new Blob([assets.library, '\n', guest], {type:'text/javascript'}));
        const {library, ...files} = assets;
        worker = new Worker(address);
        worker.onerror = event => { event.preventDefault(); finish({ok:false,error:event.message || 'Linux kunne ikke starte.'}); };
        worker.onmessage = event => {
          if (event.data.screen) emit(event.data.screen);
          else if (event.data.started) limit(25000);
          else finish(event.data);
        };
        limit(90000);
        worker.postMessage({files,code,input,sources});
      } catch (error) { finish({ok:false,error:String(error.message || error)}); }
    });
    """#
}

extension LocalCodeRunner {
    func executeLinux(_ recipe: LocalCode.Recipe, input: String, files: [AgentWorkspace.CodeFile]) async throws -> String {
        guard ready, recipe.code.utf8.count <= 8_000, files.count <= 5,
              files.reduce(input.utf8.count, { $0 + $1.text.utf8.count }) <= 160_000 else { throw LocalCode.Failure.invalid }
        let runID = beginScreen(title: recipe.name, code: recipe.code, phase: .starting)
        let session = UUID()
        do {
            let assets = try await PhoneLinuxAssets.shared.payload(for: session)
            try Task.checkCancellation()
            let result = try await withTaskCancellationHandler {
                let value = try await web.callAsyncJavaScript(PhoneLinux.bridge,
                    arguments: ["assets": assets, "code": recipe.code, "input": input, "guest": PhoneLinux.worker,
                                "sources": files.map { ["name": $0.name, "text": $0.text] }, "runID": runID], in: nil, contentWorld: .page)
                try Task.checkCancellation()
                guard let outcome = value as? [String: Any], let ok = outcome["ok"] as? Bool else { throw LocalCode.Failure.invalid }
                guard ok else {
                    let message = outcome["error"] as? String ?? "Ukendt fejl"
                    if message == "timeout" { throw LocalCode.Failure.timeout }
                    if message == "cancelled" { throw LocalCode.Failure.stopped }
                    throw LocalCode.Failure.execution(message)
                }
                guard let text = outcome["text"] as? String, text.utf8.count <= 80_000 else { throw LocalCode.Failure.invalid }
                return text
            } onCancel: { Task { @MainActor in if self.screen.id == runID { self.stop() } } }
            await PhoneLinuxAssets.shared.release(session)
            try Task.checkCancellation()
            finishScreen(id: runID, result: result)
            return result
        } catch {
            await PhoneLinuxAssets.shared.release(session)
            finishScreen(id: runID, error: error)
            throw error
        }
    }
}
