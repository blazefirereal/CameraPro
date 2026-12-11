import Foundation
import CryptoKit
import CommonCrypto

enum VaultError: Error { case format, crypto, verify }

extension Notification.Name {
    static let vaultMessage = Notification.Name("camerapro.vaultMessage")
}

struct VaultSource {
    let url: URL
    let name: String
    let date: Date
}

struct VaultEntry: Identifiable {
    let name: String
    let date: Date
    let bytes: Int64
    var id: String { name }
}

// MARK: - Crypto helpers

enum VaultCrypto {
    /// Turns the PIN into a private key (slow on purpose, to make guessing harder).
    static func privateKey(pin: String, salt: Data) -> Curve25519.KeyAgreement.PrivateKey? {
        let keyLength = 32
        var derived = [UInt8](repeating: 0, count: keyLength)
        let saltBytes = [UInt8](salt)
        let saltLength = saltBytes.count
        let pinLength = pin.utf8.count
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            pin, pinLength,
            saltBytes, saltLength,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            200_000,
            &derived, keyLength)
        guard status == Int32(kCCSuccess) else { return nil }
        return try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(derived))
    }

    static func fileKey(_ secret: SharedSecret) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(),
            sharedInfo: Data("CPVAULT1".utf8),
            outputByteCount: 32)
    }
}

// MARK: - The encrypted file format
//
// Header (plain):  "CPVAULT1" + 16 bytes salt + 32 bytes public key
// Then for every backed-up file:
//   32 bytes  one-time public key
//   frame     encrypted "name\ndate"
//   frame...  encrypted 1 MB chunks of the file
//   frame     encrypted empty block = end of file (always exactly 28 bytes long)
// A frame is: 4 bytes length + AES-GCM sealed data.
// Adding files only needs the PUBLIC key, so auto backup never needs your PIN.
// Reading files back needs the PRIVATE key, which only exists if you type the PIN.

enum VaultFile {
    static let magic = Data("CPVAULT1".utf8)
    static let chunkSize = 1_048_576
    static let terminatorLength = 28

    static func ensureHeader(url: URL, salt: Data, pub: Data) throws {
        if FileManager.default.fileExists(atPath: url.path) { return }
        var h = magic
        h.append(salt)
        h.append(pub)
        try h.write(to: url, options: .atomic)
    }

