import Foundation

/// Runs a command-line tool with a time limit. Never goes through a shell.
enum Shell {
    struct Output { let status: Int32; let text: String }

    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 20) -> Output? {
        guard FileManager.default.isExecutableFile(atPath: tool) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let limit = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        limit.cancel()
        return Output(status: p.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }
}
