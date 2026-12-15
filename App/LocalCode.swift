import Foundation

/// Ephemeral screen contents. Never saved to shared model memory or another
/// agent's files. Only snapshots belonging to the current run are accepted.
struct AgentComputerScreen: Equatable {
    enum Phase: String {
        case ready, drafting, starting, running, checking, completed, failed, stopped
        var title: String {
            switch self {
            case .ready: "Klar"
            case .drafting: "Skriver"
            case .starting: "Starter Linux"
            case .running: "Arbejder"
            case .checking: "Kontrollerer resultatet"
            case .completed: "Færdig"
            case .failed: "Kræver et nyt forsøg"
            case .stopped: "Stoppet"
            }
        }
        var active: Bool { [.drafting, .starting, .running, .checking].contains(self) }
        var symbol: String {
            switch self {
            case .ready: "terminal"
            case .failed: "exclamationmark.circle"
            case .stopped: "pause.circle"
            case .completed: "checkmark.circle"
            default: "circle.dotted"
            }
        }
    }
    var id = UUID().uuidString
    var title = "Lokal computer"
    var phase = Phase.ready
    var code = ""
    var text = ""
    var error = ""

    mutating func receive(_ frame: [String: Any]) {
        guard phase.active, frame["id"] as? String == id,
              let raw = frame["phase"] as? String, let phase = Phase(rawValue: raw) else { return }
        self.phase = phase
        if let text = frame["text"] as? String { self.text = Self.visibleText(text) }
        if let error = frame["error"] as? String { self.error = Self.visibleText(String(error.prefix(1_024))) }
    }

    static func visibleText(_ text: String) -> String {
        // Guest boot output can contain terminal colour/cursor sequences.
        let tail = String(text.suffix(16_000))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\x1B\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
        return String(String.UnicodeScalarView(tail.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }))
    }
}

enum LocalCode {
    // Load these exactly like a draft: the user chooses the input, reviews
    // the script, and must explicitly run it in the offline guest.
    static let linuxPresets: [Recipe] = [
        .init(name: "Tæl gentagelser", code: "sort input.txt | uniq -c"),
        .init(name: "Fjern dubletter i rækkefølge", code: "awk 'NF && !seen[$0]++' input.txt"),
        .init(name: "Find dubletter", code: "sort input.txt | uniq -d | awk '{print; found=1} END {if(!found) print \"Ingen dubletter\"}'"),
        .init(name: "Tæl linjer og ord", code: "awk '{words+=NF} END {print \"Linjer\", NR; print \"Ord\", words+0}' input.txt")
    ]
    struct Recipe: Codable, Equatable {
        let name, code: String
        static func decode(_ raw: String) throws -> Self {
            guard raw.utf8.count <= 12_000, let data = raw.data(using: .utf8), let recipe = try? JSONDecoder().decode(Self.self, from: data),
                  !recipe.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, recipe.name.count <= 100,
                  !recipe.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, recipe.code.utf8.count <= 8_000 else { throw Failure.invalid }
            return recipe
        }
    }
    struct Output: Decodable { let ok: Bool; let text: String?; let error: String? }
    enum Failure: LocalizedError {
        case invalid, timeout, stopped, execution(String)
        var errorDescription: String? { switch self {
        case .invalid: "Koden eller resultatet kunne ikke bruges. Højst 8 KB kode og 80 KB resultat."
        case .timeout: "Scriptet tog for lang tid og blev stoppet. Forkort beregningen, og prøv igen."
        case .stopped: "Scriptet blev stoppet."
        case .execution(let message): "Scriptet fejlede: " + String(message.prefix(300))
        } }
    }
    static func output(_ raw: String) throws -> String {
        guard raw.utf8.count <= 100_000, let data = raw.data(using: .utf8), let value = try? JSONDecoder().decode(Output.self, from: data) else { throw Failure.invalid }
        if !value.ok {
            if value.error == "timeout" { throw Failure.timeout }; if value.error == "cancelled" { throw Failure.stopped }
            throw Failure.execution(value.error ?? "Ukendt fejl")
        }
        guard let text = value.text, !text.isEmpty, text.utf8.count <= 80_000 else { throw Failure.invalid }; return text
    }
    static func command(_ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["lav et lokalt værktøj:", "lav lokal kode:", "kør lokal kode:"] where clean.lowercased().hasPrefix(prefix) { return String(clean.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
        return nil
    }
    static func linuxCommand(_ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["åbn linux", "åbn terminalen"].contains(clean.lowercased()) { return "" }
        for prefix in ["kør linux:", "brug terminalen:", "kør i terminalen:"] where clean.lowercased().hasPrefix(prefix) {
            return String(clean.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
    static let worker = #"""
    self.onmessage = async (event) => {
      try {
        const {code, input} = event.data;
        const run = new Function('input', '"use strict";\n' + code);
        const value = await run(input);
        const text = typeof value === 'string' ? value : JSON.stringify(value, null, 2);
        if (typeof text !== 'string' || !text.length || new TextEncoder().encode(text).length > 80000) throw new Error('Returner tekst eller JSON, højst 80 KB.');
        self.postMessage({ok:true, text});
      } catch (error) { self.postMessage({ok:false, error:String(error.message || error).slice(0,300)}); }
    };
    """#
    static var page: String {
        let encoded = String(data: try! JSONEncoder().encode(worker), encoding: .utf8)!
        return #"""
        <!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' blob:; worker-src blob:; connect-src 'none'; img-src 'none'; form-action 'none'; base-uri 'none'">
        <script>
        let active = null;
        window.cancelRun = () => { if (active) active({ok:false,error:'cancelled'}); };
        window.runCode = (code, input) => new Promise(resolve => {
          window.cancelRun();
          let worker, timer, address;
          const finish = value => {
            clearTimeout(timer); if (worker) worker.terminate(); if (address) URL.revokeObjectURL(address);
            active = null; resolve(JSON.stringify(value));
          };
          active = finish;
          try {
            address = URL.createObjectURL(new Blob([__WORKER_JSON__], {type:'text/javascript'}));
            worker = new Worker(address);
            worker.onmessage = event => finish(event.data);
            worker.onerror = event => { event.preventDefault(); finish({ok:false,error:event.message || 'Script error'}); };
            timer = setTimeout(() => finish({ok:false,error:'timeout'}), 3000);
            worker.postMessage({code,input});
          } catch (error) { finish({ok:false,error:String(error.message || error)}); }
        });
        </script>
        """#.replacingOccurrences(of: "__WORKER_JSON__", with: encoded)
    }
}
