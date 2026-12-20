import Foundation
import AppKit
import Network
import CryptoKit
import Security

struct QueuedMacFile {
    let id: String
    let url: URL
    let name: String
    let size: Int64
}

/// Persistent local-network server for NearDoc.
/// Uses CSPRNG secrets, Keychain token storage, HMAC-SHA256 + timestamp/nonce replay protection,
/// and AES-256-GCM authenticated encryption for pairing, clipboard, notifications, and multi-GB file streaming.
final class PairingHost {
    private static let keychainService = "com.shahnawaz.neardoc.mac"
    private static let keychainAccount = "sessionToken"
    private static let legacyTokenKeys = ["neardoc.paired.token", "linkbridge.paired.token"]
    private static let deviceNameKey = "neardoc.paired.deviceName"
    private static let maxFileBytes: Int64 = 20 * 1024 * 1024 * 1024 // 20 GB
    private static let maxClipCipherBytes = 1_048_576 + 64
    private static let maxChunkPlainBytes = 262_144 // 256 KB per encrypted chunk
    private static let maxTimestampSkewSec: Int64 = 120
    private static let nonceTtlSec: TimeInterval = 300

    private let ioQueue = DispatchQueue(label: "com.neardoc.net", qos: .userInitiated)
    private var listener: NWListener?
    private var activePort: UInt16 = 0
    private var hostAddress = ""
    private var pairSecret = ""
    private var pairingCode = ""
    private var restartWorkItem: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?

    private var sessionToken: String = ""
    private var _pairedDeviceName: String = ""
    private var seenNonces: [String: Date] = [:]

    private var queuedFiles: [QueuedMacFile] = []
    private var queuedClipboard: (id: String, text: String)?
    private var activeTransfer: BufferedConnection?
    private var _isTransferPaused = false

    var onStatus: ((String) -> Void)?
    var onPairingCode: ((String?) -> Void)?
    var onPairedStateChanged: ((Bool, String) -> Void)?
    var onFileReceived: ((URL) -> Void)?
    var onClipboardReceived: ((String) -> Void)?
    var onNotificationReceived: ((String, String, String, String, Bool) -> Void)?
    var onTransferStateChanged: ((Bool, Bool) -> Void)?

    var isPaired: Bool {
        ioQueue.sync { !sessionToken.isEmpty }
    }

    var pairedDeviceName: String {
        ioQueue.sync { _pairedDeviceName }
    }

