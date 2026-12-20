import AppKit
import CoreImage
import UserNotifications

private final class CardView: NSView {
    var cornerRadius: CGFloat = 14
    var fillAlpha: CGFloat = 0.58
    var borderAlpha: CGFloat = 0.32

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        guard let layer else { return }
        layer.cornerRadius = cornerRadius
        layer.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(fillAlpha).cgColor
        layer.borderColor = NSColor.separatorColor.withAlphaComponent(borderAlpha).cgColor
        layer.borderWidth = 1
    }
}

private final class PillView: NSView {
    var pillTint: NSColor = .secondaryLabelColor {
        didSet { needsDisplay = true }
    }

    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        guard let layer else { return }
        layer.cornerRadius = 11
        layer.backgroundColor = pillTint.withAlphaComponent(0.14).cgColor
        layer.borderColor = pillTint.withAlphaComponent(0.30).cgColor
        layer.borderWidth = 1
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private enum NavBarDock: String, CaseIterable {
    case bottom
    case top
    case left
    case right

    var menuTitle: String {
        switch self {
        case .bottom: return "Bottom (Horizontal)"
        case .top: return "Top (Horizontal)"
        case .left: return "Left Side (Vertical)"
        case .right: return "Right Side (Vertical)"
        }
    }

    var shortTitle: String {
        switch self {
        case .bottom: return "Bottom"
        case .top: return "Top"
        case .left: return "Left"
        case .right: return "Right"
        }
    }

    var isVertical: Bool { self == .left || self == .right }
}

private enum NavControlItem: String, CaseIterable {
    case back
    case home
    case recents
    case close
    case notifs
    case panel
    case files
    case screenshot
    case audio
    case screenOff
    case volUp
    case volDown
    case sendFile
    case clipboard
    case answer
    case decline
    case power

    static let defaultItems: [NavControlItem] = [
        .back, .home, .recents, .close, .notifs, .panel, .files,
        .screenshot, .audio, .screenOff, .answer, .decline, .power
    ]

    var shortLabel: String {
        switch self {
        case .back: return "Back"
        case .home: return "Home"
        case .recents: return "Recents"
        case .close: return "Close"
        case .notifs: return "Notifs"
        case .panel: return "Panel"
        case .files: return "Files"
        case .screenshot: return "Shot"
        case .audio: return "Audio"
        case .screenOff: return "Screen Off"
        case .volUp: return "Vol +"
        case .volDown: return "Vol −"
        case .sendFile: return "Send"
        case .clipboard: return "Clip"
        case .answer: return "Answer"
        case .decline: return "Decline"
        case .power: return "Power"
        }
    }

    var fullLabel: String {
        switch self {
        case .back: return "Back"
        case .home: return "Home"
        case .recents: return "Recents"
        case .close: return "Close App"
        case .notifs: return "Notifications"
        case .panel: return "Quick Panel"
        case .files: return "Phone Files"
        case .screenshot: return "Take Screenshot"
        case .audio: return "Audio / Mute"
        case .screenOff: return "Keep Screen Off"
        case .volUp: return "Volume Up"
        case .volDown: return "Volume Down"
        case .sendFile: return "Send File…"
        case .clipboard: return "Sync Clipboard"
        case .answer: return "Answer Call"
        case .decline: return "Decline / End Call"
        case .power: return "Wake / Sleep (Power)"
        }
    }

    var symbol: String {
        switch self {
        case .back: return "chevron.left"
        case .home: return "circle"
        case .recents: return "square.on.square"
        case .close: return "xmark"
        case .notifs: return "bell.fill"
        case .panel: return "slider.horizontal.3"
        case .files: return "folder.fill"
        case .screenshot: return "camera.viewfinder"
        case .audio: return "speaker.wave.2.fill"
        case .screenOff: return "moon.fill"
        case .volUp: return "speaker.wave.3.fill"
        case .volDown: return "speaker.wave.1.fill"
        case .sendFile: return "paperplane.fill"
        case .clipboard: return "doc.on.clipboard"
        case .answer: return "phone.fill"
        case .decline: return "phone.down.fill"
        case .power: return "power"
        }
    }

