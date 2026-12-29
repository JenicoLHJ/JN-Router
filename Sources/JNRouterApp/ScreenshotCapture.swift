import AppKit

/// In-process window capture used only for documentation screenshots.
/// Triggered explicitly by setting JN_ROUTER_CAPTURE_PATH when launching the app.
enum ScreenshotCapture {
    private static var scheduled = false

    @MainActor
    static func scheduleIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["JN_ROUTER_CAPTURE_PATH"], !path.isEmpty else { return }
        guard !scheduled else { return }
        scheduled = true
        let delay = Double(env["JN_ROUTER_CAPTURE_DELAY"] ?? "") ?? 3.2
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0.2, delay) * 1_000_000_000))
            await capture(to: path)
        }
    }

    @MainActor
    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first { candidate in
            candidate.contentView != nil
                && candidate.frame.width >= 600
                && candidate.frame.height >= 400
                && candidate.styleMask.contains(.titled)
        }
    }

    @MainActor
    private static func capture(to path: String) async {
        NSApp.activate(ignoringOtherApps: true)
        var target: NSWindow?
        for _ in 0..<40 {
            target = mainWindow()
            if target != nil { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        guard let window = target, let contentView = window.contentView else {
            FileHandle.standardError.write(Data("ScreenshotCapture: main window not available\n".utf8))
            exit(1)
        }

        window.setContentSize(NSSize(width: 1260, height: 820))
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        try? await Task.sleep(nanoseconds: 500_000_000)
        contentView.layoutSubtreeIfNeeded()
        contentView.displayIfNeeded()

        let bounds = contentView.bounds
        let scale: CGFloat = 2
        guard bounds.width > 0, bounds.height > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int((bounds.width * scale).rounded()),
                pixelsHigh: Int((bounds.height * scale).rounded()),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bitmapFormat: [],
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else {
            FileHandle.standardError.write(Data("ScreenshotCapture: unable to allocate bitmap\n".utf8))
            exit(2)
        }
        rep.size = bounds.size
        contentView.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("ScreenshotCapture: PNG encoding failed\n".utf8))
            exit(3)
        }
        do {
            let url = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: url, options: [.atomic])
            print("ScreenshotCapture: wrote \(path) (\(png.count) bytes, \(Int(bounds.width))x\(Int(bounds.height)) @\(Int(scale))x)")
        } catch {
            FileHandle.standardError.write(Data("ScreenshotCapture: \(error.localizedDescription)\n".utf8))
            exit(4)
        }
        try? await Task.sleep(nanoseconds: 180_000_000)
        exit(0)
    }
}