    private static func frame(_ plain: Data, _ key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key)
        guard let combined = box.combined else { throw VaultError.crypto }
        var len = UInt32(combined.count).bigEndian
        var d = Data(bytes: &len, count: 4)
        d.append(combined)
        return d
    }

    /// Adds one file to the vault. If `verify` is true, it then reads the new record back,
    /// decrypts it and compares it with the original. On any problem the record is removed again.
    static func append(file src: URL, name: String, date: Date, to vault: URL,
                       recipient: Curve25519.KeyAgreement.PublicKey, verify: Bool) throws {
        let eph = Curve25519.KeyAgreement.PrivateKey()
        let secret = try eph.sharedSecretFromKeyAgreement(with: recipient)
        let key = VaultCrypto.fileKey(secret)

        let out = try FileHandle(forWritingTo: vault)
        defer { try? out.close() }
        let startOffset = try out.seekToEnd()

        let input = try FileHandle(forReadingFrom: src)
        defer { try? input.close() }

        var hasher = SHA256()
        do {
            var start = eph.publicKey.rawRepresentation
            let meta = "\(name)\n\(date.timeIntervalSince1970)"
            start.append(try frame(Data(meta.utf8), key))
            try out.write(contentsOf: start)

            while true {
                guard let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty else { break }
                hasher.update(data: chunk)
                try out.write(contentsOf: try frame(chunk, key))
            }
            try out.write(contentsOf: try frame(Data(), key))
            try out.synchronize()
        } catch {
            try? out.truncate(atOffset: startOffset)
            throw error
        }

        if verify {
            let expected = Data(hasher.finalize())
            let ok = (try? verifyRecord(vault: vault, offset: startOffset, key: key, expected: expected)) ?? false
            if !ok {
                try? out.truncate(atOffset: startOffset)
                throw VaultError.verify
            }
        }
    }

    private static func verifyRecord(vault: URL, offset: UInt64, key: SymmetricKey,
                                     expected: Data) throws -> Bool {
        let h = try FileHandle(forReadingFrom: vault)
        defer { try? h.close() }
        try h.seek(toOffset: offset + 32)
        guard try readFrame(h, key) != nil else { return false }
        var hasher = SHA256()
        while let plain = try readFrame(h, key) {
            if plain.isEmpty { return Data(hasher.finalize()) == expected }
            hasher.update(data: plain)
        }
        return false
    }

    private static func readExactly(_ h: FileHandle, _ n: Int) throws -> Data? {
        guard let d = try h.read(upToCount: n), d.count == n else { return nil }
        return d
    }

    private static func readFrame(_ h: FileHandle, _ key: SymmetricKey) throws -> Data? {
        guard let lenData = try readExactly(h, 4) else { return nil }
        let len = lenData.reduce(0) { ($0 << 8) | Int($1) }
        guard len > 0, len < 4_000_000 else { throw VaultError.format }
        guard let body = try readExactly(h, len) else { return nil }
        let box = try AES.GCM.SealedBox(combined: body)
        return try AES.GCM.open(box, using: key)
    }

    /// Skips the data frames of one record without decrypting. Returns the file size, or nil if cut off.
    private static func skipRecordBody(_ h: FileHandle) throws -> Int64? {
        var total: Int64 = 0
        while true {
            guard let lenData = try readExactly(h, 4) else { return nil }
            let len = lenData.reduce(0) { ($0 << 8) | Int($1) }
            guard len >= terminatorLength, len < 4_000_000 else { throw VaultError.format }
            let here = try h.offset()
            try h.seek(toOffset: here + UInt64(len))
            if len == terminatorLength { return total }
            total += Int64(len - terminatorLength)
        }
    }

    private static func openVault(_ vault: URL) throws -> FileHandle {
        let h = try FileHandle(forReadingFrom: vault)
        guard let head = try readExactly(h, 8 + 16 + 32), head.prefix(8) == magic else {
            try? h.close()
            throw VaultError.format
        }
        return h
    }

    private static func readMeta(_ h: FileHandle, privateKey: Curve25519.KeyAgreement.PrivateKey)
        throws -> (key: SymmetricKey, name: String, date: Date)? {
        guard let ephRaw = try readExactly(h, 32) else { return nil }
        let eph = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephRaw)
        let key = VaultCrypto.fileKey(try privateKey.sharedSecretFromKeyAgreement(with: eph))
        guard let metaPlain = try readFrame(h, key) else { return nil }
        let parts = String(decoding: metaPlain, as: UTF8.self).components(separatedBy: "\n")
        guard let rawName = parts.first, !rawName.isEmpty else { throw VaultError.format }
        let name = URL(fileURLWithPath: rawName).lastPathComponent
        let date = parts.count > 1 ? Date(timeIntervalSince1970: Double(parts[1]) ?? 0) : Date()
        return (key, name, date)
    }

    /// Lists what is inside the vault (needs the private key, so it needs the PIN).
    static func list(vault: URL, privateKey: Curve25519.KeyAgreement.PrivateKey) throws -> [VaultEntry] {
        let h = try openVault(vault)
        defer { try? h.close() }
        var entries: [VaultEntry] = []
        while let meta = try readMeta(h, privateKey: privateKey) {
            guard let size = try skipRecordBody(h) else { break }
            entries.append(VaultEntry(name: meta.name, date: meta.date, bytes: size))
        }
        return entries
    }

    /// Decrypts files from the vault into `dir`. With `onlyName`, restores just that one file.
    static func restore(vault: URL, privateKey: Curve25519.KeyAgreement.PrivateKey,
                        into dir: URL, onlyName: String? = nil) throws -> Int {
        let h = try openVault(vault)
        defer { try? h.close() }

        var restored = 0
        while let meta = try readMeta(h, privateKey: privateKey) {
            if let only = onlyName, only != meta.name {
                if try skipRecordBody(h) == nil { break }
                continue
            }

            let dest = dir.appendingPathComponent(meta.name)
            let tmp = dir.appendingPathComponent(".restore_" + UUID().uuidString)
            FileManager.default.createFile(atPath: tmp.path, contents: nil)
            let out = try FileHandle(forWritingTo: tmp)

            var complete = false
            while let plain = try readFrame(h, meta.key) {
                if plain.isEmpty { complete = true; break }
                try out.write(contentsOf: plain)
            }
            try? out.close()

            if complete && !FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.moveItem(at: tmp, to: dest)
                try? FileManager.default.setAttributes([.creationDate: meta.date], ofItemAtPath: dest.path)
                restored += 1
            } else {
                try? FileManager.default.removeItem(at: tmp)
            }
            if !complete { break }
            if onlyName != nil { break }
        }
        return restored
    }
}

