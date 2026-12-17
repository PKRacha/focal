import Foundation
import SwiftUI
import AppKit
import CryptoKit
import CommonCrypto

/// Encrypted, compressed backups of the whole data folder, named with the date and time.
///
/// File layout (`.focalbackup`):
///   "FOCALBK1" (8 bytes) | salt (16) | PBKDF2 rounds (UInt32, big-endian) | AES-256-GCM box (nonce | ciphertext | tag)
/// The box holds a tar.gz of the data folder. Key = PBKDF2-HMAC-SHA256(password, salt, rounds).
/// The password is never stored; without it the backup can't be opened.
enum Backup {
    static let magic = Data("FOCALBK1".utf8)
    static let ext = "focalbackup"
    static let rounds: UInt32 = 600_000
    static let minPassword = 8

    enum Failure: LocalizedError {
        case shortPassword, notBackup, wrongPassword, noData, tool(String)
        var errorDescription: String? {
            switch self {
            case .shortPassword: "Use a password of at least \(Backup.minPassword) characters."
            case .notBackup: "This isn't a Focal backup file."
            case .wrongPassword: "Wrong password, or the file is damaged."
            case .noData: "The backup has no items folder."
            case .tool(let s): s
            }
        }
    }

    static func stamp(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        return f.string(from: d)
    }

    /// e.g. Focal-backup-2026-12-17_143005.focalbackup
    static func fileName(_ d: Date = Date()) -> String { "Focal-backup-\(stamp(d)).\(ext)" }

