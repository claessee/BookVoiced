// Diagnostic only: launch inheritance-entitled tools from a sandboxed parent.
import Foundation

@main
struct HelperLaunchProbe {
    static func main() throws {
        for name in ["ffmpeg", "ffprobe"] {
            let process = Process()
            process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Tools/\(name)")
            process.arguments = ["-version"]
            try process.run()
            process.waitUntilExit()
            print("\(name): status=\(process.terminationStatus) reason=\(process.terminationReason.rawValue)")
            guard process.terminationReason == .exit && process.terminationStatus == 0 else { exit(1) }
        }
    }
}