    init() {
        let defaults = UserDefaults.standard
        // Clean up any legacy plaintext token keys from UserDefaults.
        for key in Self.legacyTokenKeys {
            defaults.removeObject(forKey: key)
        }
        self.sessionToken = Self.loadKeychainToken() ?? ""
        self._pairedDeviceName = defaults.string(forKey: Self.deviceNameKey) ?? ""
        self.wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.restartListenerAfterWake()
        }
    }

    deinit {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    func startIfPaired() {
        ioQueue.async { [weak self] in
            guard let self, !self.sessionToken.isEmpty else { return }
            try? self.ensureListeningLocked(showQR: false)
        }
    }

    func beginPairing() throws {
        try ioQueue.sync {
            pairSecret = Self.randomHex(byteCount: 32)
            try ensureListeningLocked(showQR: true)
        }
    }

    func unpair() {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
            self.sessionToken = ""
            self._pairedDeviceName = ""
            self.pairSecret = ""
            self.pairingCode = ""
            self.seenNonces.removeAll()
            self.queuedFiles.removeAll()
            self.queuedClipboard = nil
            Self.deleteKeychainToken()
            UserDefaults.standard.removeObject(forKey: Self.deviceNameKey)
            self.listener?.cancel()
            self.listener = nil
            self.activePort = 0
            DispatchQueue.main.async { [weak self] in
                self?.onPairingCode?(nil)
                self?.onPairedStateChanged?(false, "")
                self?.onStatus?("Unpaired from phone. Click Pair phone with QR to link again.")
            }
        }
    }

    func togglePauseTransfer() -> Bool {
        ioQueue.sync {
            guard let transfer = activeTransfer else { return false }
            _isTransferPaused.toggle()
            let paused = _isTransferPaused
            transfer.setPaused(paused)
            DispatchQueue.main.async { [weak self] in self?.onTransferStateChanged?(true, paused) }
            notifyStatus(paused ? "Wi-Fi file transfer paused." : "Resuming Wi-Fi file transfer…")
            return paused
        }
    }

    func stopActiveTransfer() {
        ioQueue.async { [weak self] in
            guard let self, let transfer = self.activeTransfer else { return }
            self._isTransferPaused = false
            self.activeTransfer = nil
            transfer.cancelTransfer()
            DispatchQueue.main.async { [weak self] in self?.onTransferStateChanged?(false, false) }
            self.notifyStatus("Wi-Fi file transfer stopped.")
        }
    }

    func stop() {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
            if let transfer = self.activeTransfer {
                self._isTransferPaused = false
                self.activeTransfer = nil
                transfer.cancelTransfer()
            }
            self.listener?.cancel()
            self.listener = nil
            self.activePort = 0
            self.pairSecret = ""
            self.pairingCode = ""
            DispatchQueue.main.async { [weak self] in
                self?.onPairingCode?(nil)
                self?.onStatus?("Local listener stopped.")
            }
        }
    }

    func queueFilesForPhone(_ urls: [URL]) -> Int {
        ioQueue.sync {
            guard !sessionToken.isEmpty else { return 0 }
            try? ensureListeningLocked(showQR: false)
            var added = 0
            for url in urls {
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                      let sizeNum = attrs[.size] as? NSNumber else { continue }
                let item = QueuedMacFile(
                    id: Self.randomHex(byteCount: 16),
                    url: url,
                    name: url.lastPathComponent,
                    size: sizeNum.int64Value
                )
                queuedFiles.append(item)
                added += 1
            }
            return added
        }
    }

    func queueClipboardForPhone(_ text: String) -> Bool {
        ioQueue.sync {
            guard !sessionToken.isEmpty, !text.isEmpty else { return false }
            try? ensureListeningLocked(showQR: false)
            queuedClipboard = (id: Self.randomHex(byteCount: 16), text: text)
            return true
        }
    }

    func receivedFilesDirectory() -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        let folder = downloads.appendingPathComponent("NearDoc", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - Listener (called strictly on ioQueue)

    private func ensureListeningLocked(showQR: Bool) throws {
        guard let address = localIPv4() else { throw PairingError.noLocalAddress }
        hostAddress = address

        if listener != nil, activePort > 0 {
            if showQR { emitQRCodeLocked() }
            return
        }

        let newListener: NWListener
        if let preferredPort = NWEndpoint.Port(rawValue: 39874),
           let fixed = try? NWListener(using: .tcp, on: preferredPort) {
            newListener = fixed
        } else {
            newListener = try NWListener(using: .tcp)
        }

        listener = newListener
        newListener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        newListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.restartWorkItem?.cancel()
                self.restartWorkItem = nil
                guard let port = newListener.port else {
                    self.notifyStatus("Local listener did not provide a port.")
                    return
                }
                self.activePort = port.rawValue
                if showQR && !self.pairSecret.isEmpty {
                    self.emitQRCodeLocked()
                } else if !self.sessionToken.isEmpty {
                    let name = self._pairedDeviceName.isEmpty ? "your phone" : self._pairedDeviceName
                    self.notifyStatus("Ready for \(name) on \(self.hostAddress):\(self.activePort) (encrypted).")
                }
            case .failed(let error):
                self.listener?.cancel()
                self.listener = nil
                self.activePort = 0
                self.notifyStatus("Local listener interrupted (\(error.localizedDescription)). Auto-restarting…")
                if !self.sessionToken.isEmpty {
                    self.scheduleListenerRestartLocked(delay: 2.0)
                }
            default:
                break
            }
        }
        newListener.start(queue: ioQueue)
        if showQR {
            notifyStatus("Starting encrypted local pairing listener on \(hostAddress)…")
        }
    }

    private func restartListenerAfterWake() {
        ioQueue.async { [weak self] in
            guard let self, !self.sessionToken.isEmpty else { return }
            self.listener?.cancel()
            self.listener = nil
            self.activePort = 0
            self.scheduleListenerRestartLocked(delay: 1.5)
        }
    }

    private func scheduleListenerRestartLocked(delay: TimeInterval) {
        restartWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.sessionToken.isEmpty else { return }
            do {
                try self.ensureListeningLocked(showQR: false)
            } catch {
                self.notifyStatus("Waiting for local Wi-Fi to restore listener…")
                self.scheduleListenerRestartLocked(delay: min(delay * 2.0, 15.0))
            }
        }
        restartWorkItem = work
        ioQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func emitQRCodeLocked() {
        guard activePort > 0, !pairSecret.isEmpty else { return }
        pairingCode = "ND2|\(hostAddress)|\(activePort)|\(pairSecret)"
        notifyStatus("Scan this QR code with NearDoc on your phone (\(hostAddress):\(activePort)).")
        let codeCopy = pairingCode
        DispatchQueue.main.async { [weak self] in self?.onPairingCode?(codeCopy) }
    }

    private func notifyStatus(_ text: String) {
        DispatchQueue.main.async { [weak self] in self?.onStatus?(text) }
    }

    // MARK: - Connection Handling (runs strictly on ioQueue)

    private func handle(_ connection: NWConnection) {
        let reader = BufferedConnection(connection: connection)
        let headerTimeout = DispatchWorkItem {
            connection.cancel()
        }
        ioQueue.asyncAfter(deadline: .now() + 15.0, execute: headerTimeout)
        connection.start(queue: ioQueue)
        reader.readLine { [weak self] line, leftover in
            headerTimeout.cancel()
            guard let self, let line else {
                connection.cancel()
                return
            }
            self.dispatch(line: line, leftover: leftover, reader: reader)
        }
    }

    private func dispatch(line: String, leftover: Data, reader: BufferedConnection) {
        let fields = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
        guard let command = fields.first else {
            reader.sendAndClose("ERR empty\n")
            return
        }

        switch command {
        case "ND2":
            handlePairHandshake(fields: fields, reader: reader)
        case "PING":
            // PING <ts> <nonce> <proof>
            guard fields.count == 4,
                  verifySession(tsStr: fields[1], nonce: fields[2], proof: fields[3], message: "PING:\(fields[1]):\(fields[2])") else {
                reader.sendAndClose("DENIED\n")
                return
            }
            let macName = Host.current().localizedName ?? "Mac"
            reader.sendAndClose("PONG \(b64Encode(macName))\n")
        case "CLIP_PUSH":
            handleClipPush(fields: fields, leftover: leftover, reader: reader)
        case "CLIP_PULL":
            // CLIP_PULL <ts> <nonce> <proof>
            guard fields.count == 4,
                  verifySession(tsStr: fields[1], nonce: fields[2], proof: fields[3], message: "CLIP_PULL:\(fields[1]):\(fields[2])") else {
                reader.sendAndClose("DENIED\n")
                return
            }
            DispatchQueue.main.async { [weak self] in
                let text = NSPasteboard.general.string(forType: .string) ?? ""
                self?.ioQueue.async { [weak self] in
                    guard let self else {
                        reader.sendAndClose("ERR closed\n")
                        return
                    }
                    let plain = Data(text.utf8.prefix(1_048_576))
                    guard let encrypted = self.encryptSessionData(plain) else {
                        reader.sendAndClose("ERR crypto\n")
                        return
                    }
                    var response = Data("OK \(encrypted.count)\n".utf8)
                    response.append(encrypted)
                    reader.sendAndClose(response)
                    self.notifyStatus("Sent encrypted Mac clipboard (\(plain.count) bytes) to \(self.displayPhoneName()).")
                }
            }
        case "FILE_PUSH":
            handleFilePush(fields: fields, leftover: leftover, reader: reader)
        case "PENDING":
            // PENDING <ts> <nonce> <proof>
            guard fields.count == 4,
                  verifySession(tsStr: fields[1], nonce: fields[2], proof: fields[3], message: "PENDING:\(fields[1]):\(fields[2])") else {
                reader.sendAndClose("DENIED\n")
                return
            }
            if let clip = queuedClipboard {
                queuedClipboard = nil
                let plain = Data(clip.text.utf8.prefix(1_048_576))
                guard let encrypted = encryptSessionData(plain) else {
                    reader.sendAndClose("ERR crypto\n")
                    return
                }
                var response = Data("CLIP \(clip.id) \(encrypted.count)\n".utf8)
                response.append(encrypted)
                reader.sendAndClose(response)
                notifyStatus("Synced encrypted Mac clipboard to \(displayPhoneName()).")
            } else if let file = queuedFiles.first {
                guard let encName = encryptSessionData(Data(file.name.utf8)) else {
                    reader.sendAndClose("ERR crypto\n")
                    return
                }
                reader.sendAndClose("FILE \(file.id) \(b64EncodeData(encName)) \(file.size)\n")
            } else {
                reader.sendAndClose("NONE\n")
            }
        case "FILE_PULL":
            handleFilePull(fields: fields, reader: reader)
        case "NOTIF_PUSH":
            handleNotifPush(fields: fields, reader: reader)
        default:
            reader.sendAndClose("ERR unknown\n")
        }
    }

    private func handleNotifPush(fields: [String], reader: BufferedConnection) {
        // NOTIF_PUSH <ts> <nonce> <proof> <encPayloadB64>
        guard fields.count == 5,
              verifySession(tsStr: fields[1], nonce: fields[2], proof: fields[3], message: "NOTIF_PUSH:\(fields[1]):\(fields[2]):\(fields[4])"),
              let cipherData = b64DecodeData(fields[4]),
              let plainData = decryptSessionData(cipherData),
              let decoded = String(data: plainData, encoding: .utf8) else {
            reader.sendAndClose("DENIED\n")
            return
        }
        let parts = decoded.split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5,
              let appName = b64Decode(parts[0]),
              let title = b64Decode(parts[1]),
              let body = b64Decode(parts[2]),
              let key = b64Decode(parts[3]) else {
            reader.sendAndClose("ERR format\n")
            return
        }
        let isCall = (parts[4] == "CALL")
        reader.sendAndClose("OK\n")
        DispatchQueue.main.async { [weak self] in
            self?.onNotificationReceived?(appName, title, body, key, isCall)
        }
    }

    private func handlePairHandshake(fields: [String], reader: BufferedConnection) {
        // ND2 <clientNonce> <clientProof> <b64DeviceName>
        guard !pairSecret.isEmpty,
              fields.count >= 3,
              constantTimeEqual(hmac(secret: pairSecret, value: "client:\(fields[1])"), fields[2]) else {
            reader.sendAndClose("DENIED\n")
            return
        }

        let phoneName = fields.count >= 4 ? (b64Decode(fields[3]) ?? "Android Phone") : "Android Phone"
        let serverNonce = Self.randomHex(byteCount: 16)
        let serverProof = hmac(secret: pairSecret, value: "server:\(fields[1]):\(serverNonce)")
        let newToken = Self.randomHex(byteCount: 32)
        let macName = Host.current().localizedName ?? "Mac"

        // Encrypt newToken under a one-time pairing key derived from pairSecret + both nonces.
        let pairKey = deriveKey(material: "\(pairSecret):pair:\(fields[1]):\(serverNonce)")
        guard let encTokenData = aesGcmSeal(Data(newToken.utf8), key: pairKey) else {
            reader.sendAndClose("ERR crypto\n")
            return
        }

        sessionToken = newToken
        _pairedDeviceName = phoneName
        pairSecret = ""
        pairingCode = ""
        seenNonces.removeAll()

        Self.saveKeychainToken(newToken)
        UserDefaults.standard.set(phoneName, forKey: Self.deviceNameKey)

        let reply = "OK \(serverNonce) \(serverProof) \(b64EncodeData(encTokenData)) \(b64Encode(macName))\n"
        reader.sendAndClose(reply)
        DispatchQueue.main.async { [weak self] in
            self?.onPairingCode?(nil)
            self?.onPairedStateChanged?(true, phoneName)
        }
        notifyStatus("Paired with \(phoneName) on \(hostAddress):\(activePort) (AES-256-GCM encrypted).")
    }

    private func handleClipPush(fields: [String], leftover: Data, reader: BufferedConnection) {
        // CLIP_PUSH <ts> <nonce> <proof> <cipherByteLen>
        guard fields.count == 5,
              let byteLen = Int(fields[4]), byteLen >= 28, byteLen <= Self.maxClipCipherBytes,
              verifySession(tsStr: fields[1], nonce: fields[2], proof: fields[3], message: "CLIP_PUSH:\(fields[1]):\(fields[2]):\(byteLen)") else {
            reader.sendAndClose("DENIED\n")
            return
        }
        reader.readExact(byteLen, initial: leftover) { [weak self] data in
            guard let self,
                  let data,
                  let plain = self.decryptSessionData(data),
                  let text = String(data: plain, encoding: .utf8) else {
                reader.sendAndClose("ERR read\n")
                return
            }
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self.onClipboardReceived?(text)
            }
            reader.sendAndClose("OK\n")
            let preview = text.count > 48 ? String(text.prefix(48)) + "…" : text
            self.notifyStatus("Received encrypted clipboard from \(self.displayPhoneName()): \"\(preview)\"")
        }
    }

    private func handleFilePush(fields: [String], leftover: Data, reader: BufferedConnection) {
        // FILE_PUSH <ts> <nonce> <proof> <encNameB64> <plainByteLen>
        guard fields.count == 6,
              verifySession(tsStr: fields[1], nonce: fields[2], proof: fields[3], message: "FILE_PUSH:\(fields[1]):\(fields[2]):\(fields[4]):\(fields[5])"),
              let encName = b64DecodeData(fields[4]),
              let rawNameData = decryptSessionData(encName),
              let rawName = String(data: rawNameData, encoding: .utf8),
              let plainLen = Int64(fields[5]), plainLen >= 0, plainLen <= Self.maxFileBytes else {
            reader.sendAndClose("DENIED\n")
            return
        }

        let destURL = uniqueDestinationURL(for: rawName)
        FileManager.default.createFile(atPath: destURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: destURL) else {
            reader.sendAndClose("ERR file\n")
            return
        }

        let key = sessionAesKey()
        let totalMB = String(format: "%.1f", Double(plainLen) / (1024.0 * 1024.0))
        activeTransfer = reader
        _isTransferPaused = false
        DispatchQueue.main.async { [weak self] in self?.onTransferStateChanged?(true, false) }
        notifyStatus("Receiving \(destURL.lastPathComponent) (\(totalMB) MB, encrypted) from \(displayPhoneName())…")
        var lastReportTime = Date.distantPast

        reader.streamEncryptedChunks(
            expectedPlainBytes: plainLen,
            initial: leftover,
            key: key,
            to: handle,
            onProgress: { [weak self] received in
                guard let self else { return }
                let now = Date()
                if now.timeIntervalSince(lastReportTime) >= 0.5 {
                    lastReportTime = now
                    let recMB = String(format: "%.1f", Double(received) / (1024.0 * 1024.0))
                    let pct = plainLen > 0 ? Int((Double(received) / Double(plainLen)) * 100.0) : 100
                    self.notifyStatus("Receiving \(destURL.lastPathComponent): \(recMB) / \(totalMB) MB (\(pct)%)…")
                }
            },
            completion: { [weak self] success in
                try? handle.synchronize()
                try? handle.close()
                guard let self else { reader.close(); return }
                self.activeTransfer = nil
                self._isTransferPaused = false
                DispatchQueue.main.async { self.onTransferStateChanged?(false, false) }
                if success {
                    reader.sendAndClose("OK\n")
                    self.notifyStatus("Saved \(destURL.lastPathComponent) (\(totalMB) MB) to Downloads/NearDoc.")
                    DispatchQueue.main.async { self.onFileReceived?(destURL) }
                } else {
                    try? FileManager.default.removeItem(at: destURL)
                    reader.sendAndClose("ERR transfer\n")
                    self.notifyStatus("File transfer stopped or failed integrity check for \(destURL.lastPathComponent).")
                }
            }
        )
    }

    private func handleFilePull(fields: [String], reader: BufferedConnection) {
        // FILE_PULL <ts> <nonce> <proof> <fileId>
        guard fields.count == 5,
              verifySession(tsStr: fields[1], nonce: fields[2], proof: fields[3], message: "FILE_PULL:\(fields[1]):\(fields[2]):\(fields[4])"),
              let index = queuedFiles.firstIndex(where: { $0.id == fields[4] }) else {
            reader.sendAndClose("DENIED\n")
            return
        }
        let item = queuedFiles.remove(at: index)
        guard let handle = try? FileHandle(forReadingFrom: item.url) else {
            reader.sendAndClose("ERR missing\n")
            notifyStatus("Could not read \(item.name) to send to phone.")
            return
        }
        let key = sessionAesKey()
        notifyStatus("Sending \(item.name) (encrypted) to \(displayPhoneName())…")
        reader.sendHeaderAndStreamEncryptedFile(
            header: Data("OK \(item.size)\n".utf8),
            fileHandle: handle,
            key: key,
            chunkSize: Self.maxChunkPlainBytes
        ) { [weak self] ok in
            try? handle.close()
            guard let self else { return }
            if ok {
                self.notifyStatus("Sent \(item.name) to \(self.displayPhoneName()).")
            } else {
                self.notifyStatus("Failed sending \(item.name) to \(self.displayPhoneName()).")
            }
        }
    }

    // MARK: - Auth, Replay Protection & Crypto Helpers (called on ioQueue)

    private func displayPhoneName() -> String {
        _pairedDeviceName.isEmpty ? "your phone" : _pairedDeviceName
    }

    private func verifySession(tsStr: String, nonce: String, proof: String, message: String) -> Bool {
        guard !sessionToken.isEmpty,
              nonce.count >= 16,
              let ts = Int64(tsStr) else { return false }

        let nowSec = Int64(Date().timeIntervalSince1970)
        guard abs(nowSec - ts) <= Self.maxTimestampSkewSec else { return false }

        let now = Date()
        if seenNonces.count > 256 {
            let cutoff = now.addingTimeInterval(-Self.nonceTtlSec)
            seenNonces = seenNonces.filter { $0.value > cutoff }
        }
        if let prev = seenNonces[nonce], now.timeIntervalSince(prev) < Self.nonceTtlSec {
            return false
        }

        let expected = hmac(secret: sessionToken, value: message)
        guard constantTimeEqual(expected, proof) else { return false }
        seenNonces[nonce] = now
        return true
    }

    private func sessionAesKey() -> SymmetricKey {
        deriveKey(material: "\(sessionToken):aes-gcm-v2")
    }

    private func deriveKey(material: String) -> SymmetricKey {
        let digest = SHA256.hash(data: Data(material.utf8))
        return SymmetricKey(data: digest)
    }

    private func encryptSessionData(_ plain: Data) -> Data? {
        aesGcmSeal(plain, key: sessionAesKey())
    }

    private func decryptSessionData(_ combined: Data) -> Data? {
        aesGcmOpen(combined, key: sessionAesKey())
    }

    private func aesGcmSeal(_ plain: Data, key: SymmetricKey, aad: Data? = nil) -> Data? {
        do {
            let sealed: AES.GCM.SealedBox
            if let aad {
                sealed = try AES.GCM.seal(plain, using: key, authenticating: aad)
            } else {
                sealed = try AES.GCM.seal(plain, using: key)
            }
            return sealed.combined
        } catch {
            return nil
        }
    }

    private func aesGcmOpen(_ combined: Data, key: SymmetricKey, aad: Data? = nil) -> Data? {
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            if let aad {
                return try AES.GCM.open(box, using: key, authenticating: aad)
            } else {
                return try AES.GCM.open(box, using: key)
            }
        } catch {
            return nil
        }
    }

    private func hmac(secret: String, value: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        return HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: key)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }

    private static func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status != errSecSuccess {
            for i in 0..<byteCount { bytes[i] = UInt8.random(in: 0...255) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - macOS Keychain Storage

    private static func saveKeychainToken(_ token: String) {
        deleteKeychainToken()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(token.utf8)
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func loadKeychainToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteKeychainToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Encoding & File Path Helpers

    private func b64Encode(_ text: String) -> String {
        b64EncodeData(Data(text.utf8))
    }

    private func b64EncodeData(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func b64Decode(_ value: String) -> String? {
        guard let data = b64DecodeData(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func b64DecodeData(_ value: String) -> Data? {
        var padded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while padded.count % 4 != 0 { padded.append("=") }
        return Data(base64Encoded: padded)
    }

    private func uniqueDestinationURL(for rawName: String) -> URL {
        let sanitized = URL(fileURLWithPath: rawName).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = (sanitized.isEmpty || sanitized == "." || sanitized == "..") ? "received-file" : sanitized
        let folder = receivedFilesDirectory()
        var candidate = folder.appendingPathComponent(safeName)
        let ext = candidate.pathExtension
        let stem = ext.isEmpty ? safeName : String(safeName.dropLast(ext.count + 1))
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            candidate = folder.appendingPathComponent(nextName)
            counter += 1
        }
        return candidate
    }
}

/// Incremental TCP reader/writer for NWConnection supporting multi-GB AES-256-GCM chunked streaming.
private final class BufferedConnection {
    private let connection: NWConnection
    private var buffer = Data()
    private var paused = false
    private var cancelled = false
    private var resumeWork: (() -> Void)?

    func setPaused(_ value: Bool) {
        paused = value
        if !paused, let work = resumeWork {
            resumeWork = nil
            work()
        }
    }

    func cancelTransfer() {
        cancelled = true
        paused = false
        resumeWork = nil
        connection.cancel()
    }

    init(connection: NWConnection) {
        self.connection = connection
    }

    func readLine(completion: @escaping (String?, Data) -> Void) {
        if let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[..<newlineIndex]
            let leftover = Data(buffer[(newlineIndex + 1)...])
            buffer.removeAll()
            completion(String(data: lineData, encoding: .utf8), leftover)
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                if self.buffer.count > 16_384 {
                    completion(nil, Data())
                    return
                }
                if self.buffer.contains(0x0A) {
                    self.readLine(completion: completion)
                    return
                }
            }
            if isComplete || error != nil {
                completion(nil, Data())
            } else {
                self.readLine(completion: completion)
            }
        }
    }

    func readExact(_ count: Int, initial: Data, completion: @escaping (Data?) -> Void) {
        var collected = initial
        if collected.count >= count {
            completion(Data(collected.prefix(count)))
            return
        }
        func pump() {
            let remaining = count - collected.count
            connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 262_144)) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    collected.append(data)
                    if collected.count >= count {
                        completion(Data(collected.prefix(count)))
                        return
                    }
                }
                if isComplete || error != nil {
                    completion(nil)
                } else {
                    pump()
                }
            }
        }
        pump()
    }

    /// Reads framed AES-256-GCM chunks: [4-byte BE combinedLen][12-byte IV + ciphertext + 16-byte tag]
    /// with 8-byte BE chunkIndex as AAD, terminated by combinedLen == 0.
    func streamEncryptedChunks(
        expectedPlainBytes: Int64,
        initial: Data,
        key: SymmetricKey,
        to fileHandle: FileHandle,
        onProgress: @escaping (Int64) -> Void,
        completion: @escaping (Bool) -> Void
    ) {
        var pending = initial
        var receivedPlain: Int64 = 0
        var chunkIndex: UInt64 = 0
        var writeBuffer = Data()
        writeBuffer.reserveCapacity(2 * 1024 * 1024)
        let flushThreshold = 1_048_576
        let maxFrameLen = 262_144 + 28 + 64 // 256 KB plaintext + 12 IV + 16 tag + small margin

        func flushBuffer() -> Bool {
            guard !writeBuffer.isEmpty else { return true }
            do {
                try fileHandle.write(contentsOf: writeBuffer)
                writeBuffer.removeAll(keepingCapacity: true)
                return true
            } catch {
                return false
            }
        }

        func readAtLeast(_ needed: Int, then: @escaping (Bool) -> Void) {
            if self.cancelled { then(false); return }
            if pending.count >= needed { then(true); return }
            if self.paused {
                self.resumeWork = { readAtLeast(needed, then: then) }
                return
            }
            let missing = needed - pending.count
            let minLen = min(missing, 65_536)
            let maxLen = max(missing, 524_288)
            connection.receive(minimumIncompleteLength: minLen, maximumLength: maxLen) { data, _, isComplete, error in
                if self.cancelled { then(false); return }
                if let data, !data.isEmpty {
                    pending.append(data)
                    if pending.count >= needed {
                        then(true)
                        return
                    }
                }
                if isComplete || error != nil {
                    then(false)
                } else {
                    readAtLeast(needed, then: then)
                }
            }
        }

        func nextFrame() {
            readAtLeast(4) { ok in
                guard ok else { completion(false); return }
                let b0 = UInt32(pending[pending.startIndex])
                let b1 = UInt32(pending[pending.startIndex + 1])
                let b2 = UInt32(pending[pending.startIndex + 2])
                let b3 = UInt32(pending[pending.startIndex + 3])
                let frameLen = Int((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
                pending.removeFirst(4)

                if frameLen == 0 {
                    guard receivedPlain == expectedPlainBytes else { completion(false); return }
                    completion(flushBuffer())
                    return
                }
                guard frameLen >= 28 && frameLen <= maxFrameLen else {
                    completion(false)
                    return
                }

                readAtLeast(frameLen) { bodyOk in
                    guard bodyOk else { completion(false); return }
                    let combined = Data(pending.prefix(frameLen))
                    pending.removeFirst(frameLen)

                    var bigIndex = chunkIndex.bigEndian
                    let aad = Data(bytes: &bigIndex, count: 8)
                    guard let box = try? AES.GCM.SealedBox(combined: combined),
                          let plain = try? AES.GCM.open(box, using: key, authenticating: aad) else {
                        completion(false)
                        return
                    }

                    chunkIndex += 1
                    receivedPlain += Int64(plain.count)
                    if receivedPlain > expectedPlainBytes {
                        completion(false)
                        return
                    }
                    writeBuffer.append(plain)
                    if writeBuffer.count >= flushThreshold {
                        guard flushBuffer() else { completion(false); return }
                    }
                    onProgress(receivedPlain)
                    nextFrame()
                }
            }
        }

        nextFrame()
    }

    func sendHeaderAndStreamEncryptedFile(
        header: Data,
        fileHandle: FileHandle,
        key: SymmetricKey,
        chunkSize: Int,
        completion: @escaping (Bool) -> Void
    ) {
        var chunkIndex: UInt64 = 0
        connection.send(content: header, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else {
                self?.connection.cancel()
                completion(false)
                return
            }
            func sendNextChunk() {
                let plain = fileHandle.readData(ofLength: chunkSize)
                if plain.isEmpty {
                    let eof = Data([0, 0, 0, 0])
                    self.connection.send(content: eof, completion: .contentProcessed { endErr in
                        self.connection.cancel()
                        completion(endErr == nil)
                    })
                    return
                }
                var bigIndex = chunkIndex.bigEndian
                let aad = Data(bytes: &bigIndex, count: 8)
                guard let sealed = try? AES.GCM.seal(plain, using: key, authenticating: aad),
                      let combined = sealed.combined else {
                    self.connection.cancel()
                    completion(false)
                    return
                }
                chunkIndex += 1
                var lenBE = UInt32(combined.count).bigEndian
                var frame = Data(bytes: &lenBE, count: 4)
                frame.append(combined)
                self.connection.send(content: frame, completion: .contentProcessed { sendErr in
                    if sendErr != nil {
                        self.connection.cancel()
                        completion(false)
                    } else {
                        sendNextChunk()
                    }
                })
            }
            sendNextChunk()
        })
    }

    func sendAndClose(_ text: String) {
        sendAndClose(Data(text.utf8))
    }

    func sendAndClose(_ data: Data) {
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.connection.cancel()
        })
    }

    func close() {
        connection.cancel()
    }
}

private enum PairingError: LocalizedError {
    case noLocalAddress
    var errorDescription: String? {
        "No local Wi-Fi or Ethernet IPv4 address found on this Mac."
    }
}

private func localIPv4() -> String? {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let start = interfaces else { return nil }
    defer { freeifaddrs(interfaces) }

    var fallback: String?
    for item in sequence(first: start, next: { $0.pointee.ifa_next }) {
        let interface = item.pointee
        guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
        let flags = Int32(interface.ifa_flags)
        guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
        let name = String(cString: interface.ifa_name)
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
        let value = String(cString: host)
        guard !value.hasPrefix("169.254.") else { continue }
        if name == "en0" || name == "en1" { return value }
        if fallback == nil && (value.hasPrefix("192.168.") || value.hasPrefix("10.") || value.hasPrefix("172.")) {
            fallback = value
        }
    }
    return fallback
}