// MARK: - Manager used by the screens

final class VaultManager: ObservableObject {
    static let shared = VaultManager()

    @Published private(set) var hasPIN = false
    @Published private(set) var hasVault = false
    @Published private(set) var backedUp: Set<String> = []
    @Published private(set) var backupBytes: Int64 = 0
    @Published private(set) var busy = false

    private let ud = UserDefaults.standard
    private let saltKey = "vaultPinSalt"
    private let pubKey = "vaultPublicKey"
    private let namesKey = "vaultBackedUpNames"
    private let queue = DispatchQueue(label: "camerapro.vault")

    var vaultURL: URL { GalleryStore.shared.dir.appendingPathComponent("Backup.cpvault") }

    private init() {
        let snap = snapshot()
        hasPIN = snap.pin
        hasVault = snap.vault
        backedUp = snap.names
        backupBytes = snap.size
    }

    private func snapshot() -> (pin: Bool, vault: Bool, names: Set<String>, size: Int64) {
        let path = vaultURL.path
        let exists = FileManager.default.fileExists(atPath: path)
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return (ud.data(forKey: pubKey) != nil, exists,
                Set(ud.stringArray(forKey: namesKey) ?? []), size)
    }

    func refresh() {
        let snap = snapshot()
        DispatchQueue.main.async {
            self.hasPIN = snap.pin
            self.hasVault = snap.vault
            self.backedUp = snap.names
            self.backupBytes = snap.size
        }
    }

    private func setBusy(_ value: Bool) {
        DispatchQueue.main.async { self.busy = value }
    }