    var tint: NSColor? {
        switch self {
        case .answer: return .systemGreen
        case .decline: return .systemRed
        default: return nil
        }
    }
}

@main
final class NearDocApp: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    static var retained: NearDocApp?
    private let defaultWindowWidth: CGFloat = 836
    private let qrExpandedWindowWidth: CGFloat = 1076
    private var window: NSWindow!
    private var status: NSTextField!
    private var pairedBadge: NSTextField!
    private var pairedPill: PillView!
    private var pairedDot: NSView!
    private var phoneStatusLabel: NSTextField!
    private var phoneStatusPill: PillView!
    private var process: Process?
    private var mirrorApplication: NSRunningApplication?
    private let pairingHost = PairingHost()
    private var qrCard: CardView!
    private var qrView: NSImageView!
    private var qrHint: NSTextField!
    private var sendFileButton: NSButton!
    private var pauseTransferButton: NSButton!
    private var stopTransferButton: NSButton!
    private var sendClipboardButton: NSButton!
    private var unpairButton: NSButton!
    private var audioForwardCheckbox: NSButton!
    private var screenOffCheckbox: NSButton!
    private var autoClipboardCheckbox: NSButton!
    private var qualityPresetPopup: NSPopUpButton!
    private var cameraFacingPopup: NSPopUpButton!
    private var lastMirrorMode: String?
    private var lastMirrorSerial: String?
    private var mirrorSessionToken: Int = 0
    private var navPanel: NSPanel?
    private var navStack: NSStackView?
    private var navActionButtons: [NSButton] = []
    private var navToggleButton: NSButton?
    private var navAudioButton: NSButton?
    private var navScreenOffButton: NSButton?
    private var navCustomizeButton: NSButton?
    private var navCustomizePanel: NSPanel?
    private var navCustomizeListStack: NSStackView?
    private var navCustomizeDockSeg: NSSegmentedControl?
    private var navCustomizeCompactCheck: NSButton?
    private var navDock: NavBarDock = .bottom
    private var navCompactIcons = false
    private var navEnabledItems: [NavControlItem] = NavControlItem.defaultItems
    private var navPrefsLoaded = false
    private var statusItem: NSStatusItem?
    private var menuStatusLine: NSMenuItem?
    private var phoneStatusTimer: Timer?
    private var clipboardWatchTimer: Timer?
    private var lastPasteboardChangeCount: Int = NSPasteboard.general.changeCount
    private var lastReceivedPhoneClip: String = ""
    private var navCollapsed = false
    private var phoneFilesPanel: PhoneFilesPanel?
    private var logPanel: NSPanel?
    private var logTextView: NSTextView?
    private var wirelessQrPairer: WirelessQrPairer?
    private var activePushProcess: Process?
    private var pushPaused = false
    private var pushCancelled = false
    private var log: [String] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = NearDocApp(); retained = delegate; app.delegate = delegate
        app.setActivationPolicy(.regular); app.run()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: defaultWindowWidth, height: 678),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NearDoc"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        window.contentView = makeView()
        setupMainMenu()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let icon = logoImage() { NSApp.applicationIconImage = icon }

        pairingHost.onStatus = { [weak self] message in
            DispatchQueue.main.async {
                self?.status.stringValue = message
                self?.record(message)
            }
        }
        pairingHost.onPairingCode = { [weak self] code in
            DispatchQueue.main.async {
                guard let self else { return }
                if let code {
                    self.setQRVisible(
                        true,
                        image: self.makeQRCode(code),
                        hint: "Scan with NearDoc on your phone. Keep both devices on the same Wi-Fi."
                    )
                } else {
                    self.setQRVisible(false)
                }
            }
        }
        pairingHost.onPairedStateChanged = { [weak self] paired, name in
            DispatchQueue.main.async {
                self?.refreshPairedUI(paired: paired, deviceName: name)
            }
        }
        pairingHost.onFileReceived = { [weak self] url in
            DispatchQueue.main.async {
                self?.record("Received file: \(url.path)")
            }
        }
        pairingHost.onClipboardReceived = { [weak self] text in
            DispatchQueue.main.async {
                self?.lastReceivedPhoneClip = text
                self?.lastPasteboardChangeCount = NSPasteboard.general.changeCount
            }
        }
        pairingHost.onNotificationReceived = { [weak self] appName, title, body, _, isCall in
            self?.postMacNotification(appName: appName, title: title, body: body, isCall: isCall)
        }
        pairingHost.onTransferStateChanged = { [weak self] active, paused in
            DispatchQueue.main.async {
                guard let self else { return }
                let anyActive = active || (self.activePushProcess?.isRunning == true)
                self.pauseTransferButton.isEnabled = anyActive
                self.stopTransferButton.isEnabled = anyActive
                self.updatePauseButton(paused: paused)
            }
        }

        setupMacNotifications()
        setupMenuBarItem()
        refreshPairedUI(paired: pairingHost.isPaired, deviceName: pairingHost.pairedDeviceName)
        pairingHost.startIfPaired()
        startPhoneStatusPolling()
        startClipboardWatcher()
        record("NearDoc opened")
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        if !urls.isEmpty {
            sendFiles(urls)
        }
        sender.reply(toOpenOrPrint: .success)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        phoneStatusTimer?.invalidate()
        phoneStatusTimer = nil
        clipboardWatchTimer?.invalidate()
        clipboardWatchTimer = nil
        process?.terminate()
        process = nil
        wirelessQrPairer?.stop(clearQR: false)
        pairingHost.stop()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Show NearDoc Window", action: #selector(reopenMainWindow), keyEquivalent: "0")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide NearDoc", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit NearDoc", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    @objc private func reopenMainWindow() {
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupMacNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let openAction = UNNotificationAction(identifier: "OPEN_MIRROR", title: "Open Phone Mirror", options: [.foreground])
        let acceptCall = UNNotificationAction(identifier: "ACCEPT_CALL", title: "Accept Call", options: [])
        let declineCall = UNNotificationAction(identifier: "DECLINE_CALL", title: "Decline Call", options: [.destructive])
        let msgCategory = UNNotificationCategory(identifier: "NEARDOC_PHONE_NOTIF", actions: [openAction], intentIdentifiers: [], options: [])
        let callCategory = UNNotificationCategory(identifier: "NEARDOC_INCOMING_CALL", actions: [acceptCall, declineCall, openAction], intentIdentifiers: [], options: [])
        center.setNotificationCategories([msgCategory, callCategory])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, error in
            DispatchQueue.main.async {
                if let error { self?.record("Notification auth error: \(error.localizedDescription)") }
                else { self?.record("macOS Notification Center permission: \(granted ? "granted" : "denied")") }
            }
        }
    }

    private func postMacNotification(appName: String, title: String, body: String, isCall: Bool) {
        let content = UNMutableNotificationContent()
        if isCall {
            content.title = title.isEmpty ? "Incoming Call" : "Incoming Call — \(title)"
            content.body = body.isEmpty ? "Accept or decline from your Mac." : body
            content.categoryIdentifier = "NEARDOC_INCOMING_CALL"
        } else {
            content.title = title.isEmpty ? appName : "\(appName) — \(title)"
            content.body = body
            content.categoryIdentifier = "NEARDOC_PHONE_NOTIF"
        }
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { [weak self] error in
            if let error { DispatchQueue.main.async { self?.record("Mac notification error: \(error.localizedDescription)") } }
        }
        record("Phone notification: \(content.title)")
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch response.actionIdentifier {
            case "ACCEPT_CALL":
                self.acceptCall()
            case "DECLINE_CALL":
                self.declineCall()
            default:
                if let app = self.mirrorApplication {
                    app.activate(options: [.activateAllWindows])
                } else {
                    self.connectWiFi()
                }
            }
        }
        completionHandler()
    }

    private func makeView() -> NSView {
        let root = NSVisualEffectView()
        root.material = .underWindowBackground
        root.blendingMode = .behindWindow
        root.state = .active

        // MARK: Hero Header
        let logo = NSImageView()
        logo.image = logoImage()
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.wantsLayer = true
        logo.layer?.cornerRadius = 11
        logo.layer?.masksToBounds = true

        let title = NSTextField(labelWithString: "NearDoc")
        title.font = .systemFont(ofSize: 23, weight: .bold)

        let tagline = NSTextField(labelWithString: "Private, local-only Mac ↔ Android companion")
        tagline.font = .systemFont(ofSize: 12, weight: .regular)
        tagline.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [title, tagline])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 1

        let brandStack = NSStackView(views: [logo, titleStack])
        brandStack.orientation = .horizontal
        brandStack.alignment = .centerY
        brandStack.spacing = 12

        // Status Pills (top-right)
        pairedPill = PillView()
        pairedDot = NSView()
        pairedDot.wantsLayer = true
        pairedDot.layer?.cornerRadius = 3.5
        pairedDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pairedDot.widthAnchor.constraint(equalToConstant: 7),
            pairedDot.heightAnchor.constraint(equalToConstant: 7)
        ])
        pairedBadge = NSTextField(labelWithString: "ADB Ready · Not Paired")
        pairedBadge.font = .systemFont(ofSize: 11.5, weight: .medium)
        pairedBadge.textColor = .secondaryLabelColor
        let pairedPillStack = NSStackView(views: [pairedDot, pairedBadge])
        pairedPillStack.orientation = .horizontal
        pairedPillStack.alignment = .centerY
        pairedPillStack.spacing = 6
        pairedPillStack.translatesAutoresizingMaskIntoConstraints = false
        pairedPill.addSubview(pairedPillStack)
        NSLayoutConstraint.activate([
            pairedPillStack.leadingAnchor.constraint(equalTo: pairedPill.leadingAnchor, constant: 10),
            pairedPillStack.trailingAnchor.constraint(equalTo: pairedPill.trailingAnchor, constant: -10),
            pairedPillStack.topAnchor.constraint(equalTo: pairedPill.topAnchor, constant: 4),
            pairedPillStack.bottomAnchor.constraint(equalTo: pairedPill.bottomAnchor, constant: -4)
        ])

        phoneStatusPill = PillView()
        phoneStatusPill.pillTint = .systemBlue
        phoneStatusPill.isHidden = true
        let phoneIcon = makeSymbolView("iphone", size: 11.5, weight: .semibold, color: .systemBlue)
        phoneStatusLabel = NSTextField(labelWithString: "")
        phoneStatusLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        phoneStatusLabel.textColor = .labelColor
        let phonePillStack = NSStackView(views: [phoneIcon, phoneStatusLabel])
        phonePillStack.orientation = .horizontal
        phonePillStack.alignment = .centerY
        phonePillStack.spacing = 5
        phonePillStack.translatesAutoresizingMaskIntoConstraints = false
        phoneStatusPill.addSubview(phonePillStack)
        NSLayoutConstraint.activate([
            phonePillStack.leadingAnchor.constraint(equalTo: phoneStatusPill.leadingAnchor, constant: 10),
            phonePillStack.trailingAnchor.constraint(equalTo: phoneStatusPill.trailingAnchor, constant: -10),
            phonePillStack.topAnchor.constraint(equalTo: phoneStatusPill.topAnchor, constant: 4),
            phonePillStack.bottomAnchor.constraint(equalTo: phoneStatusPill.bottomAnchor, constant: -4)
        ])

        let pillsStack = NSStackView(views: [phoneStatusPill, pairedPill])
        pillsStack.orientation = .vertical
        pillsStack.alignment = .trailing
        pillsStack.spacing = 5

        let headerBar = NSView()
        [brandStack, pillsStack].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            headerBar.addSubview($0)
        }
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 46),
            logo.heightAnchor.constraint(equalToConstant: 46),
            brandStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            brandStack.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            pillsStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            pillsStack.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 50)
        ])

        // MARK: Card 1 — Mirroring, Audio & Camera
        let wifi = makeButton("Connect over Wi-Fi", symbol: "wifi", accent: true, action: #selector(connectWiFi))
        let pairWifiQr = makeButton("Pair Wi-Fi QR", symbol: "qrcode", action: #selector(pairWirelessDebuggingQR))
        let pairWifiCode = makeButton("Pair Code", symbol: "key.fill", action: #selector(pairWirelessDebugging))
        let connect = makeButton("USB", symbol: "cable.connector", action: #selector(connectUSB))
        let stop = makeButton("Stop", symbol: "stop.fill", tint: .systemRed, action: #selector(stopMirror))
        let mirrorRow1 = row([wifi, pairWifiQr, pairWifiCode, connect, makeSpacer(), stop])

        let screenshotBtn = makeButton("Screenshot", symbol: "camera.viewfinder", action: #selector(takePhoneScreenshot))
        let recordBtn = makeButton("Record…", symbol: "record.circle", action: #selector(recordMirror))
        let cameraBtn = makeButton("Camera", symbol: "video.fill", action: #selector(cameraPreview))
        cameraFacingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        cameraFacingPopup.addItems(withTitles: ["Front Cam", "Rear Cam"])
        cameraFacingPopup.selectItem(at: UserDefaults.standard.integer(forKey: "neardoc.cameraFacing"))
        cameraFacingPopup.target = self
        cameraFacingPopup.action = #selector(cameraFacingChanged)
        let floatBtn = makeButton("Controls Bar", symbol: "macwindow", action: #selector(openFloatingNavManual))
        let logsBtn = makeButton("Log", symbol: "doc.text", action: #selector(showLog))
        let mirrorRow2 = row([screenshotBtn, recordBtn, cameraBtn, cameraFacingPopup, makeSpacer(), floatBtn, logsBtn])

        qualityPresetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        qualityPresetPopup.addItems(withTitles: ["Quality: Balanced", "Quality: Crisp (1440p)", "Quality: Low-bandwidth"])
        qualityPresetPopup.selectItem(at: UserDefaults.standard.integer(forKey: "neardoc.qualityPreset"))
        qualityPresetPopup.target = self
        qualityPresetPopup.action = #selector(qualityPresetChanged)

        audioForwardCheckbox = NSButton(checkboxWithTitle: "Play audio on Mac", target: self, action: #selector(audioForwardCheckboxChanged))
        let forwardAudioDefault = (UserDefaults.standard.object(forKey: "neardoc.forwardAudio") as? Bool) ?? true
        audioForwardCheckbox.state = forwardAudioDefault ? .on : .off

        screenOffCheckbox = NSButton(checkboxWithTitle: "Keep phone screen off", target: self, action: #selector(screenOffCheckboxChanged))
        screenOffCheckbox.state = UserDefaults.standard.bool(forKey: "neardoc.keepScreenOff") ? .on : .off

        let optionsRow = row([qualityPresetPopup, audioForwardCheckbox, screenOffCheckbox, makeSpacer()])
        optionsRow.spacing = 14

        let mirrorCard = makeCard(
            title: "Mirroring, Audio & Camera",
            symbol: "display",
            tint: .systemBlue,
            content: [mirrorRow1, mirrorRow2, makeDivider(), optionsRow]
        )

        // MARK: Card 2 — Phone Navigation & Calls
        let backBtn = makeButton("Back", symbol: "chevron.left", action: #selector(sendBackKey))
        let homeBtn = makeButton("Home", symbol: "circle", action: #selector(sendHomeKey))
        let recentsBtn = makeButton("Recents", symbol: "square.on.square", action: #selector(sendRecentsKey))
        let powerBtn = makeButton("Wake / Sleep", symbol: "power", action: #selector(sendPowerKey))
        let navButtonRow = makeLabeledRow("System", views: [backBtn, homeBtn, recentsBtn, powerBtn])

        let swipeBackBtn = makeButton("Swipe Back", symbol: "arrow.right", action: #selector(swipeBackGesture))
        let swipeHomeBtn = makeButton("Swipe Home", symbol: "arrow.up", action: #selector(swipeHomeGesture))
        let swipeRecentsBtn = makeButton("Hold Recents", symbol: "rectangle.stack", action: #selector(swipeRecentsGesture))
        let swipeCloseBtn = makeButton("Close App", symbol: "xmark.circle", action: #selector(swipeCloseAppGesture))
        let navGestureRow = makeLabeledRow("Gestures", views: [swipeBackBtn, swipeHomeBtn, swipeRecentsBtn, swipeCloseBtn])

        let notifsBtn = makeButton("Notifications", symbol: "bell.fill", action: #selector(openNotifications))
        let panelBtn = makeButton("Quick Panel", symbol: "slider.horizontal.3", action: #selector(openQuickPanel))
        let answerBtn = makeButton("Answer", symbol: "phone.fill", tint: .systemGreen, action: #selector(acceptCall))
        let declineBtn = makeButton("Decline / End", symbol: "phone.down.fill", tint: .systemRed, action: #selector(declineCall))
        let shadeRow = makeLabeledRow("Calls & UI", views: [notifsBtn, panelBtn, answerBtn, declineBtn])

        let navHint = NSTextField(wrappingLabelWithString: "Drop Mac files onto mirror to send  ·  Two-finger click = Back  ·  ⌥H = Home  ·  ⌥S = Recents  ·  ⌥O = Screen Off  ·  ⌘V = Paste")
        navHint.font = .systemFont(ofSize: 11)
        navHint.textColor = .tertiaryLabelColor
        navHint.maximumNumberOfLines = 2

        let navCard = makeCard(
            title: "Phone Navigation & Calls",
            symbol: "hand.tap.fill",
            tint: .systemIndigo,
            content: [navButtonRow, navGestureRow, shadeRow, navHint]
        )

        // MARK: Card 3 — Files, Clipboard & Wi-Fi Bridge
        let phoneFilesBtn = makeButton("Phone Files", symbol: "folder.fill", action: #selector(openPhoneFilesPanel))
        phoneFilesBtn.toolTip = "Browse phone folders and drag files to your Mac"
        sendFileButton = makeButton("Send File…", symbol: "paperplane.fill", action: #selector(sendFileToPhone))
        let openReceived = makeButton("Received Folder", symbol: "tray.and.arrow.down.fill", action: #selector(openReceivedFolder))

        pauseTransferButton = makeButton("Pause", symbol: "pause.fill", action: #selector(togglePauseMacTransfer))
        pauseTransferButton.isEnabled = false
        stopTransferButton = makeButton("Stop", symbol: "stop.fill", tint: .systemRed, action: #selector(stopMacTransfer))
        stopTransferButton.isEnabled = false
        let transferRow = row([phoneFilesBtn, sendFileButton, openReceived, makeSpacer(), pauseTransferButton, stopTransferButton])

        sendClipboardButton = makeButton("Sync Clipboard", symbol: "doc.on.clipboard", action: #selector(sendClipboardToPhone))
        let pairQR = makeButton("Pair with QR", symbol: "qrcode.viewfinder", action: #selector(beginPairingQR))
        unpairButton = makeButton("Unpair", symbol: "xmark.circle", action: #selector(unpairPhone))
        autoClipboardCheckbox = NSButton(checkboxWithTitle: "Auto-sync Mac clipboard", target: self, action: #selector(autoClipboardChanged))
        autoClipboardCheckbox.state = UserDefaults.standard.bool(forKey: "neardoc.autoClipboard") ? .on : .off
        let pairRow = row([sendClipboardButton, pairQR, unpairButton, makeSpacer(), autoClipboardCheckbox])

        let transferCard = makeCard(
            title: "Files, Clipboard & Wi-Fi Bridge",
            symbol: "arrow.left.arrow.right.circle.fill",
            tint: .systemTeal,
            content: [transferRow, makeDivider(), pairRow]
        )

        let cardsStack = NSStackView(views: [mirrorCard, navCard, transferCard])
        cardsStack.orientation = .vertical
        cardsStack.alignment = .width
        cardsStack.spacing = 12

        // MARK: Right Column — White-Backed QR Card (shown only while pairing)
        qrView = NSImageView()
        qrView.imageScaling = .scaleProportionallyUpOrDown
        qrView.translatesAutoresizingMaskIntoConstraints = false

        let qrWhiteFrame = NSView()
        qrWhiteFrame.wantsLayer = true
        qrWhiteFrame.layer?.backgroundColor = NSColor.white.cgColor
        qrWhiteFrame.layer?.cornerRadius = 12
        qrWhiteFrame.translatesAutoresizingMaskIntoConstraints = false
        qrWhiteFrame.addSubview(qrView)
        NSLayoutConstraint.activate([
            qrView.leadingAnchor.constraint(equalTo: qrWhiteFrame.leadingAnchor, constant: 10),
            qrView.trailingAnchor.constraint(equalTo: qrWhiteFrame.trailingAnchor, constant: -10),
            qrView.topAnchor.constraint(equalTo: qrWhiteFrame.topAnchor, constant: 10),
            qrView.bottomAnchor.constraint(equalTo: qrWhiteFrame.bottomAnchor, constant: -10),
            qrView.widthAnchor.constraint(equalToConstant: 176),
            qrView.heightAnchor.constraint(equalToConstant: 176)
        ])

        qrHint = NSTextField(wrappingLabelWithString: "Scan with NearDoc on your phone. Keep both devices on the same Wi-Fi.")
        qrHint.alignment = .center
        qrHint.font = .systemFont(ofSize: 11.5)
        qrHint.textColor = .secondaryLabelColor
        qrHint.maximumNumberOfLines = 4

        let qrDismissBtn = makeButton("Hide QR", symbol: "xmark", action: #selector(dismissQRCard))
        qrDismissBtn.controlSize = .small

        let qrInnerStack = NSStackView(views: [qrWhiteFrame, qrHint, qrDismissBtn])
        qrInnerStack.orientation = .vertical
        qrInnerStack.alignment = .centerX
        qrInnerStack.spacing = 10

        qrCard = makeCard(
            title: "Scan to Pair",
            symbol: "qrcode",
            tint: .systemBlue,
            content: [qrInnerStack]
        )
        qrCard.isHidden = true
        qrCard.widthAnchor.constraint(equalToConstant: 228).isActive = true

        let contentRow = NSStackView(views: [cardsStack, qrCard])
        contentRow.orientation = .horizontal
        contentRow.alignment = .top
        contentRow.spacing = 14

        // MARK: Recessed Bottom Status Bar
        let statusStrip = CardView()
        statusStrip.cornerRadius = 10
        statusStrip.fillAlpha = 0.42
        statusStrip.borderAlpha = 0.25
        let statusIcon = makeSymbolView("info.circle.fill", size: 13, weight: .medium, color: .secondaryLabelColor)
        status = NSTextField(wrappingLabelWithString: "Ready. Start Wi-Fi or USB mirroring, or drop files onto the NearDoc Dock icon.")
        status.maximumNumberOfLines = 2
        status.font = .systemFont(ofSize: 12.5)
        status.textColor = .labelColor
        let statusStack = NSStackView(views: [statusIcon, status])
        statusStack.orientation = .horizontal
        statusStack.alignment = .centerY
        statusStack.spacing = 8
        statusStack.translatesAutoresizingMaskIntoConstraints = false
        statusStrip.addSubview(statusStack)
        NSLayoutConstraint.activate([
            statusStack.leadingAnchor.constraint(equalTo: statusStrip.leadingAnchor, constant: 12),
            statusStack.trailingAnchor.constraint(equalTo: statusStrip.trailingAnchor, constant: -12),
            statusStack.topAnchor.constraint(equalTo: statusStrip.topAnchor, constant: 9),
            statusStack.bottomAnchor.constraint(equalTo: statusStrip.bottomAnchor, constant: -9)
        ])

        [headerBar, contentRow, statusStrip].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }

        NSLayoutConstraint.activate([
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            headerBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 34),

            contentRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            contentRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            contentRow.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 14),

            statusStrip.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            statusStrip.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            statusStrip.topAnchor.constraint(greaterThanOrEqualTo: contentRow.bottomAnchor, constant: 12),
            statusStrip.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18)
        ])
        return root
    }

    private func makeSymbolView(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSImageView {
        let view = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        view.contentTintColor = color
        view.setContentHuggingPriority(.required, for: .horizontal)
        return view
    }

    private func makeCard(title: String, symbol: String, tint: NSColor, content: [NSView]) -> CardView {
        let card = CardView()
        let icon = makeSymbolView(symbol, size: 13, weight: .semibold, color: tint)
        let headerLabel = NSTextField(labelWithString: title)
        headerLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        headerLabel.textColor = .labelColor

        let headerStack = NSStackView(views: [icon, headerLabel, makeSpacer()])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 7

        let bodyStack = NSStackView(views: [headerStack] + content)
        bodyStack.orientation = .vertical
        bodyStack.alignment = .width
        bodyStack.spacing = 10
        bodyStack.setCustomSpacing(11, after: headerStack)
        bodyStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(bodyStack)

        NSLayoutConstraint.activate([
            bodyStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            bodyStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            bodyStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 13),
            bodyStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -13)
        ])
        return card
    }

    private func makeDivider() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.28).cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    private func makeSpacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return spacer
    }

    private func makeLabeledRow(_ label: String, views: [NSView]) -> NSStackView {
        let caption = NSTextField(labelWithString: label)
        caption.font = .systemFont(ofSize: 11, weight: .medium)
        caption.textColor = .tertiaryLabelColor
        caption.alignment = .right
        caption.translatesAutoresizingMaskIntoConstraints = false
        caption.widthAnchor.constraint(equalToConstant: 58).isActive = true

        let stack = NSStackView(views: [caption] + views + [makeSpacer()])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func makeButton(_ title: String, symbol: String? = nil, tint: NSColor? = nil, accent: Bool = false, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .rounded
        if let symbol {
            let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(cfg)
            btn.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            btn.imageHugsTitle = true
        }
        if accent {
            btn.bezelColor = .controlAccentColor
        } else if let tint {
            btn.contentTintColor = tint
        }
        return btn
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    private func updatePauseButton(paused: Bool) {
        pauseTransferButton.title = paused ? "Resume" : "Pause"
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        pauseTransferButton.image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    }

    private func updateFloatingAudioButton() {
        guard let btn = navAudioButton else { return }
        let on = (audioForwardCheckbox?.state == .on)
        let label = on ? "Audio" : "Muted"
        btn.title = navCompactIcons ? "" : label
        btn.imagePosition = navCompactIcons ? .imageOnly : .imageLeading
        btn.toolTip = on ? "Mute Mac Audio" : "Play Phone Audio on Mac"
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        btn.image = NSImage(systemSymbolName: on ? "speaker.wave.2.fill" : "speaker.slash.fill", accessibilityDescription: label)?.withSymbolConfiguration(cfg)
        btn.contentTintColor = on ? nil : .secondaryLabelColor
    }

    private func updateFloatingScreenOffButton() {
        guard let btn = navScreenOffButton else { return }
        let on = (screenOffCheckbox?.state == .on)
        let label = on ? "Screen Off" : "Screen On"
        btn.title = navCompactIcons ? "" : label
        btn.imagePosition = navCompactIcons ? .imageOnly : .imageLeading
        btn.toolTip = on ? "Phone screen kept off (click to wake)" : "Keep phone screen off while mirroring"
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        btn.image = NSImage(systemSymbolName: on ? "moon.fill" : "sun.max.fill", accessibilityDescription: label)?.withSymbolConfiguration(cfg)
        btn.contentTintColor = on ? .systemIndigo : nil
    }

    private func setQRVisible(_ visible: Bool, image: NSImage? = nil, hint: String? = nil) {
        if let image { qrView.image = image } else if !visible { qrView.image = nil }
        if let hint { qrHint.stringValue = hint }
        let wasHidden = qrCard.isHidden
        qrCard.isHidden = !visible
        if wasHidden == visible, let win = window {
            var frame = win.frame
            let targetWidth = visible ? qrExpandedWindowWidth : defaultWindowWidth
            if abs(frame.size.width - targetWidth) > 1 {
                frame.size.width = targetWidth
                win.setFrame(frame, display: true, animate: true)
            }
        }
    }

    @objc private func dismissQRCard() {
        wirelessQrPairer?.stop(clearQR: false)
        setQRVisible(false)
    }

    private func refreshPairedUI(paired: Bool, deviceName: String) {
        // Send file & clipboard work via ADB (USB/Wi-Fi) even without QR pairing, so keep them enabled!
        sendFileButton.isEnabled = true
        sendClipboardButton.isEnabled = true
        unpairButton.isEnabled = paired
        if paired {
            let label = deviceName.isEmpty ? "Android Phone" : deviceName
            pairedBadge.stringValue = "Wi-Fi Paired · \(label)"
            pairedBadge.textColor = .systemGreen
            pairedDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            pairedPill.pillTint = .systemGreen
        } else {
            pairedBadge.stringValue = "ADB Ready · Not Paired"
            pairedBadge.textColor = .secondaryLabelColor
            pairedDot.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
            pairedPill.pillTint = .secondaryLabelColor
        }
    }

    private func logoImage() -> NSImage? {
        guard let path = Bundle.main.path(forResource: "NearDocLogo", ofType: "png") else { return nil }
        return NSImage(contentsOfFile: path)
    }

    private func makeQRCode(_ value: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(value.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 200, height: 200))
    }

    // MARK: - ADB Device Resolution & Phone Navigation

    private func toolEnvironment() -> [String: String] {
        ToolLocator.environment()
    }

    private func activeAdbSerial() -> String? {
        guard let listed = try? run(ToolLocator.adbPath(), ["devices"]) else { return nil }
        let rows = listed.components(separatedBy: .newlines)
            .filter { $0.contains("\tdevice") && !$0.hasPrefix("List of") }
            .compactMap { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) }
        // Prefer USB if plugged in, otherwise Wi-Fi serial.
        return rows.first(where: { !$0.contains(":") }) ?? rows.first
    }

    private func sendKeyEvent(_ keycode: Int, label: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let serial = self.activeAdbSerial() else {
                DispatchQueue.main.async { self.status.stringValue = "No USB or Wi-Fi ADB phone connected for \(label)." }
                return
            }
            do {
                _ = try self.run(ToolLocator.adbPath(), ["-s", serial, "shell", "input", "keyevent", "\(keycode)"])
                DispatchQueue.main.async {
                    self.status.stringValue = "Sent \(label) to phone (\(serial))."
                    self.record("Keyevent \(label) (\(keycode)) -> \(serial)")
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.stringValue = "\(label) failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func screenSize(for serial: String) -> (Int, Int) {
        if let output = try? run(ToolLocator.adbPath(), ["-s", serial, "shell", "wm", "size"]),
           let match = output.range(of: "\\d+x\\d+", options: .regularExpression) {
            let dims = String(output[match]).split(separator: "x").compactMap { Int($0) }
            if dims.count == 2, dims[0] > 0, dims[1] > 0 { return (dims[0], dims[1]) }
        }
        return (1080, 2340)
    }

    private func sendSwipe(label: String, compute: @escaping (Int, Int) -> (Int, Int, Int, Int, Int)) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let serial = self.activeAdbSerial() else {
                DispatchQueue.main.async { self.status.stringValue = "No USB or Wi-Fi ADB phone connected for \(label)." }
                return
            }
            let (w, h) = self.screenSize(for: serial)
            let (x1, y1, x2, y2, ms) = compute(w, h)
            do {
                _ = try self.run(ToolLocator.adbPath(), ["-s", serial, "shell", "input", "swipe", "\(x1)", "\(y1)", "\(x2)", "\(y2)", "\(ms)"])
                DispatchQueue.main.async {
                    self.status.stringValue = "Performed \(label) gesture on phone (\(serial))."
                    self.record("Swipe \(label): (\(x1),\(y1))->(\(x2),\(y2)) in \(ms)ms")
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.stringValue = "\(label) failed: \(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func sendBackKey() { sendKeyEvent(4, label: "Back") }
    @objc private func sendHomeKey() { sendKeyEvent(3, label: "Home") }
    @objc private func sendRecentsKey() { sendKeyEvent(187, label: "Recents") }
    @objc private func sendPowerKey() { sendKeyEvent(26, label: "Wake / Sleep") }
    @objc private func sendVolumeUp() { sendKeyEvent(24, label: "Volume Up") }
    @objc private func sendVolumeDown() { sendKeyEvent(25, label: "Volume Down") }
    @objc private func acceptCall() { sendKeyEvent(5, label: "Accept Call") }
    @objc private func declineCall() { sendKeyEvent(6, label: "Decline / End Call") }

    @objc private func swipeBackGesture() {
        sendSwipe(label: "Swipe Back") { w, h in (12, h / 2, Int(Double(w) * 0.42), h / 2, 180) }
    }
    @objc private func swipeHomeGesture() {
        sendSwipe(label: "Swipe Home") { w, h in (w / 2, h - 18, w / 2, Int(Double(h) * 0.65), 180) }
    }
    @objc private func swipeRecentsGesture() {
        sendSwipe(label: "Hold Recents") { w, h in (w / 2, h - 18, w / 2, Int(Double(h) * 0.56), 650) }
    }
    @objc private func swipeCloseAppGesture() {
        sendSwipe(label: "Swipe Up (Close App)") { w, h in (w / 2, Int(Double(h) * 0.65), w / 2, Int(Double(h) * 0.14), 180) }
    }

    private func runStatusBar(_ subcommand: String, label: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let serial = self.activeAdbSerial() else {
                DispatchQueue.main.async { self.status.stringValue = "No USB or Wi-Fi ADB phone connected for \(label)." }
                return
            }
            do {
                _ = try self.run(ToolLocator.adbPath(), ["-s", serial, "shell", "cmd", "statusbar", subcommand])
                DispatchQueue.main.async {
                    self.status.stringValue = "Opened \(label) on phone (\(serial))."
                    self.record("StatusBar \(subcommand) -> \(serial)")
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.stringValue = "\(label) failed: \(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func openNotifications() { runStatusBar("expand-notifications", label: "Notifications") }
    @objc private func openQuickPanel() { runStatusBar("expand-settings", label: "Quick Panel") }
    @objc private func collapseShade() { runStatusBar("collapse", label: "Close Shade") }

    // MARK: - QR Pairing, Files & Clipboard

    @objc private func beginPairingQR() {
        setQRVisible(true, image: nil, hint: "Starting private pairing listener…")
        status.stringValue = "Starting a private pairing listener…"
        do { try pairingHost.beginPairing() }
        catch {
            setQRVisible(false)
            status.stringValue = "Could not start QR pairing: \(error.localizedDescription)"
            record("QR pairing failed: \(error.localizedDescription)")
        }
    }

    @objc private func unpairPhone() {
        pairingHost.unpair()
    }

    @objc private func togglePauseMacTransfer() {
        if let proc = activePushProcess, proc.isRunning {
            pushPaused.toggle()
            kill(proc.processIdentifier, pushPaused ? SIGSTOP : SIGCONT)
            updatePauseButton(paused: pushPaused)
            status.stringValue = pushPaused ? "File transfer paused. Click Resume to continue." : "Resuming file transfer…"
            return
        }
        let paused = pairingHost.togglePauseTransfer()
        updatePauseButton(paused: paused)
    }

    @objc private func stopMacTransfer() {
        pushCancelled = true
        if let proc = activePushProcess, proc.isRunning {
            if pushPaused { kill(proc.processIdentifier, SIGCONT) }
            proc.terminate()
        }
        pushPaused = false
        pairingHost.stopActiveTransfer()
        updatePauseButton(paused: false)
        pauseTransferButton.isEnabled = false
        stopTransferButton.isEnabled = false
        status.stringValue = "File transfer stopped."
    }

    private func runAdbPush(_ serial: String, localPath: String, remotePath: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ToolLocator.adbPath())
        proc.arguments = ["-s", serial, "push", localPath, remotePath]
        proc.environment = toolEnvironment()
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        activePushProcess = proc
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        activePushProcess = nil
        if pushCancelled {
            throw NSError(domain: "NearDoc", code: -1, userInfo: [NSLocalizedDescriptionKey: "Transfer stopped by user."])
        }
        guard proc.terminationStatus == 0 else {
            let msg = String(data: data, encoding: .utf8) ?? "adb push failed"
            throw NSError(domain: "NearDoc", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    @objc private func sendFileToPhone() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Send to Phone"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        sendFiles(panel.urls)
    }

    private func sendFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if activePushProcess?.isRunning == true {
            status.stringValue = "A file transfer is already in progress. Pause or stop it first."
            return
        }

        // Fast path: push immediately over ADB (works over USB or Wi-Fi even if Android app is closed!)
        if let serial = activeAdbSerial() {
            pushCancelled = false
            pushPaused = false
            updatePauseButton(paused: false)
            pauseTransferButton.isEnabled = true
            stopTransferButton.isEnabled = true
            status.stringValue = "Sending \(urls.count) file(s) to phone Downloads/NearDoc…"
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                do {
                    _ = try self.run(ToolLocator.adbPath(), ["-s", serial, "shell", "mkdir", "-p", "/sdcard/Download/NearDoc"])
                    var sentNames: [String] = []
                    for (idx, url) in urls.enumerated() {
                        if self.pushCancelled { break }
                        let name = url.lastPathComponent
                        DispatchQueue.main.async {
                            self.status.stringValue = "Sending (\(idx + 1)/\(urls.count)): \(name)…"
                        }
                        let remotePath = "/sdcard/Download/NearDoc/\(name)"
                        try self.runAdbPush(serial, localPath: url.path, remotePath: remotePath)
                        let encodedPath = remotePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? remotePath
                        let shellSafeURI = "file://\(encodedPath)".replacingOccurrences(of: "'", with: "'\\''")
                        _ = try? self.run(ToolLocator.adbPath(), ["-s", serial, "shell", "am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d '\(shellSafeURI)'"])
                        sentNames.append(name)
                    }
                    let summary = sentNames.joined(separator: ", ")
                    DispatchQueue.main.async {
                        self.updatePauseButton(paused: false)
                        self.pauseTransferButton.isEnabled = false
                        self.stopTransferButton.isEnabled = false
                        if !self.pushCancelled {
                            self.status.stringValue = "Sent to phone Downloads/NearDoc: \(summary)"
                            self.record("ADB pushed \(sentNames.count) file(s) to \(serial): \(summary)")
                        }
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.updatePauseButton(paused: false)
                        self.pauseTransferButton.isEnabled = false
                        self.stopTransferButton.isEnabled = false
                        self.status.stringValue = self.pushCancelled ? "File transfer stopped." : "File transfer failed: \(error.localizedDescription)"
                        self.record("ADB push ended: \(error.localizedDescription)")
                    }
                }
            }
            return
        }

        // Fallback: Wi-Fi QR bridge queue
        guard pairingHost.isPaired else {
            status.stringValue = "Connect your Android phone via USB/Wi-Fi mirroring or pair with QR first."
            return
        }
        let count = pairingHost.queueFilesForPhone(urls)
        if count > 0 {
            let names = urls.map(\.lastPathComponent).joined(separator: ", ")
            status.stringValue = "Queued \(count) file(s) for Wi-Fi transfer: \(names). Open the companion app on your phone to receive."
            record("Queued \(count) file(s) for phone: \(names)")
        }
    }

    @objc private func sendClipboardToPhone() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            status.stringValue = "Mac clipboard has no text to send."
            return
        }
        var queued = false
        if pairingHost.isPaired {
            queued = pairingHost.queueClipboardForPhone(text)
        }
        if process?.isRunning == true {
            status.stringValue = "Clipboard ready (\(text.count) chars). Press Cmd+V inside the phone mirror window to paste, or open the phone app."
        } else if queued {
            status.stringValue = "Queued Mac clipboard (\(text.count) chars). Open the phone app (or tap Get Mac clipboard)."
        } else {
            status.stringValue = "Start mirroring (then press Cmd+V in the mirror) or pair with QR to sync clipboard."
        }
        record("Prepared Mac clipboard (\(text.count) chars) for phone")
    }

    @objc private func openReceivedFolder() {
        let folder = pairingHost.receivedFilesDirectory()
        NSWorkspace.shared.open(folder)
    }

    @objc private func openPhoneFilesPanel() {
        if phoneFilesPanel == nil {
            phoneFilesPanel = PhoneFilesPanel(
                activeSerialProvider: { [weak self] in self?.activeAdbSerial() },
                runAdb: { [weak self] args in
                    guard let self else { return "" }
                    return try self.run(ToolLocator.adbPath(), args)
                },
                adbEnvProvider: { [weak self] in self?.toolEnvironment() ?? [:] },
                receivedDirProvider: { [weak self] in
                    self?.pairingHost.receivedFilesDirectory()
                        ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
                }
            )
        }
        phoneFilesPanel?.show()
    }

    @objc private func audioForwardCheckboxChanged() {
        let forwardAudio = (audioForwardCheckbox.state == .on)
        UserDefaults.standard.set(forwardAudio, forKey: "neardoc.forwardAudio")
        updateFloatingAudioButton()
        if process?.isRunning == true, let mode = lastMirrorMode {
            status.stringValue = forwardAudio ? "Routing phone audio to Mac speakers…" : "Switching audio back to phone…"
            if mode == "wifi" { connectWiFi() } else { connectUSB() }
        } else {
            status.stringValue = forwardAudio ? "Phone audio will play on Mac speakers when mirroring." : "Phone audio forwarding disabled."
        }
    }

    @objc private func toggleFloatingAudio() {
        audioForwardCheckbox.state = (audioForwardCheckbox.state == .on) ? .off : .on
        audioForwardCheckboxChanged()
    }

    @objc private func screenOffCheckboxChanged() {
        let keepOff = (screenOffCheckbox.state == .on)
        UserDefaults.standard.set(keepOff, forKey: "neardoc.keepScreenOff")
        updateFloatingScreenOffButton()
        if process?.isRunning == true, let mode = lastMirrorMode {
            status.stringValue = keepOff ? "Applying screen-off mode…" : "Turning phone screen back on…"
            if mode == "wifi" { connectWiFi() } else { connectUSB() }
        }
    }

    @objc private func toggleFloatingScreenOff() {
        screenOffCheckbox.state = (screenOffCheckbox.state == .on) ? .off : .on
        screenOffCheckboxChanged()
    }

    @objc private func qualityPresetChanged() {
        let idx = qualityPresetPopup.indexOfSelectedItem
        UserDefaults.standard.set(idx, forKey: "neardoc.qualityPreset")
        if process?.isRunning == true, let mode = lastMirrorMode {
            status.stringValue = "Applying \(qualityPresetPopup.titleOfSelectedItem ?? "quality preset")…"
            if mode == "wifi" { connectWiFi() } else { connectUSB() }
        }
    }

    @objc private func cameraFacingChanged() {
        UserDefaults.standard.set(cameraFacingPopup.indexOfSelectedItem, forKey: "neardoc.cameraFacing")
    }

    @objc private func autoClipboardChanged() {
        let enabled = (autoClipboardCheckbox.state == .on)
        UserDefaults.standard.set(enabled, forKey: "neardoc.autoClipboard")
        lastPasteboardChangeCount = NSPasteboard.general.changeCount
        status.stringValue = enabled ? "Auto-sync enabled: copied Mac text will queue for your phone automatically." : "Auto-sync Mac clipboard turned off."
    }

    private func mirrorVideoFlags(isWifi: Bool) -> [String] {
        let preset = qualityPresetPopup?.indexOfSelectedItem ?? 0
        switch preset {
        case 1: // Crisp (1440p)
            return ["--max-size=1440", "--video-bit-rate=\(isWifi ? "6M" : "12M")", "--max-fps=60", "--video-codec=h264"]
        case 2: // Low-bandwidth
            return ["--max-size=720", "--video-bit-rate=2M", "--max-fps=30", "--video-codec=h264"]
        default: // Balanced
            return isWifi
                ? ["--max-size=1024", "--video-bit-rate=3M", "--max-fps=45", "--video-codec=h264"]
                : ["--max-size=1280", "--video-bit-rate=8M", "--max-fps=60", "--video-codec=h264"]
        }
    }

    private func deviceAndroidSdk(serial: String?) -> Int {
        var args: [String] = []
        if let serial, !serial.isEmpty { args += ["-s", serial] }
        args += ["shell", "getprop", "ro.build.version.sdk"]
        guard let out = try? run(ToolLocator.adbPath(), args), let sdk = Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return 34 // Assume modern Android if property cannot be queried
        }
        return sdk
    }

    private func mirrorAudioFlags(isWifi: Bool, serial: String? = nil) -> [String] {
        guard audioForwardCheckbox?.state == .on else {
            return ["--no-audio"]
        }
        // scrcpy audio forwarding requires Android 11+ (API 30); gracefully disable on Android 10 and older.
        if deviceAndroidSdk(serial: serial) < 30 {
            return ["--no-audio"]
        }
        if isWifi {
            // Over Wi-Fi, AAC at 128K with a 350ms jitter buffer and SDL's native output buffer
            // prevents packet-retransmission underflows and resampling pitch distortion.
            return ["--audio-source=output", "--audio-codec=aac", "--audio-bit-rate=128K", "--audio-buffer=350"]
        }
        return ["--audio-source=output", "--audio-codec=opus", "--audio-bit-rate=192K", "--audio-buffer=150"]
    }

    private func mirrorConvenienceFlags() -> [String] {
        var flags = ["--stay-awake", "--push-target=/sdcard/Download/NearDoc/"]
        if screenOffCheckbox?.state == .on {
            flags.append("--turn-screen-off")
            flags.append("--no-power-on")
        }
        return flags
    }

    // MARK: - Menu Bar, Live Phone Status, Auto Clipboard & Screenshot

    private func setupMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            if let img = NSImage(systemSymbolName: "iphone.radiowaves.left.and.right", accessibilityDescription: "NearDoc") {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "NearDoc"
            }
            btn.toolTip = "NearDoc"
        }
        let menu = NSMenu()
        let statusLine = NSMenuItem(title: "NearDoc · Ready", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menuStatusLine = statusLine
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show NearDoc Window", action: #selector(reopenMainWindow), keyEquivalent: "")
        menu.addItem(withTitle: "Connect over Wi-Fi", action: #selector(connectWiFi), keyEquivalent: "")
        menu.addItem(withTitle: "Connect over USB", action: #selector(connectUSB), keyEquivalent: "")
        menu.addItem(withTitle: "Stop Mirroring", action: #selector(stopMirror), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Take Phone Screenshot → Mac", action: #selector(takePhoneScreenshot), keyEquivalent: "")
        menu.addItem(withTitle: "Sync Mac Clipboard", action: #selector(sendClipboardToPhone), keyEquivalent: "")
        menu.addItem(withTitle: "Send File to Phone…", action: #selector(sendFileToPhone), keyEquivalent: "")
        menu.addItem(withTitle: "Open Received Folder", action: #selector(openReceivedFolder), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit NearDoc", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func startPhoneStatusPolling() {
        pollPhoneStatus()
        phoneStatusTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: true) { [weak self] _ in
            self?.pollPhoneStatus()
        }
    }

    private func pollPhoneStatus() {
        // Avoid running dumpsys over wireless ADB while a Wi-Fi mirror is streaming audio.
        if process?.isRunning == true && lastMirrorMode == "wifi" { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            guard let serial = self.activeAdbSerial() else {
                DispatchQueue.main.async {
                    self.phoneStatusLabel?.stringValue = ""
                    self.phoneStatusPill?.isHidden = true
                    let pairedText = self.pairingHost.isPaired ? "Paired (\(self.pairingHost.pairedDeviceName))" : "Not connected"
                    self.menuStatusLine?.title = "NearDoc · \(pairedText)"
                }
                return
            }
            let cmd = "dumpsys battery | grep -E 'level:|status:'; df -h /data | tail -n 1"
            guard let out = try? self.run(ToolLocator.adbPath(), ["-s", serial, "shell", cmd]) else { return }
            var level = -1
            var charging = false
            var avail = ""
            for raw in out.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("level:") {
                    level = Int(line.replacingOccurrences(of: "level:", with: "").trimmingCharacters(in: .whitespaces)) ?? -1
                } else if line.hasPrefix("status:") {
                    let st = Int(line.replacingOccurrences(of: "status:", with: "").trimmingCharacters(in: .whitespaces)) ?? 0
                    charging = (st == 2 || st == 5)
                } else if line.contains("/data") || line.contains("G ") || line.contains("M ") {
                    let cols = line.split(whereSeparator: \.isWhitespace).map(String.init)
                    if cols.count >= 4 { avail = cols[3] }
                }
            }
            var parts: [String] = []
            if level >= 0 {
                parts.append("\(charging ? "⚡" : "🔋") \(level)%")
            }
            if !avail.isEmpty {
                parts.append("\(avail) free")
            }
            parts.append(serial.contains(":") ? "Wi-Fi" : "USB")
            let summary = parts.joined(separator: " · ")
            DispatchQueue.main.async {
                self.phoneStatusLabel?.stringValue = summary
                self.phoneStatusPill?.isHidden = summary.isEmpty
                self.menuStatusLine?.title = "Phone: \(summary)"
            }
        }
    }

    private func startClipboardWatcher() {
        lastPasteboardChangeCount = NSPasteboard.general.changeCount
        clipboardWatchTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.checkMacClipboardChanged()
        }
    }

    private func checkMacClipboardChanged() {
        guard autoClipboardCheckbox?.state == .on, pairingHost.isPaired else { return }
        let currentCount = NSPasteboard.general.changeCount
        guard currentCount != lastPasteboardChangeCount else { return }
        lastPasteboardChangeCount = currentCount
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.isEmpty,
              text != lastReceivedPhoneClip else { return }
        if pairingHost.queueClipboardForPhone(text) {
            record("Auto-queued Mac clipboard (\(text.count) chars) for phone")
        }
    }

    @objc private func takePhoneScreenshot() {
        status.stringValue = "Capturing phone screenshot…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let serial = self.activeAdbSerial() else {
                DispatchQueue.main.async { self.status.stringValue = "No USB or Wi-Fi ADB phone connected for screenshot." }
                return
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ToolLocator.adbPath())
            proc.arguments = ["-s", serial, "exec-out", "screencap", "-p"]
            proc.environment = self.toolEnvironment()
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            do {
                try proc.run()
                let pngData = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0, pngData.count > 64, let image = NSImage(data: pngData) else {
                    DispatchQueue.main.async { self.status.stringValue = "Screenshot failed (ensure phone is unlocked)." }
                    return
                }
                let fmt = DateFormatter()
                fmt.dateFormat = "yyyyMMdd-HHmmss"
                let fileName = "NearDoc-Screenshot-\(fmt.string(from: Date())).png"
                let dest = self.pairingHost.receivedFilesDirectory().appendingPathComponent(fileName)
                try pngData.write(to: dest)
                DispatchQueue.main.async {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    self.lastPasteboardChangeCount = NSPasteboard.general.changeCount
                    self.status.stringValue = "Screenshot copied to Mac clipboard & saved to Downloads/NearDoc/\(fileName)."
                    self.record("Saved screenshot: \(dest.path)")
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.stringValue = "Screenshot failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Screen Mirroring, Recording & Camera

    @objc private func recordMirror() {
        guard process == nil else { status.stringValue = "Stop the current session before starting a recording."; return }
        guard let serial = activeAdbSerial() else {
            status.stringValue = "No USB or Wi-Fi ADB phone connected to record."
            return
        }
        let panel = NSSavePanel(); panel.nameFieldStringValue = "NearDoc-Recording.mp4"; panel.allowedContentTypes = [.mpeg4Movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        launchScrcpy(
            ["-s", serial, "--max-size=1024", "--video-bit-rate=6M", "--max-fps=60", "--video-codec=h264", "--mouse=sdk", "--keyboard=sdk", "--record", url.path] + mirrorAudioFlags(isWifi: serial.contains(":")),
            statusText: "Recording your phone screen to \(url.lastPathComponent)…",
            endLabel: "Recording ended"
        )
    }

    @objc private func cameraPreview() {
        mirrorSessionToken += 1
        let token = mirrorSessionToken
        let oldProcess = self.process
        oldProcess?.terminationHandler = nil
        self.process = nil
        self.mirrorApplication = nil
        let facing = (cameraFacingPopup?.indexOfSelectedItem == 1) ? "back" : "front"
        status.stringValue = "Opening \(facing) phone camera preview…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.stopAllMirrorSessionsAndWait(oldProcess)
            guard let serial = self.activeAdbSerial() else {
                DispatchQueue.main.async {
                    guard token == self.mirrorSessionToken else { return }
                    self.status.stringValue = "No USB or Wi-Fi ADB phone connected for camera preview."
                }
                return
            }
            if self.deviceAndroidSdk(serial: serial) < 31 {
                DispatchQueue.main.async {
                    guard token == self.mirrorSessionToken else { return }
                    self.status.stringValue = "Phone camera preview requires Android 12 or newer."
                }
                return
            }
            DispatchQueue.main.async {
                guard token == self.mirrorSessionToken else { return }
                // Camera mode works over USB or Wi-Fi, uses --camera-size (not --max-size), and must NOT pass control flags.
                self.launchScrcpy(
                    ["-s", serial, "--video-source=camera", "--camera-facing=\(facing)", "--camera-size=1280x720", "--no-audio"],
                    statusText: "Showing \(facing) phone camera preview from \(serial).",
                    endLabel: "Camera preview ended"
                )
            }
        }
    }

    private func wakePhoneScreenIfNeeded(serial: String?) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let target = serial ?? self.activeAdbSerial() else { return }
            _ = try? self.run(ToolLocator.adbPath(), ["-s", target, "shell", "input", "keyevent", "224"])
        }
    }

    private func launchScrcpy(_ arguments: [String], statusText: String, endLabel: String) {
        let scrcpyPath = ToolLocator.scrcpyPath()
        guard FileManager.default.isExecutableFile(atPath: scrcpyPath) else {
            status.stringValue = "scrcpy was not found. Install with: brew install scrcpy android-platform-tools"
            record("scrcpy missing")
            return
        }
        let mirror = Process()
        mirror.executableURL = URL(fileURLWithPath: scrcpyPath)
        mirror.arguments = arguments
        mirror.environment = toolEnvironment()

        let usedScreenOff = arguments.contains("--turn-screen-off")
        var sessionSerial: String?
        if let idx = arguments.firstIndex(of: "-s"), idx + 1 < arguments.count {
            sessionSerial = arguments[idx + 1]
        }
        lastMirrorSerial = sessionSerial

        let outputPipe = Pipe()
        mirror.standardOutput = outputPipe
        mirror.standardError = outputPipe

        // Continuously drain stdout/stderr so scrcpy never blocks on the 64 KB OS pipe buffer.
        let outputLock = NSLock()
        var recentLines: [String] = []
        var partialLine = ""
        let appendChunk: (Data) -> Void = { chunk in
            guard !chunk.isEmpty, let str = String(data: chunk, encoding: .utf8) else { return }
            outputLock.lock()
            let combined = partialLine + str
            var parts = combined.components(separatedBy: .newlines)
            partialLine = parts.popLast() ?? ""
            for raw in parts {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    recentLines.append(trimmed)
                    if recentLines.count > 40 { recentLines.removeFirst() }
                }
            }
            outputLock.unlock()
        }
        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            appendChunk(chunk)
        }

        mirror.terminationHandler = { [weak self] p in
            outputPipe.fileHandleForReading.readabilityHandler = nil
            let trailing = outputPipe.fileHandleForReading.availableData
            appendChunk(trailing)
            outputLock.lock()
            let leftover = partialLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if !leftover.isEmpty { recentLines.append(leftover) }
            let lines = recentLines
            outputLock.unlock()
            let errorLine = lines.last(where: { $0.hasPrefix("ERROR:") }) ?? lines.last
            if usedScreenOff {
                self?.wakePhoneScreenIfNeeded(serial: sessionSerial)
            }
            DispatchQueue.main.async {
                guard let self, self.process === p else { return }
                self.process = nil
                self.mirrorApplication = nil
                self.hideFloatingNav()
                if p.terminationStatus != 0, let errorLine {
                    self.status.stringValue = "\(endLabel) (\(p.terminationStatus)): \(errorLine)"
                } else {
                    self.status.stringValue = "\(endLabel) (\(p.terminationStatus))."
                }
                self.record("scrcpy exited (\(p.terminationStatus)): \(errorLine ?? "no output")")
            }
        }

        do {
            try mirror.run()
            process = mirror
            focusMirror(mirror)
            if !arguments.contains("--video-source=camera") {
                showFloatingNav()
            }
            status.stringValue = statusText
            record("scrcpy started: \(arguments.joined(separator: " "))")
        } catch {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            status.stringValue = "Could not start scrcpy: \(error.localizedDescription)"
            record("scrcpy launch error: \(error.localizedDescription)")
        }
    }

    private func discoverWirelessEndpoint() -> String? {
        guard let output = try? run(ToolLocator.adbPath(), ["mdns", "services"]) else { return nil }
        for line in output.components(separatedBy: .newlines) where line.contains("_adb-tls-connect._tcp") {
            if let match = line.range(of: "\\d{1,3}(?:\\.\\d{1,3}){3}:\\d+", options: .regularExpression) {
                return String(line[match])
            }
        }
        return nil
    }

    @objc private func pairWirelessDebuggingQR() {
        if wirelessQrPairer == nil {
            let pairer = WirelessQrPairer(runAdb: { [weak self] args in
                guard let self else { return "" }
                return try self.run(ToolLocator.adbPath(), args)
            })
            pairer.onStatus = { [weak self] msg in
                DispatchQueue.main.async {
                    self?.status.stringValue = msg
                    self?.record(msg)
                }
            }
            pairer.onQrPayload = { [weak self] payload in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let payload {
                        self.setQRVisible(
                            true,
                            image: self.makeQRCode(payload),
                            hint: "Scan in Android Settings → Developer options → Wireless debugging → Pair device with QR code."
                        )
                    } else {
                        self.setQRVisible(false)
                    }
                }
            }
            pairer.onPaired = { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self?.connectWiFi()
                }
            }
            wirelessQrPairer = pairer
        }
        wirelessQrPairer?.start()
    }

    @objc private func pairWirelessDebugging() {
        wirelessQrPairer?.stop(clearQR: true)
        let alert = NSAlert()
        alert.messageText = "Pair Wireless Debugging (6-Digit Code)"
        alert.informativeText = "On your Android phone: Settings → Developer options → Wireless debugging → Pair device with pairing code. Keep that popup OPEN and enter the IP:Port shown inside it."
        alert.addButton(withTitle: "Pair & Connect")
        alert.addButton(withTitle: "Cancel")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 64))
        let hostField = NSTextField(frame: NSRect(x: 0, y: 36, width: 320, height: 24))
        hostField.placeholderString = "IP address & Port (e.g. 192.168.1.50:37123)"
        let codeField = NSTextField(frame: NSRect(x: 0, y: 4, width: 320, height: 24))
        codeField.placeholderString = "6-digit Wi-Fi pairing code"
        container.addSubview(hostField)
        container.addSubview(codeField)
        alert.accessoryView = container

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let hostPort = hostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairCode = codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hostPort.isEmpty, !pairCode.isEmpty else {
            status.stringValue = "Enter both the IP:Port and 6-digit pairing code from Wireless debugging."
            return
        }

        status.stringValue = "Pairing wirelessly with \(hostPort)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let result = try self.run(ToolLocator.adbPath(), ["pair", hostPort, pairCode])
                DispatchQueue.main.async {
                    self.record("adb pair \(hostPort): \(result.trimmingCharacters(in: .whitespacesAndNewlines))")
                    self.status.stringValue = "Wireless debugging paired! Connecting over Wi-Fi…"
                    self.connectWiFi()
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.stringValue = "Wireless pairing failed: \(error.localizedDescription)"
                    self.record("adb pair failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func isEndpointOnline(_ endpoint: String) -> Bool {
        guard let listed = try? run(ToolLocator.adbPath(), ["devices"]) else { return false }
        return listed.components(separatedBy: .newlines).contains {
            $0.hasPrefix(endpoint + "\tdevice")
        }
    }

    private func connectAndVerify(_ endpoint: String, retries: Int = 3) -> Bool {
        for attempt in 1...retries {
            let out = (try? run(ToolLocator.adbPath(), ["connect", endpoint])) ?? ""
            record("adb connect \(endpoint) (try \(attempt)): \(out.trimmingCharacters(in: .whitespacesAndNewlines))")
            if isEndpointOnline(endpoint) { return true }
            Thread.sleep(forTimeInterval: 1.0)
        }
        return false
    }

    private func promptForWirelessEndpoint() -> String? {
        let alert = NSAlert()
        alert.messageText = "Connect over Wi-Fi (No USB)"
        alert.informativeText = "Auto-discovery did not find your phone on this Wi-Fi network.\n\nOn your Android phone, open Settings → Developer options → Wireless debugging and enter the IP address & Port shown there:"
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "e.g. 192.168.1.50:41892"
        if let saved = UserDefaults.standard.string(forKey: "neardoc.wifi.endpoint") {
            field.stringValue = saved
        }
        alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func phoneWiFiIP(usbSerial: String) -> String? {
        if let route = try? run(ToolLocator.adbPath(), ["-s", usbSerial, "shell", "ip", "route", "get", "1.1.1.1"]),
           let match = route.range(of: "(?<=\\bsrc )\\d{1,3}(?:\\.\\d{1,3}){3}", options: .regularExpression) {
            return String(route[match])
        }
        if let addr = try? run(ToolLocator.adbPath(), ["-s", usbSerial, "shell", "ip", "-f", "inet", "addr", "show", "wlan0"]),
           let match = addr.range(of: "(?<=\\binet )\\d{1,3}(?:\\.\\d{1,3}){3}", options: .regularExpression) {
            return String(addr[match])
        }
        return nil
    }

    private func terminateProcessAndWait(_ proc: Process?) {
        guard let proc, proc.isRunning else { return }
        proc.terminationHandler = nil
        // Send SIGINT so scrcpy-server exits cleanly and releases display power control before restarting.
        kill(proc.processIdentifier, SIGINT)
        let deadline = Date().addingTimeInterval(0.9)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            let termDeadline = Date().addingTimeInterval(0.3)
            while proc.isRunning && Date() < termDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }

    /// Stops the tracked scrcpy process and sweeps any stray scrcpy instances so switching
    /// between Wi-Fi and USB never leaves duplicate mirror sessions running.
    private func stopAllMirrorSessionsAndWait(_ proc: Process?) {
        terminateProcessAndWait(proc)
        _ = try? run("/usr/bin/pkill", ["-INT", "-x", "scrcpy"])
        let deadline = Date().addingTimeInterval(0.8)
        while Date() < deadline {
            if (try? run("/usr/bin/pgrep", ["-x", "scrcpy"])) == nil {
                return
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        _ = try? run("/usr/bin/pkill", ["-KILL", "-x", "scrcpy"])
    }

    @objc private func connectWiFi() {
        mirrorSessionToken += 1
        let token = mirrorSessionToken
        let oldProcess = self.process
        oldProcess?.terminationHandler = nil
        self.process = nil
        self.mirrorApplication = nil
        let keepScreenOff = (self.screenOffCheckbox?.state == .on)
        let savedKey = "neardoc.wifi.endpoint"
        status.stringValue = "Connecting to your Android phone over Wi-Fi…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.stopAllMirrorSessionsAndWait(oldProcess)
            do {
                let listed = try self.run(ToolLocator.adbPath(), ["devices"])
                let deviceRows = listed.components(separatedBy: .newlines)
                    .filter { $0.contains("\tdevice") && !$0.hasPrefix("List of") }
                    .compactMap { $0.split(whereSeparator: \.isWhitespace).first.map(String.init) }

                var resolvedEndpoint: String?

                // 1. Already connected over Wi-Fi?
                if let wifiSerial = deviceRows.first(where: { $0.contains(":") || $0.contains("_adb-tls-connect") }) {
                    resolvedEndpoint = wifiSerial
                }

                // 2. Auto-discover Wireless Debugging via mDNS
                if resolvedEndpoint == nil, let mdns = self.discoverWirelessEndpoint() {
                    DispatchQueue.main.async { self.status.stringValue = "Found phone on Wi-Fi (\(mdns)). Connecting…" }
                    if self.connectAndVerify(mdns, retries: 2) {
                        resolvedEndpoint = mdns
                    }
                }

                // 3. Try previously saved Wi-Fi endpoint
                if resolvedEndpoint == nil, let saved = UserDefaults.standard.string(forKey: savedKey), !saved.isEmpty {
                    if self.connectAndVerify(saved, retries: 1) {
                        resolvedEndpoint = saved
                    }
                }

                // 4. If USB is plugged in, read Wi-Fi IP FIRST (with wlan0 fallback), then enable tcpip 5555, wait, and connect!
                if resolvedEndpoint == nil, let usbSerial = deviceRows.first(where: { !$0.contains(":") }) {
                    DispatchQueue.main.async { self.status.stringValue = "Reading phone Wi-Fi IP and enabling wireless mode…" }
                    if let ip = self.phoneWiFiIP(usbSerial: usbSerial) {
                        let candidate = "\(ip):5555"
                        _ = try self.run(ToolLocator.adbPath(), ["-s", usbSerial, "tcpip", "5555"])
                        Thread.sleep(forTimeInterval: 2.0)
                        if self.connectAndVerify(candidate, retries: 4) {
                            resolvedEndpoint = candidate
                        }
                    }
                }

                // 5. Fallback: ask user for the IP:Port from Android Wireless Debugging screen (works even if router blocks mDNS)
                if resolvedEndpoint == nil {
                    var manual: String?
                    DispatchQueue.main.sync { manual = self.promptForWirelessEndpoint() }
                    if let manual {
                        DispatchQueue.main.async { self.status.stringValue = "Connecting to \(manual)…" }
                        if self.connectAndVerify(manual, retries: 2) {
                            resolvedEndpoint = manual
                        } else {
                            DispatchQueue.main.async {
                                self.status.stringValue = "Could not connect to \(manual). If you haven't paired yet, click Pair Wireless Debugging first."
                            }
                            return
                        }
                    } else {
                        DispatchQueue.main.async { self.status.stringValue = "Wi-Fi connection cancelled." }
                        return
                    }
                }

                guard let endpoint = resolvedEndpoint else { return }
                UserDefaults.standard.set(endpoint, forKey: savedKey)
                // Only wake the phone display when Keep phone screen off is disabled.
                if !keepScreenOff {
                    _ = try? self.run(ToolLocator.adbPath(), ["-s", endpoint, "shell", "input", "keyevent", "224"])
                }

                DispatchQueue.main.async {
                    guard token == self.mirrorSessionToken else { return }
                    self.lastMirrorMode = "wifi"
                    self.launchScrcpy(
                        ["-s", endpoint] + self.mirrorVideoFlags(isWifi: true) + ["--mouse=sdk", "--keyboard=sdk"] + self.mirrorAudioFlags(isWifi: true, serial: endpoint) + self.mirrorConvenienceFlags(),
                        statusText: "Wi-Fi mirror opened at \(endpoint). Drag Mac files onto the mirror window, or open Phone Files to drag out.",
                        endLabel: "Wi-Fi mirroring ended"
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.stringValue = "Wi-Fi setup failed: \(error.localizedDescription)"
                    self.record("Wi-Fi setup error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func run(_ path: String, _ arguments: [String]) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.environment = toolEnvironment()
        let output = Pipe()
        task.standardOutput = output
        task.standardError = output
        try task.run()
        // Drain the pipe BEFORE waitUntilExit() to prevent 64 KB pipe buffer deadlocks on large video transfers.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        guard task.terminationStatus == 0 else {
            throw NSError(domain: "NearDoc", code: Int(task.terminationStatus), userInfo: [NSLocalizedDescriptionKey: text])
        }
        return text
    }

    private func focusMirror(_ mirror: Process) {
        let pid = mirror.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard mirror.isRunning, let app = NSRunningApplication(processIdentifier: pid) else { return }
            self?.mirrorApplication = app
            app.activate(options: [.activateAllWindows])
            // Keep NearDoc window open (don't minimize) so Back/Home/Recents buttons stay handy.
        }
    }

    @objc private func connectUSB() {
        mirrorSessionToken += 1
        let token = mirrorSessionToken
        wirelessQrPairer?.stop(clearQR: true)
        let oldProcess = self.process
        oldProcess?.terminationHandler = nil
        self.process = nil
        self.mirrorApplication = nil
        let keepScreenOff = (self.screenOffCheckbox?.state == .on)
        let adb = ToolLocator.adbPath()
        guard FileManager.default.isExecutableFile(atPath: adb) else {
            status.stringValue = "ADB was not found on this Mac."; record("adb missing"); return
        }
        status.stringValue = "Switching to USB mirroring…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.stopAllMirrorSessionsAndWait(oldProcess)
            do {
                let devices = try self.run(adb, ["devices"])
                guard let usbRow = devices.components(separatedBy: .newlines).first(where: { $0.contains("\tdevice") && !$0.contains(":") }),
                      let usbSerial = usbRow.split(whereSeparator: \.isWhitespace).first.map(String.init) else {
                    DispatchQueue.main.async {
                        guard token == self.mirrorSessionToken else { return }
                        self.status.stringValue = "No authorized USB phone found. Unlock it, connect USB, and approve USB debugging."
                        self.record("No authorized USB device")
                    }
                    return
                }
                if !keepScreenOff {
                    _ = try? self.run(adb, ["-s", usbSerial, "shell", "input", "keyevent", "224"])
                }
                DispatchQueue.main.async {
                    guard token == self.mirrorSessionToken else { return }
                    self.lastMirrorMode = "usb"
                    self.launchScrcpy(
                        ["-s", usbSerial] + self.mirrorVideoFlags(isWifi: false) + ["--mouse=sdk", "--keyboard=sdk"] + self.mirrorAudioFlags(isWifi: false, serial: usbSerial) + self.mirrorConvenienceFlags(),
                        statusText: "USB mirror opened. Drag Mac files onto the mirror window, or open Phone Files to drag out.",
                        endLabel: "Mirroring ended"
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.stringValue = "Could not start mirroring: \(error.localizedDescription)"
                    self.record("Launch error: \(error.localizedDescription)")
                }
            }
        }
    }


    private func loadNavPreferencesIfNeeded() {
        guard !navPrefsLoaded else { return }
        navPrefsLoaded = true
        if let rawDock = UserDefaults.standard.string(forKey: "neardoc.nav.dock"),
           let parsedDock = NavBarDock(rawValue: rawDock) {
            navDock = parsedDock
        }
        navCompactIcons = UserDefaults.standard.bool(forKey: "neardoc.nav.compact")
        if let savedRaw = UserDefaults.standard.stringArray(forKey: "neardoc.nav.items") {
            let parsed = savedRaw.compactMap { NavControlItem(rawValue: $0) }
            if !parsed.isEmpty { navEnabledItems = parsed }
        }
    }

    private func saveNavPreferences() {
        UserDefaults.standard.set(navDock.rawValue, forKey: "neardoc.nav.dock")
        UserDefaults.standard.set(navCompactIcons, forKey: "neardoc.nav.compact")
        UserDefaults.standard.set(navEnabledItems.map(\.rawValue), forKey: "neardoc.nav.items")
    }

    private func selector(for item: NavControlItem) -> Selector {
        switch item {
        case .back: return #selector(sendBackKey)
        case .home: return #selector(sendHomeKey)
        case .recents: return #selector(sendRecentsKey)
        case .close: return #selector(swipeCloseAppGesture)
        case .notifs: return #selector(openNotifications)
        case .panel: return #selector(openQuickPanel)
        case .files: return #selector(openPhoneFilesPanel)
        case .screenshot: return #selector(takePhoneScreenshot)
        case .audio: return #selector(toggleFloatingAudio)
        case .screenOff: return #selector(toggleFloatingScreenOff)
        case .volUp: return #selector(sendVolumeUp)
        case .volDown: return #selector(sendVolumeDown)
        case .sendFile: return #selector(sendFileToPhone)
        case .clipboard: return #selector(sendClipboardToPhone)
        case .answer: return #selector(acceptCall)
        case .decline: return #selector(declineCall)
        case .power: return #selector(sendPowerKey)
        }
    }

    private func makeNavControlButton(for item: NavControlItem) -> NSButton {
        let title = navCompactIcons ? "" : item.shortLabel
        let btn = makeButton(title, symbol: item.symbol, tint: item.tint, action: selector(for: item))
        btn.toolTip = item.fullLabel
        if navDock.isVertical && !navCompactIcons {
            btn.alignment = .left
        }
        if item == .audio { navAudioButton = btn }
        if item == .screenOff { navScreenOffButton = btn }
        return btn
    }

    @objc private func openFloatingNavManual() {
        showFloatingNav()
    }

    private func showFloatingNav() {
        loadNavPreferencesIfNeeded()
        if navPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 46),
                styleMask: [.titled, .closable, .miniaturizable, .utilityWindow, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.title = "Phone Controls"
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let hud = NSVisualEffectView()
            hud.material = .hudWindow
            hud.blendingMode = .behindWindow
            hud.state = .active

            let stack = NSStackView()
            stack.translatesAutoresizingMaskIntoConstraints = false
            hud.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: hud.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: hud.trailingAnchor),
                stack.topAnchor.constraint(equalTo: hud.topAnchor),
                stack.bottomAnchor.constraint(equalTo: hud.bottomAnchor)
            ])
            navStack = stack
            panel.contentView = hud
            navPanel = panel
            rebuildFloatingNav(reposition: true, animate: false)
        } else {
            updateFloatingAudioButton()
            updateFloatingScreenOffButton()
        }
        navPanel?.deminiaturize(nil)
        navPanel?.orderFront(nil)
    }

    private func rebuildFloatingNav(reposition: Bool, animate: Bool) {
        guard let panel = navPanel, let stack = navStack else { return }
        for sub in stack.arrangedSubviews {
            stack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        navAudioButton = nil
        navScreenOffButton = nil

        let vertical = navDock.isVertical
        stack.orientation = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .width : .centerY
        stack.spacing = vertical ? 5 : 6
        stack.edgeInsets = vertical
            ? NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
            : NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)

        let toggle = makeButton(navCollapsed ? (vertical ? "" : "Controls") : "", symbol: navCollapsed ? "plus" : "minus", action: #selector(toggleFloatingNavSize))
        toggle.toolTip = navCollapsed ? "Expand Phone Controls" : "Collapse Phone Controls"
        navToggleButton = toggle

        let actions = navEnabledItems.map { makeNavControlButton(for: $0) }
        navActionButtons = actions

        let customizeBtn = makeButton("", symbol: "gearshape.fill", action: #selector(openNavCustomizeMenu(_:)))
        customizeBtn.toolTip = "Customize Controls Bar & Placement"
        navCustomizeButton = customizeBtn

        stack.addArrangedSubview(toggle)
        for btn in actions {
            btn.isHidden = navCollapsed
            stack.addArrangedSubview(btn)
        }
        customizeBtn.isHidden = navCollapsed
        stack.addArrangedSubview(customizeBtn)

        updateFloatingAudioButton()
        updateFloatingScreenOffButton()

        stack.layoutSubtreeIfNeeded()
        let fit = stack.fittingSize
        let contentSize: NSSize
        if navCollapsed {
            contentSize = vertical
                ? NSSize(width: max(fit.width, 46), height: max(fit.height, 42))
                : NSSize(width: max(fit.width, 118), height: max(fit.height, 42))
        } else {
            let maxW = (NSScreen.main?.visibleFrame.width ?? 1440) - 32
            let maxH = (NSScreen.main?.visibleFrame.height ?? 900) - 48
            contentSize = NSSize(
                width: min(max(fit.width, vertical ? (navCompactIcons ? 50 : 126) : 140), maxW),
                height: min(max(fit.height, 42), maxH)
            )
        }
        let frameRect = panel.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize))

        if reposition {
            dockFloatingNav(to: navDock, targetSize: frameRect.size, animate: animate)
        } else {
            var next = panel.frame
            let oldRight = next.maxX
            let oldTop = next.maxY
            next.size = frameRect.size
            if navDock == .right {
                next.origin.x = oldRight - next.size.width
            } else if navDock == .top {
                next.origin.y = oldTop - next.size.height
            }
            if let visible = NSScreen.main?.visibleFrame {
                next.origin.x = min(max(next.origin.x, visible.minX + 8), visible.maxX - next.size.width - 8)
                next.origin.y = min(max(next.origin.y, visible.minY + 8), visible.maxY - next.size.height - 8)
            }
            panel.setFrame(next, display: true, animate: animate)
        }
    }

    private func dockFloatingNav(to dock: NavBarDock, targetSize: NSSize? = nil, animate: Bool = true) {
        guard let panel = navPanel else { return }
        let size = targetSize ?? panel.frame.size
        guard let screen = NSScreen.main?.visibleFrame else {
            var frame = panel.frame
            frame.size = size
            panel.setFrame(frame, display: true, animate: animate)
            return
        }
        let origin: NSPoint
        switch dock {
        case .bottom:
            origin = NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 48)
        case .top:
            origin = NSPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 16)
        case .left:
            origin = NSPoint(x: screen.minX + 16, y: screen.midY - size.height / 2)
        case .right:
            origin = NSPoint(x: screen.maxX - size.width - 16, y: screen.midY - size.height / 2)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true, animate: animate)
    }

    @objc private func toggleFloatingNavSize() {
        navCollapsed.toggle()
        rebuildFloatingNav(reposition: false, animate: true)
    }

    @objc private func openNavCustomizeMenu(_ sender: NSButton) {
        let menu = NSMenu(title: "Phone Controls")

        let dockHeader = NSMenuItem(title: "Dock Placement", action: nil, keyEquivalent: "")
        dockHeader.isEnabled = false
        menu.addItem(dockHeader)

        for dock in NavBarDock.allCases {
            let item = NSMenuItem(title: dock.menuTitle, action: #selector(selectNavDockFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = dock.rawValue
            item.state = (navDock == dock) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let compactItem = NSMenuItem(title: "Compact (Icons Only)", action: #selector(toggleNavCompactFromMenu), keyEquivalent: "")
        compactItem.target = self
        compactItem.state = navCompactIcons ? .on : .off
        menu.addItem(compactItem)

        menu.addItem(.separator())
        let controlsSubmenuItem = NSMenuItem(title: "Show / Hide Controls", action: nil, keyEquivalent: "")
        let controlsSubmenu = NSMenu(title: "Show / Hide Controls")
        for control in NavControlItem.allCases {
            let item = NSMenuItem(title: control.fullLabel, action: #selector(toggleNavItemFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = control.rawValue
            item.state = navEnabledItems.contains(control) ? .on : .off
            controlsSubmenu.addItem(item)
        }
        controlsSubmenuItem.submenu = controlsSubmenu
        menu.addItem(controlsSubmenuItem)

        let customItem = NSMenuItem(title: "Customize & Reorder…", action: #selector(showNavCustomizePanel), keyEquivalent: "")
        customItem.target = self
        menu.addItem(customItem)

        menu.addItem(.separator())
        let resetItem = NSMenuItem(title: "Reset to Defaults", action: #selector(resetNavDefaults), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func selectNavDockFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let dock = NavBarDock(rawValue: raw) else { return }
        setNavDock(dock)
    }

    private func setNavDock(_ dock: NavBarDock) {
        navDock = dock
        navCollapsed = false
        saveNavPreferences()
        rebuildFloatingNav(reposition: true, animate: true)
        refreshNavCustomizePanel()
    }

    @objc private func toggleNavCompactFromMenu() {
        navCompactIcons.toggle()
        saveNavPreferences()
        rebuildFloatingNav(reposition: false, animate: true)
        refreshNavCustomizePanel()
    }

    @objc private func toggleNavItemFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let item = NavControlItem(rawValue: raw) else { return }
        toggleNavControlItem(item)
    }

    private func toggleNavControlItem(_ item: NavControlItem) {
        if let idx = navEnabledItems.firstIndex(of: item) {
            if navEnabledItems.count > 1 {
                navEnabledItems.remove(at: idx)
            }
        } else {
            navEnabledItems.append(item)
        }
        saveNavPreferences()
        rebuildFloatingNav(reposition: false, animate: true)
        refreshNavCustomizePanel()
    }

    @objc private func resetNavDefaults() {
        navDock = .bottom
        navCompactIcons = false
        navCollapsed = false
        navEnabledItems = NavControlItem.defaultItems
        saveNavPreferences()
        rebuildFloatingNav(reposition: true, animate: true)
        refreshNavCustomizePanel()
    }

    @objc private func showNavCustomizePanel() {
        loadNavPreferencesIfNeeded()
        if navCustomizePanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 370, height: 530),
                styleMask: [.titled, .closable, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            panel.title = "Customize Phone Controls"
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.isReleasedWhenClosed = false

            let root = NSVisualEffectView()
            root.material = .windowBackground
            root.blendingMode = .behindWindow
            root.state = .active

            let dockLabel = NSTextField(labelWithString: "Placement")
            dockLabel.font = .systemFont(ofSize: 12, weight: .semibold)

            let dockSeg = NSSegmentedControl(
                labels: NavBarDock.allCases.map(\.shortTitle),
                trackingMode: .selectOne,
                target: self,
                action: #selector(customizeDockSegmentedChanged(_:))
            )
            dockSeg.segmentStyle = .rounded
            navCustomizeDockSeg = dockSeg

            let compactCheck = NSButton(checkboxWithTitle: "Compact (Icons Only)", target: self, action: #selector(customizeCompactChanged(_:)))
            navCustomizeCompactCheck = compactCheck

            let hint = NSTextField(wrappingLabelWithString: "Check items to show on the Controls Bar and use ↑ / ↓ to reorder. You can also drag the bar anywhere on screen.")
            hint.font = .systemFont(ofSize: 11)
            hint.textColor = .secondaryLabelColor

            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.drawsBackground = false
            scroll.translatesAutoresizingMaskIntoConstraints = false

            let clipContent = FlippedView(frame: NSRect(x: 0, y: 0, width: 330, height: 340))
            clipContent.translatesAutoresizingMaskIntoConstraints = false

            let listStack = NSStackView()
            listStack.orientation = .vertical
            listStack.alignment = .width
            listStack.spacing = 6
            listStack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
            listStack.translatesAutoresizingMaskIntoConstraints = false
            clipContent.addSubview(listStack)
            NSLayoutConstraint.activate([
                listStack.leadingAnchor.constraint(equalTo: clipContent.leadingAnchor),
                listStack.trailingAnchor.constraint(equalTo: clipContent.trailingAnchor),
                listStack.topAnchor.constraint(equalTo: clipContent.topAnchor),
                listStack.bottomAnchor.constraint(equalTo: clipContent.bottomAnchor)
            ])
            scroll.documentView = clipContent
            if let clipView = scroll.contentView as NSClipView? {
                NSLayoutConstraint.activate([
                    clipContent.widthAnchor.constraint(equalTo: clipView.widthAnchor)
                ])
            }
            navCustomizeListStack = listStack

            let resetBtn = makeButton("Reset Defaults", action: #selector(resetNavDefaults))
            let doneBtn = makeButton("Done", accent: true, action: #selector(closeNavCustomizePanel))
            doneBtn.keyEquivalent = "\r"
            let footerRow = row([resetBtn, makeSpacer(), doneBtn])

            let topStack = NSStackView(views: [dockLabel, dockSeg, compactCheck, hint])
            topStack.orientation = .vertical
            topStack.alignment = .leading
            topStack.spacing = 8
            topStack.translatesAutoresizingMaskIntoConstraints = false
            footerRow.translatesAutoresizingMaskIntoConstraints = false

            root.addSubview(topStack)
            root.addSubview(scroll)
            root.addSubview(footerRow)
            NSLayoutConstraint.activate([
                topStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
                topStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
                topStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),

                scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
                scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
                scroll.topAnchor.constraint(equalTo: topStack.bottomAnchor, constant: 10),
                scroll.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -12),

                footerRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
                footerRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
                footerRow.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)
            ])

            panel.contentView = root
            panel.center()
            navCustomizePanel = panel
        }
        refreshNavCustomizePanel()
        navCustomizePanel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func refreshNavCustomizePanel() {
        guard let listStack = navCustomizeListStack else { return }
        if let idx = NavBarDock.allCases.firstIndex(of: navDock) {
            navCustomizeDockSeg?.selectedSegment = idx
        }
        navCustomizeCompactCheck?.state = navCompactIcons ? .on : .off

        for sub in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let disabled = NavControlItem.allCases.filter { !navEnabledItems.contains($0) }
        let orderedAll = navEnabledItems + disabled

        for item in orderedAll {
            let enabledIdx = navEnabledItems.firstIndex(of: item)
            let isEnabled = (enabledIdx != nil)

            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(customizeItemCheckboxChanged(_:)))
            check.state = isEnabled ? .on : .off
            check.identifier = NSUserInterfaceItemIdentifier(item.rawValue)

            let iconView = makeSymbolView(item.symbol, size: 12, weight: .medium, color: item.tint ?? .secondaryLabelColor)
            let nameLabel = NSTextField(labelWithString: item.fullLabel)
            nameLabel.font = .systemFont(ofSize: 12.5, weight: isEnabled ? .medium : .regular)
            nameLabel.textColor = isEnabled ? .labelColor : .secondaryLabelColor

            let upBtn = makeButton("", symbol: "chevron.up", action: #selector(customizeMoveItemUp(_:)))
            upBtn.controlSize = .small
            upBtn.identifier = NSUserInterfaceItemIdentifier(item.rawValue)
            upBtn.isEnabled = isEnabled && (enabledIdx ?? 0) > 0

            let downBtn = makeButton("", symbol: "chevron.down", action: #selector(customizeMoveItemDown(_:)))
            downBtn.controlSize = .small
            downBtn.identifier = NSUserInterfaceItemIdentifier(item.rawValue)
            downBtn.isEnabled = isEnabled && (enabledIdx ?? navEnabledItems.count) < (navEnabledItems.count - 1)

            let itemRow = NSStackView(views: [check, iconView, nameLabel, makeSpacer(), upBtn, downBtn])
            itemRow.orientation = .horizontal
            itemRow.alignment = .centerY
            itemRow.spacing = 6
            listStack.addArrangedSubview(itemRow)
        }
    }

    @objc private func customizeDockSegmentedChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0, idx < NavBarDock.allCases.count else { return }
        setNavDock(NavBarDock.allCases[idx])
    }

    @objc private func customizeCompactChanged(_ sender: NSButton) {
        navCompactIcons = (sender.state == .on)
        saveNavPreferences()
        rebuildFloatingNav(reposition: false, animate: true)
    }

    @objc private func customizeItemCheckboxChanged(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let item = NavControlItem(rawValue: raw) else { return }
        toggleNavControlItem(item)
    }

    @objc private func customizeMoveItemUp(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let item = NavControlItem(rawValue: raw),
              let idx = navEnabledItems.firstIndex(of: item),
              idx > 0 else { return }
        navEnabledItems.swapAt(idx, idx - 1)
        saveNavPreferences()
        rebuildFloatingNav(reposition: false, animate: true)
        refreshNavCustomizePanel()
    }

    @objc private func customizeMoveItemDown(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let item = NavControlItem(rawValue: raw),
              let idx = navEnabledItems.firstIndex(of: item),
              idx + 1 < navEnabledItems.count else { return }
        navEnabledItems.swapAt(idx, idx + 1)
        saveNavPreferences()
        rebuildFloatingNav(reposition: false, animate: true)
        refreshNavCustomizePanel()
    }

    @objc private func closeNavCustomizePanel() {
        navCustomizePanel?.orderOut(nil)
    }

    private func hideFloatingNav() {
        navCustomizePanel?.orderOut(nil)
        navPanel?.orderOut(nil)
    }

    @objc private func stopMirror() {
        mirrorSessionToken += 1
        wirelessQrPairer?.stop(clearQR: false)
        let serialToWake = lastMirrorSerial
        let shouldWake = (screenOffCheckbox?.state == .on)
        let oldProcess = process
        oldProcess?.terminationHandler = nil
        process = nil
        mirrorApplication = nil
        hideFloatingNav()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.stopAllMirrorSessionsAndWait(oldProcess)
            if shouldWake {
                self?.wakePhoneScreenIfNeeded(serial: serialToWake)
            }
        }
        status.stringValue = "Mirroring stopped."
        record("Mirror stopped by user")
    }
    @objc private func showLog() {
        if logPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .utilityWindow],
                backing: .buffered,
                defer: false
            )
            panel.title = "NearDoc Diagnostic Log"
            panel.minSize = NSSize(width: 440, height: 260)
            panel.isReleasedWhenClosed = false

            let root = NSView()
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.translatesAutoresizingMaskIntoConstraints = false

            let tv = NSTextView()
            tv.isEditable = false
            tv.isSelectable = true
            tv.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
            tv.textContainerInset = NSSize(width: 8, height: 8)
            tv.autoresizingMask = [.width]
            scroll.documentView = tv

            let copyBtn = makeButton("Copy Log", action: #selector(copyDiagnosticLog))
            let clearBtn = makeButton("Clear", action: #selector(clearDiagnosticLog))
            let closeBtn = makeButton("Close", action: #selector(closeDiagnosticLog))
            closeBtn.keyEquivalent = "\u{1b}"
            let btnRow = row([copyBtn, clearBtn, closeBtn])
            btnRow.translatesAutoresizingMaskIntoConstraints = false

            root.addSubview(scroll)
            root.addSubview(btnRow)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
                scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
                scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
                scroll.bottomAnchor.constraint(equalTo: btnRow.topAnchor, constant: -10),
                btnRow.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
                btnRow.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12)
            ])

            panel.contentView = root
            panel.center()
            logPanel = panel
            logTextView = tv
        }
        logTextView?.string = log.isEmpty ? "No diagnostic events yet." : log.joined(separator: "\n")
        logTextView?.scrollToEndOfDocument(nil)
        logPanel?.deminiaturize(nil)
        logPanel?.makeKeyAndOrderFront(nil)
    }

    @objc private func copyDiagnosticLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(log.joined(separator: "\n"), forType: .string)
        status.stringValue = "Copied diagnostic log to clipboard."
    }

    @objc private func clearDiagnosticLog() {
        log.removeAll()
        logTextView?.string = "No diagnostic events yet."
    }

    @objc private func closeDiagnosticLog() {
        logPanel?.orderOut(nil)
    }
    private func record(_ text: String) {
        let row = "\(ISO8601DateFormatter().string(from: Date()))  \(text)"
        if Thread.isMainThread {
            log.append(row)
            if log.count > 40 { log.removeFirst() }
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.log.append(row)
                if self.log.count > 40 { self.log.removeFirst() }
            }
        }
    }
}
