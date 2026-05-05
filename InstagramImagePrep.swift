import AppKit
import Foundation

let maxDimension = 1080
let maxFileSize = 1_048_576
let supportedExtensions: Set<String> = ["jpg", "jpeg", "png", "bmp", "gif", "tif", "tiff", "webp", "heic", "heif"]

struct ProcessResult {
    let sourceURL: URL
    let outputURL: URL
    let finalSize: Int
    let finalQuality: Int
}

enum ProcessingError: LocalizedError {
    case invalidDirectory(URL)
    case unreadableImage(URL)
    case unableToEncode(URL)
    case failedToWrite(URL)

    var errorDescription: String? {
        switch self {
        case .invalidDirectory(let url):
            return "Invalid directory: \(url.path)"
        case .unreadableImage(let url):
            return "Unreadable image: \(url.lastPathComponent)"
        case .unableToEncode(let url):
            return "Unable to save \(url.lastPathComponent) under 1 MiB."
        case .failedToWrite(let url):
            return "Failed to write output file: \(url.path)"
        }
    }
}

final class ImageProcessor {
    private let fileManager = FileManager.default

    func processDirectory(_ directoryURL: URL, log: @escaping (String) -> Void) throws {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ProcessingError.invalidDirectory(directoryURL)
        }

        let contents = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        for fileURL in contents {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }

            let ext = fileURL.pathExtension.lowercased()
            guard supportedExtensions.contains(ext) else {
                log("Skipping \(fileURL.lastPathComponent): unsupported file extension")
                continue
            }

            do {
                let result = try processImage(fileURL)
                log("Processed \(result.sourceURL.lastPathComponent) -> \(result.outputURL.path) (\(result.finalSize) bytes, quality \(result.finalQuality))")
            } catch {
                log("Skipping \(fileURL.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    private func processImage(_ fileURL: URL) throws -> ProcessResult {
        guard let sourceImage = NSImage(contentsOf: fileURL) else {
            throw ProcessingError.unreadableImage(fileURL)
        }

        guard let canvas = makeCanvas(for: sourceImage) else {
            throw ProcessingError.unreadableImage(fileURL)
        }

        let outputDirectory = fileURL.deletingLastPathComponent().appendingPathComponent("ins", isDirectory: true)
        try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let outputURL = outputDirectory.appendingPathComponent(fileURL.deletingPathExtension().lastPathComponent).appendingPathExtension("jpg")

        for quality in stride(from: 100, through: 1, by: -1) {
            if let jpegData = jpegData(from: canvas, qualityPercent: quality), jpegData.count < maxFileSize {
                do {
                    try jpegData.write(to: outputURL, options: .atomic)
                    return ProcessResult(sourceURL: fileURL, outputURL: outputURL, finalSize: jpegData.count, finalQuality: quality)
                } catch {
                    throw ProcessingError.failedToWrite(outputURL)
                }
            }
        }

        throw ProcessingError.unableToEncode(outputURL)
    }

    private func makeCanvas(for image: NSImage) -> NSBitmapImageRep? {
        let targetSize = NSSize(width: maxDimension, height: maxDimension)
        let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: maxDimension,
            pixelsHigh: maxDimension,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )

        guard let canvas else { return nil }

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: canvas) else { return nil }
        NSGraphicsContext.current = context

        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: targetSize)).fill()

        let fittedRect = aspectFitRect(for: image.size, in: targetSize)
        image.draw(
            in: fittedRect,
            from: NSRect(origin: .zero, size: image.size),
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: false,
            hints: [.interpolation: NSImageInterpolation.high]
        )

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return canvas
    }

    private func aspectFitRect(for imageSize: NSSize, in boundingSize: NSSize) -> NSRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return NSRect(origin: .zero, size: boundingSize)
        }

        let widthRatio = boundingSize.width / imageSize.width
        let heightRatio = boundingSize.height / imageSize.height
        let scale = min(widthRatio, heightRatio)

        let fittedSize = NSSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let origin = NSPoint(
            x: (boundingSize.width - fittedSize.width) / 2.0,
            y: (boundingSize.height - fittedSize.height) / 2.0
        )
        return NSRect(origin: origin, size: fittedSize)
    }

    private func jpegData(from bitmap: NSBitmapImageRep, qualityPercent: Int) -> Data? {
        let compression = max(0.01, min(1.0, Double(qualityPercent) / 100.0))
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: compression])
    }
}

