import AppKit
import AudioToolbox
import CoreAudio

// MARK: - Configuration

private struct Config {
    let x: CGFloat
    let y: CGFloat
    let threshold: Float
    let width: CGFloat = 32
    let height: CGFloat = 22

    static func parse(arguments: [String]) -> Config {
        var x: CGFloat = 1292.75
        var y: CGFloat = 16.25
        var threshold: Float = 0.50

        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            if index + 1 < arguments.count {
                let next = arguments[index + 1]
                switch arg {
                case "--x":
                    if let value = Double(next) { x = CGFloat(value) }
                    index += 1
                case "--y":
                    if let value = Double(next) { y = CGFloat(value) }
                    index += 1
                case "--threshold":
                    if let value = Float(next) { threshold = value }
                    index += 1
                default:
                    break
                }
            }
            index += 1
        }

        return Config(x: x, y: y, threshold: threshold)
    }
}

// MARK: - CoreAudio Event-Driven Volume Monitor

private final class VolumeMonitor {
    typealias Handler = (_ volume: Float?, _ isMuted: Bool) -> Void

    private let handler: Handler
    private let queue = DispatchQueue(label: "com.local.hearingprotection.coreaudio")

    private var currentDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var registeredDeviceAddresses: [AudioObjectPropertyAddress] = []

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.registerDefaultOutputDeviceListener()
            self.attachToCurrentDefaultDevice()
            self.emitCurrentState()
        }
    }

    deinit {
        detachFromCurrentDevice()
        if let listener = defaultDeviceListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                queue,
                listener
            )
        }
    }

    private func registerDefaultOutputDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.attachToCurrentDefaultDevice()
            self.emitCurrentState()
        }

        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            block
        )
        if status == noErr {
            defaultDeviceListener = block
        }
    }

    private func attachToCurrentDefaultDevice() {
        let deviceID = Self.readDefaultOutputDeviceID()
        guard deviceID != currentDeviceID else { return }

        detachFromCurrentDevice()
        currentDeviceID = deviceID

        guard deviceID != kAudioObjectUnknown else { return }

        let candidates: [AudioObjectPropertyAddress] = [
            AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 2
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
        ]

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.emitCurrentState()
        }

        var added: [AudioObjectPropertyAddress] = []
        for var address in candidates {
            if AudioObjectHasProperty(deviceID, &address) {
                let status = AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, block)
                if status == noErr {
                    added.append(address)
                }
            }
        }

        deviceListener = block
        registeredDeviceAddresses = added
    }

    private func detachFromCurrentDevice() {
        guard currentDeviceID != kAudioObjectUnknown, let listener = deviceListener else {
            currentDeviceID = kAudioObjectUnknown
            registeredDeviceAddresses = []
            deviceListener = nil
            return
        }

        for var address in registeredDeviceAddresses {
            AudioObjectRemovePropertyListenerBlock(currentDeviceID, &address, queue, listener)
        }

        currentDeviceID = kAudioObjectUnknown
        registeredDeviceAddresses = []
        deviceListener = nil
    }

    private func emitCurrentState() {
        let volume = currentDeviceID == kAudioObjectUnknown ? nil : Self.readVolume(for: currentDeviceID)
        let isMuted = currentDeviceID == kAudioObjectUnknown ? false : Self.readMute(for: currentDeviceID)

        DispatchQueue.main.async { [weak self] in
            self?.handler(volume, isMuted)
        }
    }

    private static func readDefaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private static func readVolume(for deviceID: AudioDeviceID) -> Float? {
        if let mainVolume = readFloatProperty(
            deviceID: deviceID,
            selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            element: kAudioObjectPropertyElementMain
        ) {
            return mainVolume
        }

        let left = readFloatProperty(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, element: 1)
        let right = readFloatProperty(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, element: 2)

        switch (left, right) {
        case let (l?, r?):
            return max(l, r)
        case let (l?, nil):
            return l
        case let (nil, r?):
            return r
        case (nil, nil):
            return nil
        }
    }

    private static func readFloatProperty(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Float? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var value: Float32 = 0
        var dataSize = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &value)
        return status == noErr ? Float(value) : nil
    }

    private static func readMute(for deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }

        var muted: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &muted)
        return status == noErr && muted != 0
    }
}

