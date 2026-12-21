from pathlib import Path
import subprocess
src=(Path(__file__).resolve().parents[1]/"EngineLab/Runtime/Sources/FadedAILlamaRuntime/FlashMoEPhone.swift").read_text()
assert src.index("await onReady()") < src.rindex("try checkHeat(") < src.index("runtime.streamChat")
check=src[src.index("    private static func checkHeat"):src.index("    private static let log")]
code="""
enum ProcessInfo { enum ThermalState { case nominal, fair, serious, critical } }
enum Failure: Error { case temperature }
enum Probe {
""" + check + """
    static func run() throws {
        for hot in [ProcessInfo.ThermalState.serious, .critical] {
            try checkHeat(.nominal)
            do { try checkHeat(hot); fatalError() } catch Failure.temperature {}
            try checkHeat(.fair)
        }
    }
}
try Probe.run()
print("PASS simulated heat during setup, cooling and retry")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