    private func announce(_ text: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .vaultMessage, object: text)
        }
    }

    // MARK: PIN

    private func checkPIN(_ pin: String) -> Curve25519.KeyAgreement.PrivateKey? {
        guard let salt = ud.data(forKey: saltKey),
              let pub = ud.data(forKey: pubKey),
              let priv = VaultCrypto.privateKey(pin: pin, salt: salt),
              priv.publicKey.rawRepresentation == pub else { return nil }
        return priv
    }

    func verifyPIN(_ pin: String, completion: @escaping (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = self.checkPIN(pin) != nil
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func setPIN(_ pin: String, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let saltLength = 16
            var bytes = [UInt8](repeating: 0, count: saltLength)
            _ = SecRandomCopyBytes(kSecRandomDefault, saltLength, &bytes)
            let salt = Data(bytes)
            guard let priv = VaultCrypto.privateKey(pin: pin, salt: salt) else {
                DispatchQueue.main.async { completion("Could not set the PIN.") }
                return
            }
            self.ud.set(salt, forKey: self.saltKey)
            self.ud.set(priv.publicKey.rawRepresentation, forKey: self.pubKey)
            self.refresh()
            DispatchQueue.main.async { completion(nil) }
        }
    }

    func removePIN(_ pin: String, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            if FileManager.default.fileExists(atPath: self.vaultURL.path) {
                DispatchQueue.main.async { completion("Delete the encrypted backup first.") }
                return
            }
            guard self.checkPIN(pin) != nil else {
                DispatchQueue.main.async { completion("Wrong PIN.") }
                return
            }
            self.ud.removeObject(forKey: self.saltKey)
            self.ud.removeObject(forKey: self.pubKey)
            self.ud.removeObject(forKey: self.namesKey)
            self.ud.set(false, forKey: Key.autoBackup)
            self.refresh()
            DispatchQueue.main.async { completion(nil) }
        }
    }

    // MARK: Backup

    /// Returns how many files were added and how many failed the integrity check.
    private func appendToVault(_ files: [VaultSource]) throws -> (added: Int, failed: Int) {
        guard let salt = ud.data(forKey: saltKey), let pubData = ud.data(forKey: pubKey) else {
            throw VaultError.format
        }
        let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: pubData)
        try VaultFile.ensureHeader(url: vaultURL, salt: salt, pub: pubData)
        let verify = ud.bool(forKey: Key.verifyBackup)
        var names = Set(ud.stringArray(forKey: namesKey) ?? [])
        var added = 0
        var failed = 0
        for f in files where !names.contains(f.name) {
            guard FileManager.default.fileExists(atPath: f.url.path) else { continue }
            do {
                try VaultFile.append(file: f.url, name: f.name, date: f.date,
                                     to: vaultURL, recipient: pub, verify: verify)
                names.insert(f.name)
                ud.set(Array(names), forKey: namesKey)
                added += 1
            } catch VaultError.verify {
                failed += 1
            }
        }
        return (added, failed)
    }

    /// The "Back up now" button: adds everything not yet in the encrypted file.
    func backupAll(completion: @escaping (Int, String?) -> Void) {
        guard ud.data(forKey: pubKey) != nil else {
            completion(0, "Set a PIN in Settings first.")
            return
        }
        let files = GalleryStore.shared.items.map { VaultSource(url: $0.url, name: $0.id, date: $0.date) }
        setBusy(true)
        queue.async {
            do {
                let result = try self.appendToVault(files)
                self.refresh()
                self.setBusy(false)
                let err: String? = result.failed > 0
                    ? "\(result.failed) file(s) failed the integrity check and were NOT backed up."
                    : nil
                DispatchQueue.main.async { completion(result.added, err) }
            } catch {
                self.refresh()
                self.setBusy(false)
                DispatchQueue.main.async { completion(0, "Backup failed. Check free storage and try again.") }
            }
        }
    }

    /// Called automatically after each new private photo/video when Auto backup is on.
    func autoBackup(fileAt url: URL) {
        guard ud.bool(forKey: Key.autoBackup), ud.data(forKey: pubKey) != nil else { return }
        let src = VaultSource(url: url, name: url.lastPathComponent, date: Date())
        queue.async {
            let verify = self.ud.bool(forKey: Key.verifyBackup)
            do {
                let result = try self.appendToVault([src])
                self.refresh()
                if result.failed > 0 {
                    self.announce("Auto backup FAILED the check")
                } else if result.added > 0 && verify {
                    self.announce("Auto backup checked ✓")
                }
            } catch {
                self.refresh()
                self.announce("Auto backup failed")
            }
        }
    }

    // MARK: Restore and delete (all need the PIN)

    func restore(pin: String, completion: @escaping (Int, String?) -> Void) {
        setBusy(true)
        queue.async {
            guard let priv = self.checkPIN(pin) else {
                self.setBusy(false)
                DispatchQueue.main.async { completion(0, "Wrong PIN.") }
                return
            }
            do {
                let n = try VaultFile.restore(vault: self.vaultURL, privateKey: priv,
                                              into: GalleryStore.shared.dir)
                GalleryStore.shared.reload()
                self.setBusy(false)
                DispatchQueue.main.async { completion(n, nil) }
            } catch {
                GalleryStore.shared.reload()
                self.setBusy(false)
                DispatchQueue.main.async { completion(0, "The backup could not be read.") }
            }
        }
    }

    func listEntries(pin: String, completion: @escaping ([VaultEntry], String?) -> Void) {
        queue.async {
            guard let priv = self.checkPIN(pin) else {
                DispatchQueue.main.async { completion([], "Wrong PIN.") }
                return
            }
            do {
                let list = try VaultFile.list(vault: self.vaultURL, privateKey: priv)
                    .sorted { $0.date > $1.date }
                DispatchQueue.main.async { completion(list, nil) }
            } catch {
                DispatchQueue.main.async { completion([], "The backup could not be read.") }
            }
        }
    }

    func restoreOne(pin: String, name: String, completion: @escaping (String) -> Void) {
        queue.async {
            guard let priv = self.checkPIN(pin) else {
                DispatchQueue.main.async { completion("Wrong PIN.") }
                return
            }
            do {
                let n = try VaultFile.restore(vault: self.vaultURL, privateKey: priv,
                                              into: GalleryStore.shared.dir, onlyName: name)
                GalleryStore.shared.reload()
                DispatchQueue.main.async {
                    completion(n > 0 ? "Restored \(name)." : "\(name) is already in the gallery.")
                }
            } catch {
                DispatchQueue.main.async { completion("The backup could not be read.") }
            }
        }
    }

    func deleteBackup(pin: String, completion: @escaping (String?) -> Void) {
        queue.async {
            guard self.checkPIN(pin) != nil else {
                DispatchQueue.main.async { completion("Wrong PIN.") }
                return
            }
            try? FileManager.default.removeItem(at: self.vaultURL)
            self.ud.removeObject(forKey: self.namesKey)
            self.refresh()
            DispatchQueue.main.async { completion(nil) }
        }
    }
}