    static func key(_ password: String, salt: Data, rounds: UInt32) -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let pw = Array(password.utf8)
        _ = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw.map { CChar(bitPattern: $0) }, pw.count,
                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        }
        return SymmetricKey(data: out)
    }

    /// Compresses and encrypts `root` into `dest`. Returns the file size in bytes.
    @discardableResult
    static func create(from root: URL, to dest: URL, password: String) throws -> Int {
        guard password.count >= minPassword else { throw Failure.shortPassword }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("focal-backup-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let tgz = tmp.appendingPathComponent("data.tgz")
        try tar(["-czf", tgz.path, "--exclude", "./.focal-probe", "-C", root.path, "."])
        var salt = Data(count: 16)
        let rc = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard rc == errSecSuccess else { throw Failure.tool("Couldn't get random bytes.") }
        let box = try AES.GCM.seal(try Data(contentsOf: tgz), using: key(password, salt: salt, rounds: rounds))
        var r = rounds.bigEndian
        var out = magic + salt + Data(bytes: &r, count: 4)
        out += box.combined!
        try out.write(to: dest, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
        return out.count
    }

    /// Decrypts and unpacks a backup into a new temporary folder and returns it.
    static func extract(_ file: URL, password: String) throws -> URL {
        let d = try Data(contentsOf: file)
        guard d.count > 28 + 28, d.prefix(8) == magic else { throw Failure.notBackup }
        let salt = d.subdata(in: 8..<24)
        let r = d.subdata(in: 24..<28).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard r > 0, r <= 10_000_000 else { throw Failure.notBackup }
        let plain: Data
        do {
            plain = try AES.GCM.open(try AES.GCM.SealedBox(combined: d.subdata(in: 28..<d.count)),
                                     using: key(password, salt: salt, rounds: r))
        } catch { throw Failure.wrongPassword }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("focal-restore-\(UUID().uuidString)")
        let out = tmp.appendingPathComponent("data")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let tgz = tmp.appendingPathComponent("data.tgz")
        try plain.write(to: tgz)
        try tar(["-xzf", tgz.path, "-C", out.path])   // bsdtar refuses absolute and ../ paths by default
        try? fm.removeItem(at: tgz)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: out.appendingPathComponent("items").path, isDirectory: &isDir), isDir.boolValue else {
            try? fm.removeItem(at: tmp)
            throw Failure.noData
        }
        return out
    }

    /// Replaces `root` with the backup's contents. The current folder is kept beside it as
    /// `<name>-before-restore-<stamp>`, and that path is returned.
    @discardableResult
    static func restore(_ file: URL, password: String, into root: URL) throws -> URL {
        let fresh = try extract(file, password: password)
        defer { try? FileManager.default.removeItem(at: fresh.deletingLastPathComponent()) }
        let fm = FileManager.default
        let aside = root.deletingLastPathComponent().appendingPathComponent("\(root.lastPathComponent)-before-restore-\(stamp())")
        let hadRoot = fm.fileExists(atPath: root.path)
        if hadRoot { try fm.moveItem(at: root, to: aside) }
        do {
            try fm.moveItem(at: fresh, to: root)
        } catch {
            if hadRoot { try? fm.moveItem(at: aside, to: root) }
            throw error
        }
        return aside
    }

    private static func tar(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = args
        let e = Pipe()
        p.standardError = e
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let err = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw Failure.tool("tar failed: " + String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

// MARK: - UI

enum BackupMode: Identifiable {
    case backup, restore(URL)
    var id: String { if case .restore(let u) = self { "restore:" + u.path } else { "backup" } }
}

/// Asks for the password, then backs up (choosing where to save) or restores.
struct BackupSheet: View {
    @Environment(Store.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let mode: BackupMode
    var onDone: (String) -> Void
    @State private var pw = ""
    @State private var pw2 = ""
    @State private var busy = false
    @State private var error: String?

    var isBackup: Bool { if case .backup = mode { true } else { false } }
    var ready: Bool { !busy && pw.count >= Backup.minPassword && (!isBackup || pw == pw2) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isBackup ? "Back up data" : "Restore from backup").font(.racha(.title2, .semibold))
            if case .restore(let u) = mode {
                Text(u.lastPathComponent).font(.caption.monospaced()).foregroundStyle(.secondary)
                Text("This replaces everything in the data folder. Your current data is kept next to it as \(store.root.lastPathComponent)-before-restore-<date>.")
                    .font(.racha(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Makes one compressed, encrypted file of the whole data folder (items, history, today, status, context). Move it to cloud storage or a NAS. Without the password it can't be opened, so keep the password somewhere safe.")
                    .font(.racha(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            SecureField("Password (at least \(Backup.minPassword) characters)", text: $pw).textFieldStyle(.roundedBorder)
            if isBackup {
                SecureField("Repeat password", text: $pw2).textFieldStyle(.roundedBorder)
                if !pw2.isEmpty && pw != pw2 { Text("Passwords don't match.").font(.racha(.caption)).foregroundStyle(Status.blocked.color) }
            }
            if let error { Text(error).font(.racha(.caption)).foregroundStyle(Status.blocked.color) }
            HStack {
                if busy { ProgressView().controlSize(.small); Text("Working…").font(.racha(.callout)).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                Button(isBackup ? "Save Backup…" : "Restore") { go() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
        .padding(24).frame(width: 480)
    }

    func go() {
        error = nil
        let root = store.root, password = pw
        switch mode {
        case .backup:
            let p = NSSavePanel()
            p.nameFieldStringValue = Backup.fileName()
            p.canCreateDirectories = true
            guard p.runModal() == .OK, let dest = p.url else { return }
            busy = true
            Task.detached {
                let r = Result { try Backup.create(from: root, to: dest, password: password) }
                await MainActor.run {
                    busy = false
                    switch r {
                    case .success(let n):
                        onDone("Saved \(dest.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file))).")
                        NSWorkspace.shared.activateFileViewerSelecting([dest])
                        dismiss()
                    case .failure(let e): error = e.localizedDescription
                    }
                }
            }
        case .restore(let file):
            busy = true
            Task.detached {
                let r = Result { try Backup.restore(file, password: password, into: root) }
                await MainActor.run {
                    busy = false
                    switch r {
                    case .success(let aside):
                        store.load()
                        store.resetWatch()
                        app.today.reload(store)
                        app.sync.reload(store)
                        onDone("Restored \(file.lastPathComponent). Previous data is in \(aside.lastPathComponent).")
                        dismiss()
                    case .failure(let e): error = e.localizedDescription
                    }
                }
            }
        }
    }
}
