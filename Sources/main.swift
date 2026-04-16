import AppKit
import Foundation

// MARK: - State

enum LEDState: String, CaseIterable {
    case idle         // soft blue breathing — CC is not doing anything special
    case working      // cyan — CC is actively working
    case complete     // green — task finished (Stop hook)
    case notification // amber — needs your input (Notification hook)
    case error        // red — something went wrong (PostToolUse error)

    var color: NSColor {
        switch self {
        case .idle:         return NSColor.white
        case .working:      return NSColor(red: 0.20, green: 0.80, blue: 0.85, alpha: 1.0)
        case .complete:     return NSColor(red: 0.25, green: 0.82, blue: 0.35, alpha: 1.0)
        case .notification: return NSColor(red: 0.95, green: 0.68, blue: 0.15, alpha: 1.0)
        case .error:        return NSColor(red: 0.92, green: 0.28, blue: 0.25, alpha: 1.0)
        }
    }

    var label: String {
        switch self {
        case .idle:         return "Idle"
        case .working:      return "Working..."
        case .complete:     return "Complete"
        case .notification: return "Needs input"
        case .error:        return "Error"
        }
    }

    /// How long (seconds) before auto-returning to idle. nil = stay until changed.
    var autoResetDelay: TimeInterval? {
        switch self {
        case .complete: return 5
        default:        return nil
        }
    }
}

// MARK: - Icon drawing

func makeIcon(color: NSColor, size: CGFloat = 20, frame: Int = 0) -> NSImage {
    let img = NSImage(size: NSSize(width: size, height: size))
    img.lockFocus()

    let p: CGFloat = 1.0
    func px(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 1, _ h: CGFloat = 1) {
        NSBezierPath(rect: NSRect(x: x * p, y: y * p, width: w * p, height: h * p)).fill()
    }

    let dark = NSColor.black.withAlphaComponent(0.75)

    color.setFill()

    // Arms — animate in working state
    switch frame {
    case 1:
        // Left arm raised, right arm lowered
        px(0, 13, 3, 3)     // left arm HIGH
        px(16, 8, 3, 3)     // right arm LOW
    case 2:
        // Left arm lowered, right arm raised
        px(0, 8, 3, 3)      // left arm LOW
        px(16, 13, 3, 3)    // right arm HIGH
    default:
        // Normal resting position
        px(0, 10, 3, 3)     // left arm
        px(16, 10, 3, 3)    // right arm
    }

    // Head (rows 11-16)
    px(3, 11, 13, 6)

    // Eyes
    dark.setFill()
    px(5, 14, 2, 2)     // left eye
    px(12, 14, 2, 2)    // right eye

    color.setFill()

    // Body (rows 7-10)
    px(3, 7, 13, 4)

    // Narrower lower body (rows 5-6)
    px(4, 5, 11, 2)

    // Four legs (rows 2-4)
    px(4, 2, 2, 3)      // leg 1
    px(7, 2, 2, 3)      // leg 2
    px(10, 2, 2, 3)     // leg 3
    px(13, 2, 2, 3)     // leg 4

    img.unlockFocus()
    img.isTemplate = false
    return img
}

// MARK: - Socket path

let socketDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".cc-led")
let socketPath = socketDir.appendingPathComponent("sock").path
let pidFile = socketDir.appendingPathComponent("pid").path

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var currentState: LEDState = .idle
    var stateStartPhase: CGFloat = 0
    var resetTimer: Timer?
    var pulseTimer: Timer?
    var pulsePhase: CGFloat = 0
    var socketSource: DispatchSourceRead?
    var serverFD: Int32 = -1

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Create menu bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateIcon()
        buildMenu()

        // Start pulse animation for idle breathing
        startPulse()

        // Start socket listener
        startSocketListener()

        // Write PID file
        writePID()

        NSLog("[cc-led] Running. Socket: %@", socketPath)
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanup()
    }

    // MARK: - Icon update

    func updateIcon() {
        let color: NSColor
        switch currentState {
        case .idle:
            // Static, blends with other menu bar icons
            color = currentState.color

        case .complete:
            // Quick flash 3 times then steady glow
            let elapsed = pulsePhase - stateStartPhase
            if elapsed < 1.5 {
                // Flash 3x in 1.5 seconds
                let on = sin(Double(elapsed) * .pi * 4) > 0
                color = on ? currentState.color : NSColor.white
            } else {
                // Steady glow
                color = currentState.color
            }

        case .notification:
            // Persistent blink: ~1.5 Hz, sharp on/off
            let on = sin(Double(pulsePhase) * .pi * 3) > 0
            color = on ? currentState.color : NSColor.white

        case .error:
            // Rapid flash: ~4 Hz, urgent
            let on = sin(Double(pulsePhase) * .pi * 8) > 0
            color = on ? currentState.color : NSColor.white

        case .working:
            // White color, arm waving animation
            color = NSColor.white
            let animFrame = Int(pulsePhase * 3) % 2 + 1  // alternates between frame 1 and 2
            statusItem.button?.image = makeIcon(color: color, frame: animFrame)
            statusItem.button?.toolTip = "Claude Code: \(currentState.label)"
            return
        }

        statusItem.button?.image = makeIcon(color: color)
        statusItem.button?.toolTip = "Claude Code: \(currentState.label)"
    }

    // MARK: - State transitions

    func setState(_ newState: LEDState) {
        resetTimer?.invalidate()
        resetTimer = nil
        currentState = newState
        stateStartPhase = pulsePhase
        updateIcon()
        buildMenu()  // refresh checkmark

        // Auto-reset to idle after delay
        if let delay = newState.autoResetDelay {
            resetTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.setState(.idle)
            }
        }
    }

    // MARK: - Pulse animation

    func startPulse() {
        // ~30fps is enough for a smooth breathing effect, very cheap
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 1.0/30.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.pulsePhase += 1.0/30.0
            if self.pulsePhase > .pi * 200 { self.pulsePhase = 0 }
            // Animate all states (idle=breathe, others=flash/blink)
            self.updateIcon()
        }
        RunLoop.current.add(pulseTimer!, forMode: .common)
    }

    // MARK: - Menu

    func buildMenu() {
        let menu = NSMenu()

        // Status header
        let header = NSMenuItem(title: "Claude Code: \(currentState.label)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // Manual state selection (for testing)
        for state in LEDState.allCases {
            let item = NSMenuItem(
                title: "\(state.label)",
                action: #selector(menuSetState(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = state.rawValue
            item.state = (state == currentState) ? .on : .off

            // Color swatch via attributed title
            let dot = NSTextAttachment()
            dot.image = makeIcon(color: state.color, size: 14)
            let attrStr = NSMutableAttributedString(attachment: dot)
            attrStr.append(NSAttributedString(string: " \(state.label)"))
            item.attributedTitle = attrStr

            menu.addItem(item)
        }

        menu.addItem(.separator())

        // Socket info
        let info = NSMenuItem(title: "Socket: ~/.cc-led/sock", action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)

        menu.addItem(.separator())

        // Quit
        let quit = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    @objc func menuSetState(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let state = LEDState(rawValue: raw) else { return }
        setState(state)
    }

    @objc func quitApp() {
        cleanup()
        NSApp.terminate(nil)
    }

    // MARK: - Unix Domain Socket listener

    func startSocketListener() {
        // Ensure directory exists
        try? FileManager.default.createDirectory(at: socketDir, withIntermediateDirectories: true)

        // Remove stale socket
        unlink(socketPath)

        // Create socket
        serverFD = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard serverFD >= 0 else {
            NSLog("[cc-led] Failed to create socket: %d", errno)
            return
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        // Copy socket path into sun_path tuple
        socketPath.withCString { cstr in
            withUnsafeMutableBytes(of: &addr.sun_path) { buf in
                let len = min(strlen(cstr) + 1, buf.count)
                memcpy(buf.baseAddress!, cstr, len)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            NSLog("[cc-led] Failed to bind socket: %d", errno)
            Darwin.close(serverFD)
            serverFD = -1
            return
        }

        // Make non-blocking
        _ = fcntl(serverFD, F_SETFL, O_NONBLOCK)

        // GCD source to read datagrams
        let source = DispatchSource.makeReadSource(fileDescriptor: serverFD, queue: .main)
        source.setEventHandler { [weak self] in
            self?.handleSocketData()
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.serverFD, fd >= 0 {
                Darwin.close(fd)
                self?.serverFD = -1
            }
        }
        source.resume()
        socketSource = source
    }

    func handleSocketData() {
        var buf = [UInt8](repeating: 0, count: 256)
        let n = recv(serverFD, &buf, buf.count, 0)
        guard n > 0 else { return }
        let message = String(bytes: buf[0..<n], encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        NSLog("[cc-led] Received: %@", message)

        if let state = LEDState(rawValue: message) {
            setState(state)
        } else {
            // Also accept single-letter shortcuts
            switch message.lowercased() {
            case "i": setState(.idle)
            case "w": setState(.working)
            case "g", "c": setState(.complete)    // g=green, c=complete
            case "a", "n": setState(.notification) // a=amber, n=notification
            case "r", "e": setState(.error)        // r=red, e=error
            default:
                NSLog("[cc-led] Unknown command: %@", message)
            }
        }
    }

    // MARK: - Cleanup

    func cleanup() {
        socketSource?.cancel()
        socketSource = nil
        unlink(socketPath)
        unlink(pidFile)
    }

    func writePID() {
        let pid = ProcessInfo.processInfo.processIdentifier
        try? "\(pid)".write(toFile: pidFile, atomically: true, encoding: .utf8)
    }
}

// MARK: - Main

let app = NSApplication.shared
// Hide from Dock (agent app) — equivalent to LSUIElement=true in Info.plist
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
