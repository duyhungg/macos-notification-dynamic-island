import AppKit
import Foundation
import Vision

/// Reads the text in an image with Apple's on-device recognizer.
/// It runs in a short-lived copy of this app, because the recognizer keeps tens of megabytes after its first use.
enum TextRecognition {
    enum Source: Sendable {
        case file(URL)
        case image(Data)
    }

    private static let argument = "--recognize-text"
    private static let prepareArgument = "--prepare"
    private static let preparedKey = "com.duyhung.notchspace.textRecognition.preparedFor"

    // MARK: - In the App

    /// Text found in the image (empty when there is none), or `nil` if it could not be read.
    static func recognize(_ source: Source) async -> String? {
        switch source {
        case .file(let url): return await run(arguments: [url.path], input: nil, quality: .userInitiated)
        case .image(let data): return await run(arguments: [], input: data, quality: .userInitiated)
        }
    }

    /// macOS spends about 25 seconds preparing the recognizer the first time each new build uses it.
    /// Doing that once in the background keeps the first "Copy Text" fast.
    @MainActor
    static func prepareIfNeeded() async {
        let info = Bundle.main.infoDictionary
        let build = "\(info?["CFBundleVersion"] ?? "")|\(ProcessInfo.processInfo.operatingSystemVersionString)"
        guard UserDefaults.standard.string(forKey: preparedKey) != build else { return }
        if await run(arguments: [prepareArgument], input: nil, quality: .utility) != nil {
            UserDefaults.standard.set(build, forKey: preparedKey)
        }
    }

    private static func run(arguments: [String], input: Data?, quality: QualityOfService) async -> String? {
        guard let executable = Bundle.main.executableURL else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: quality == .utility ? .utility : .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = [argument] + arguments
                process.qualityOfService = quality
                let output = Pipe()
                let stdin = Pipe()
                process.standardInput = stdin
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                // A child that quits early must not take the app down with SIGPIPE
                _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let timeout = DispatchWorkItem { process.terminate() }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120, execute: timeout)

                // The child reads everything before it prints, so the two pipes cannot block each other
                if let input { try? stdin.fileHandleForWriting.write(contentsOf: input) }
                try? stdin.fileHandleForWriting.close()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timeout.cancel()
                let succeeded = process.terminationReason == .exit && process.terminationStatus == 0
                continuation.resume(returning: succeeded ? String(data: data, encoding: .utf8) : nil)
            }
        }
    }

    // MARK: - In the Short-Lived Copy

    /// Handles `--recognize-text [path]` and exits; returns when the app should start normally.
    static func runIfRequested() {
        let arguments = CommandLine.arguments
        guard arguments.count > 1, arguments[1] == argument else { return }
        let source: CGImageSource?
        if arguments.count > 2, arguments[2] == prepareArgument {
            guard let sample = sampleImage() else { exit(1) }
            exit(text(in: VNImageRequestHandler(cgImage: sample)) == nil ? 1 : 0)
        } else if arguments.count > 2 {
            source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[2]) as CFURL, nil)
        } else {
            source = CGImageSourceCreateWithData(FileHandle.standardInput.readDataToEndOfFile() as CFData, nil)
        }
        guard let source, let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let found = text(in: VNImageRequestHandler(cgImage: image)) else { exit(1) }
        FileHandle.standardOutput.write(Data(found.utf8))
        exit(0)
    }

    private static func text(in handler: VNImageRequestHandler) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["vi-VT", "en-US"]
        guard (try? handler.perform([request])) != nil else { return nil }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func sampleImage() -> CGImage? {
        guard let context = CGContext(
            data: nil, width: 400, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 80))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("Xin chào Việt Nam" as NSString).draw(
            at: NSPoint(x: 20, y: 20),
            withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black]
        )
        return context.makeImage()
    }
}