// MARK: - Click-Through Red Speaker Overlay

private final class RedSpeakerOverlayView: NSView {
    var volume: Float = 0 {
        didSet {
            if oldValue != volume {
                needsDisplay = true
            }
        }
    }

    var subpixelOffset: NSPoint = .zero {
        didSet {
            if oldValue != subpixelOffset {
                needsDisplay = true
            }
        }
    }

    private let symbolPointSize: CGFloat = 13.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        let variableValue = Double(min(max(volume, 0), 1))
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .medium)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: .controlAccentColor))

        guard let image = NSImage(
            systemSymbolName: "speaker.wave.3.fill",
            variableValue: variableValue,
            accessibilityDescription: nil
        )?.withSymbolConfiguration(symbolConfig) else {
            return
        }

        let imageSize = image.size
        let drawRect = NSRect(
            x: (bounds.width - imageSize.width) / 2 + subpixelOffset.x,
            y: (bounds.height - imageSize.height) / 2 + subpixelOffset.y,
            width: imageSize.width,
            height: imageSize.height
        )
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}

private final class OverlayWindowController {
    private let config: Config
    private let window: NSWindow
    private let overlayView: RedSpeakerOverlayView

    init(config: Config) {
        self.config = config

        let layout = Self.overlayLayout(for: config)
        let window = NSWindow(
            contentRect: layout.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false

        let view = RedSpeakerOverlayView(frame: NSRect(origin: .zero, size: layout.frame.size))
        view.subpixelOffset = layout.offset
        window.contentView = view
        self.overlayView = view
        self.window = window

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(systemColorsDidChange),
            name: NSColor.systemColorsDidChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func update(visible: Bool, volume: Float) {
        overlayView.volume = volume
        if visible {
            reposition()
            if !window.isVisible {
                window.orderFrontRegardless()
            }
        } else if window.isVisible {
            window.orderOut(nil)
        }
    }

    @objc private func screenParametersDidChange() {
        reposition()
    }

    @objc private func systemColorsDidChange() {
        overlayView.needsDisplay = true
    }

    private func reposition() {
        let layout = Self.overlayLayout(for: config)
        overlayView.subpixelOffset = layout.offset
        window.setFrame(layout.frame, display: true)
    }

    private static func overlayLayout(for config: Config) -> (frame: NSRect, offset: NSPoint) {
        let primaryScreenFrame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Convert top-left screen coordinates (config.x, config.y) to AppKit bottom-left origin.
        let exactOriginX = primaryScreenFrame.minX + config.x - (config.width / 2)
        let exactOriginY = primaryScreenFrame.maxY - config.y - (config.height / 2)
        let alignedX = floor(exactOriginX)
        let alignedY = floor(exactOriginY)
        return (
            frame: NSRect(x: alignedX, y: alignedY, width: config.width, height: config.height),
            offset: NSPoint(x: exactOriginX - alignedX, y: exactOriginY - alignedY)
        )
    }
}

// MARK: - App Delegate

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config: Config
    private var overlayController: OverlayWindowController?
    private var volumeMonitor: VolumeMonitor?

    init(config: Config) {
        self.config = config
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let overlay = OverlayWindowController(config: config)
        overlayController = overlay

        let monitor = VolumeMonitor { [weak self] volume, isMuted in
            guard let self else { return }
            let shouldShow: Bool
            if let volume {
                shouldShow = !isMuted && volume > self.config.threshold
            } else {
                shouldShow = false
            }
            self.overlayController?.update(visible: shouldShow, volume: volume ?? 0)
        }
        volumeMonitor = monitor
        monitor.start()
    }
}

// MARK: - Entry Point

private let config = Config.parse(arguments: CommandLine.arguments)
private let app = NSApplication.shared
app.setActivationPolicy(.accessory)
private let delegate = AppDelegate(config: config)
app.delegate = delegate
app.run()