final class DropZoneView: NSView {
    var onFolderDropped: ((URL) -> Void)?
    private var isHighlighted = false {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        wantsLayer = true
        layer?.cornerRadius = 24
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard containsFolder(in: sender) else { return [] }
        isHighlighted = true
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard containsFolder(in: sender) else { return [] }
        isHighlighted = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isHighlighted = false
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        containsFolder(in: sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isHighlighted = false
        guard
            let items = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
            let folderURL = items.first(where: { isDirectory($0) })
        else {
            return false
        }

        onFolderDropped?(folderURL)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let background = isHighlighted
            ? NSColor(calibratedRed: 0.93, green: 0.97, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedRed: 0.98, green: 0.98, blue: 0.965, alpha: 1.0)
        background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 24, yRadius: 24).fill()

        let dashPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 10), xRadius: 18, yRadius: 18)
        dashPath.lineWidth = 3
        dashPath.setLineDash([10, 8], count: 2, phase: 0)
        (isHighlighted
            ? NSColor(calibratedRed: 0.12, green: 0.47, blue: 0.92, alpha: 1.0)
            : NSColor(calibratedRed: 0.72, green: 0.72, blue: 0.68, alpha: 1.0)
        ).setStroke()
        dashPath.stroke()
    }

    private func containsFolder(in sender: NSDraggingInfo) -> Bool {
        guard let items = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else {
            return false
        }
        return items.contains(where: isDirectory)
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let processor = ImageProcessor()
    private var window: NSWindow!
    private let selectedFolderLabel = NSTextField(labelWithString: "Drop a folder anywhere in this window")
    private let statusLabel = NSTextField(labelWithString: "Ready")
    private let logView = NSTextView()
    private var selectedFolderURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        guard let firstPath = filenames.first else {
            sender.reply(toOpenOrPrint: .failure)
            return
        }

        let url = URL(fileURLWithPath: firstPath)
        selectFolder(url, autoProcess: true)
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        let appName = ProcessInfo.processInfo.processName
        let quitItem = NSMenuItem(
            title: "Quit \(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        NSApp.mainMenu = mainMenu
    }

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 920),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "Instagram Square Resize"
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(calibratedRed: 0.965, green: 0.955, blue: 0.94, alpha: 1.0)
        window.setContentSize(NSSize(width: 1280, height: 920))
        window.minSize = NSSize(width: 1100, height: 820)

        let contentView = DropZoneView(frame: NSRect(x: 0, y: 0, width: 1280, height: 920))
        contentView.autoresizingMask = [.width, .height]
        contentView.onFolderDropped = { [weak self] url in
            self?.selectFolder(url, autoProcess: true)
        }
        window.contentView = contentView

        let titleLabel = NSTextField(labelWithString: "Instagram Square Resize")
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 34, weight: .bold)
        titleLabel.textColor = NSColor(calibratedRed: 0.16, green: 0.17, blue: 0.2, alpha: 1.0)

        let subtitleLabel = NSTextField(labelWithString: "Drop a folder of images to make centered 1080×1080 JPEGs for Instagram.")
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        subtitleLabel.textColor = NSColor(calibratedWhite: 0.35, alpha: 1.0)

        let dropZone = NSView()
        dropZone.translatesAutoresizingMaskIntoConstraints = false
        dropZone.wantsLayer = true
        dropZone.layer?.cornerRadius = 24
        dropZone.layer?.backgroundColor = NSColor(calibratedRed: 0.98, green: 0.98, blue: 0.965, alpha: 1.0).cgColor

        let iconView = NSImageView(image: NSImage(systemSymbolName: "photo.stack", accessibilityDescription: nil) ?? NSImage())
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 52, weight: .medium)
        iconView.contentTintColor = NSColor(calibratedRed: 0.12, green: 0.47, blue: 0.92, alpha: 1.0)

        let dropTitle = NSTextField(labelWithString: "Drop a folder here")
        dropTitle.translatesAutoresizingMaskIntoConstraints = false
        dropTitle.font = NSFont.systemFont(ofSize: 28, weight: .semibold)
        dropTitle.alignment = .center
        dropTitle.textColor = NSColor(calibratedRed: 0.18, green: 0.19, blue: 0.22, alpha: 1.0)

        selectedFolderLabel.translatesAutoresizingMaskIntoConstraints = false
        selectedFolderLabel.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        selectedFolderLabel.alignment = .center
        selectedFolderLabel.textColor = NSColor(calibratedWhite: 0.35, alpha: 1.0)
        selectedFolderLabel.lineBreakMode = .byTruncatingMiddle

        let chooseButton = NSButton(title: "Choose Folder", target: self, action: #selector(chooseFolder))
        chooseButton.translatesAutoresizingMaskIntoConstraints = false
        chooseButton.bezelStyle = .rounded
        chooseButton.font = NSFont.systemFont(ofSize: 15, weight: .semibold)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        statusLabel.textColor = NSColor(calibratedRed: 0.32, green: 0.35, blue: 0.38, alpha: 1.0)

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.drawsBackground = false

        logView.isEditable = false
        logView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        logView.backgroundColor = NSColor(calibratedRed: 0.985, green: 0.985, blue: 0.975, alpha: 1.0)
        scrollView.documentView = logView

        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(dropZone)
        contentView.addSubview(chooseButton)
        contentView.addSubview(statusLabel)
        contentView.addSubview(scrollView)

        dropZone.addSubview(iconView)
        dropZone.addSubview(dropTitle)
        dropZone.addSubview(selectedFolderLabel)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 30),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 34),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -34),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            dropZone.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 28),
            dropZone.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            dropZone.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            dropZone.heightAnchor.constraint(equalToConstant: 300),

            iconView.centerXAnchor.constraint(equalTo: dropZone.centerXAnchor),
            iconView.topAnchor.constraint(equalTo: dropZone.topAnchor, constant: 58),

            dropTitle.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 18),
            dropTitle.centerXAnchor.constraint(equalTo: dropZone.centerXAnchor),

            selectedFolderLabel.topAnchor.constraint(equalTo: dropTitle.bottomAnchor, constant: 16),
            selectedFolderLabel.leadingAnchor.constraint(equalTo: dropZone.leadingAnchor, constant: 28),
            selectedFolderLabel.trailingAnchor.constraint(equalTo: dropZone.trailingAnchor, constant: -28),

            chooseButton.topAnchor.constraint(equalTo: dropZone.bottomAnchor, constant: 22),
            chooseButton.leadingAnchor.constraint(equalTo: dropZone.leadingAnchor),
            chooseButton.heightAnchor.constraint(equalToConstant: 34),

            statusLabel.centerYAnchor.constraint(equalTo: chooseButton.centerYAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: dropZone.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: chooseButton.bottomAnchor, constant: 22),
            scrollView.leadingAnchor.constraint(equalTo: dropZone.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: dropZone.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -28)
        ])

        window.makeKeyAndOrderFront(nil)
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Folder"

        if panel.runModal() == .OK, let url = panel.url {
            selectFolder(url, autoProcess: true)
        }
    }

    private func selectFolder(_ url: URL, autoProcess: Bool) {
        selectedFolderURL = url
        selectedFolderLabel.stringValue = url.path
        if autoProcess {
            processFolder(url)
        } else {
            statusLabel.stringValue = "Ready to process"
        }
    }

    private func processFolder(_ folderURL: URL) {
        statusLabel.stringValue = "Processing..."
        appendLog("Processing folder: \(folderURL.path)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try self.processor.processDirectory(folderURL) { message in
                    DispatchQueue.main.async {
                        self.appendLog(message)
                    }
                }
                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "Finished"
                    self.appendLog("Finished. Output folder: \(folderURL.appendingPathComponent("ins", isDirectory: true).path)")
                }
            } catch {
                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "Failed"
                    self.appendLog("Error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func appendLog(_ message: String) {
        let entry = message + "\n"
        let attributed = NSAttributedString(string: entry)
        logView.textStorage?.append(attributed)
        logView.scrollToEndOfDocument(nil)
    }
}

func runCLIIfNeeded() -> Bool {
    let arguments = CommandLine.arguments
    guard arguments.count > 1 else { return false }

    let targetURL = URL(fileURLWithPath: arguments[1]).standardizedFileURL
    let processor = ImageProcessor()

    do {
        try processor.processDirectory(targetURL) { message in
            print(message)
        }
        return true
    } catch {
        fputs("Error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

@main
struct InstagramImagePrepApp {
    static func main() {
        if runCLIIfNeeded() {
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }
}
