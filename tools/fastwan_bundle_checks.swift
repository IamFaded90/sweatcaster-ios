// Read the actual framework through Foundation, not just PropertyListSerialization.
// A reserved Resources directory made build 117 pass plist validation while
// Bundle.infoDictionary was empty. Run before compiling the full application.
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count > 1 else { fail("Pass one or more FastWanNative.framework paths") }
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path, isDirectory: true)
    guard let bundle = Bundle(url: url),
          bundle.bundleIdentifier == "dk.fadedai.fastwan.native",
          bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String == "FastWanNative",
          let executable = bundle.executableURL,
          FileManager.default.fileExists(atPath: executable.path) else {
        fail("Foundation could not read FastWanNative metadata/executable at \(path)")
    }
    print("Foundation resolved FastWanNative metadata and executable: \(path)")
}
