import Foundation
import CryptoKit
import AppKit
import Observation
import SwiftUI

/// "Check for Updates": reads the latest GitHub release of the repo in Info.plist (FocalUpdateRepo),
/// downloads its Focal-<version>.dmg, checks it against the release's .sha256 file, copies the app out,
/// and swaps it in for the running bundle after Focal quits, then reopens it.
struct Release: Equatable {
    var version: String
    var notes: String
    var page: URL?
    var dmg: URL
    var sha256: URL?
}

enum Updater {
    enum Failure: LocalizedError {
        case noRepo, badFeed(String), noDMG, noChecksum, checksum, badPackage(String), cantInstall(String), tool(String)
        var errorDescription: String? {
            switch self {
            case .noRepo: "No update source is set for this build."
            case .badFeed(let s): "Couldn't read the latest release: \(s)"
            case .noDMG: "The latest release has no .dmg file."
            case .noChecksum: "The latest release has no .dmg.sha256 file, so it can't be checked. Nothing was installed."
            case .checksum: "The download doesn't match the release's checksum. Nothing was installed."
            case .badPackage(let s): "The downloaded app isn't usable: \(s)"
            case .cantInstall(let s): s
            case .tool(let s): s
            }
        }
    }

    static let bundleID = "local.focal.app"

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    static var repo: String? {
        let env = ProcessInfo.processInfo.environment["FOCAL_UPDATE_REPO"]
        let r = (env?.isEmpty == false ? env : nil) ?? Bundle.main.infoDictionary?["FocalUpdateRepo"] as? String
        return r?.isEmpty == false ? r : nil
    }

    /// FOCAL_UPDATE_FEED (any URL, used by tests) or the GitHub "latest release" API.
    static var feed: URL? {
        if let f = ProcessInfo.processInfo.environment["FOCAL_UPDATE_FEED"], !f.isEmpty { return URL(string: f) }
        return repo.flatMap { URL(string: "https://api.github.com/repos/\($0)/releases/latest") }
    }

    /// Numeric comparison of dotted versions; a leading "v" is ignored. "1.10" > "1.9".
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            let t = s.hasPrefix("v") || s.hasPrefix("V") ? String(s.dropFirst()) : s
            return t.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Parses a GitHub release JSON object.
    static func parse(_ data: Data) throws -> Release {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.badFeed("not JSON") }
        if let m = o["message"] as? String, o["tag_name"] == nil { throw Failure.badFeed(m) }
        guard let tag = o["tag_name"] as? String else { throw Failure.badFeed("no tag") }
        let assets = (o["assets"] as? [[String: Any]]) ?? []
        func asset(_ suffix: String) -> URL? {
            assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(suffix) == true }
                .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:))
        }
        guard let dmg = asset(".dmg") else { throw Failure.noDMG }
        let v = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        return Release(version: v, notes: o["body"] as? String ?? "",
                       page: (o["html_url"] as? String).flatMap(URL.init(string:)), dmg: dmg, sha256: asset(".dmg.sha256"))
    }

    static func latest() async throws -> Release {
        guard let feed else { throw Failure.noRepo }
        var req = URLRequest(url: feed, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Focal/\(current)", forHTTPHeaderField: "User-Agent")
        let (d, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode == 404 { throw Failure.badFeed("no published release yet") }
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw Failure.badFeed("HTTP \(h.statusCode)") }
        return try parse(d)
    }

    /// Where the running app would be replaced, or why it can't be.
    static func installTarget() -> Result<URL, Failure> {
        let b = Bundle.main.bundleURL
        guard b.pathExtension == "app" else { return .failure(.cantInstall("Updates work only for the installed app.")) }
        if Paths.isSourceBuild && ProcessInfo.processInfo.environment["FOCAL_UPDATE_ALLOW_SOURCE"] == nil {
            return .failure(.cantInstall("This copy was built from source. Update it with git pull and ./build.sh."))
        }
        if b.path.contains("/AppTranslocation/") {
            return .failure(.cantInstall("macOS is running Focal from a temporary location. Move Focal to Applications, open it from there, and try again."))
        }
        guard FileManager.default.isWritableFile(atPath: b.deletingLastPathComponent().path) else {
            return .failure(.cantInstall("Focal can't write to \(b.deletingLastPathComponent().path). Download the new .dmg from the release page instead."))
        }
        return .success(b)
    }

    static func sha256Hex(_ file: URL) throws -> String {
        let h = SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe))
        return h.map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads the release, verifies it, and copies Focal.app next to `target` (same volume, so the swap is a rename).
    /// Returns the staged app.
    static func prepare(_ r: Release, replacing target: URL) async throws -> URL {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("focal-update-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        guard let s = r.sha256 else { throw Failure.noChecksum }
        let (dl, _) = try await URLSession.shared.download(from: r.dmg)
        let dmg = tmp.appendingPathComponent("Focal.dmg")
        try fm.moveItem(at: dl, to: dmg)
        do {
            let (d, _) = try await URLSession.shared.data(from: s)
            let want = String(decoding: d, as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map { $0.lowercased() } ?? ""
            guard want.count == 64, try sha256Hex(dmg) == want else { throw Failure.checksum }
        }
        let mount = tmp.appendingPathComponent("mnt")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let src = mount.appendingPathComponent("Focal.app")
        guard let info = NSDictionary(contentsOf: src.appendingPathComponent("Contents/Info.plist")) else {
            throw Failure.badPackage("no Focal.app in the disk image")
        }
        guard info["CFBundleIdentifier"] as? String == bundleID else { throw Failure.badPackage("different app id") }
        guard info["CFBundleShortVersionString"] as? String == r.version else { throw Failure.badPackage("version doesn't match the release") }
        let staged = target.deletingLastPathComponent().appendingPathComponent(".Focal-update-\(r.version).app")
        try? fm.removeItem(at: staged)
        try run("/usr/bin/ditto", [src.path, staged.path])
        do { try run("/usr/bin/codesign", ["--verify", "--deep", staged.path]) }
        catch { try? fm.removeItem(at: staged); throw Failure.badPackage("code signature check failed") }
        return staged
    }

    /// Starts a helper that waits for this process to exit, swaps `staged` in for `target`
    /// (restoring the old app if anything fails), and optionally reopens it.
    static func scheduleSwap(staged: URL, target: URL, relaunch: Bool) throws {
        let script = """
        pid="$1"; new="$2"; old="$3"; reopen="$4"
        for i in $(seq 1 600); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
        bak="$old.previous"
        rm -rf "$bak"
        ok=1
        if mv "$old" "$bak" && mv "$new" "$old"; then rm -rf "$bak"; else ok=0; [ -e "$old" ] || mv "$bak" "$old"; rm -rf "$new"; fi
        if [ "$reopen" = 1 ]; then
          if [ "$ok" = 1 ]; then open "$old"; else open "$old" --args -updateFailed 1; fi
        fi
        exit 0
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "focal-update", String(getpid()), staged.path, target.path, relaunch ? "1" : "0"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let o = Pipe(), e = Pipe()
        p.standardOutput = o; p.standardError = e
        try p.run()
        let out = o.fileHandleForReading.readDataToEndOfFile()
        let err = e.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw Failure.tool("\((exe as NSString).lastPathComponent) failed: \(String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// UI state for the menu item and Settings.
@Observable @MainActor
final class UpdateCenter {
    enum Phase: Equatable { case idle, checking, upToDate, available(Release), installing, failed(String) }
    var phase: Phase = .idle

    func check(thenInstall: Bool = false) {
        phase = .checking
        Task {
            do {
                let r = try await Updater.latest()
                phase = Updater.isNewer(r.version, than: Updater.current) ? .available(r) : .upToDate
                if thenInstall, case .available(let r) = phase { install(r) }
            } catch { phase = .failed(error.localizedDescription) }
        }
    }

    /// Handles -updateFailed 1 (set by the swap helper) and the scripted-check arg
    /// -updates 1|install. Returns true when the update sheet should show.
    func launchArgs() -> Bool {
        let d = UserDefaults.standard
        if d.bool(forKey: "updateFailed") { reportSwapFailure(); return true }
        guard let u = d.string(forKey: "updates"), u == "1" || u == "install" else { return false }
        check(thenInstall: u == "install")
        return true
    }

    /// Shown after a relaunch when the helper couldn't replace the app.
    func reportSwapFailure() {
        phase = .failed("The update couldn't replace Focal at \(Bundle.main.bundleURL.path), so this version was kept. Download the new .dmg from the release page and drag it to Applications.")
    }

    func install(_ r: Release) {
        let target: URL
        switch Updater.installTarget() {
        case .success(let u): target = u
        case .failure(let e): phase = .failed(e.localizedDescription); return
        }
        phase = .installing
        Task {
            do {
                let staged = try await Updater.prepare(r, replacing: target)
                try Updater.scheduleSwap(staged: staged, target: target, relaunch: true)
                AppState.shared?.showUpdates = false
                NSApp.terminate(nil)
                // terminate can be ignored while a sheet is up; the helper only waits for this process to end.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { exit(0) }
            } catch { phase = .failed(error.localizedDescription) }
        }
    }
}

/// Version, check result, and the install button. Used in the "Check for Updates…" sheet and in Settings.
struct UpdateView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    var inSheet = false

    var body: some View {
        let u = app.updates
        VStack(alignment: .leading, spacing: 12) {
            if inSheet { Text("Software update").font(.racha(.title2, .semibold)) }
            LabeledContent("Installed version") { Text(Updater.current).font(.body.monospaced()) }
            Group {
                switch u.phase {
                case .idle:
                    Text(Updater.repo.map { "Updates come from github.com/\($0) releases." } ?? "No update source is set for this build.")
                        .foregroundStyle(.secondary)
                case .checking:
                    HStack { ProgressView().controlSize(.small); Text("Checking…").foregroundStyle(.secondary) }
                case .upToDate:
                    Label("Focal is up to date.", systemImage: "checkmark.circle.fill").foregroundStyle(Status.done.color)
                case .available(let r):
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Version \(r.version) is available.", systemImage: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
                        if !r.notes.isEmpty {
                            Text(r.notes).font(.racha(.callout)).lineLimit(8).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                        }
                        if let p = r.page { Link("Release page", destination: p).font(.racha(.callout)) }
                    }
                case .installing:
                    HStack { ProgressView().controlSize(.small); Text("Downloading and checking the update… Focal will reopen.").foregroundStyle(.secondary) }
                case .failed(let e):
                    Text(e).foregroundStyle(Status.blocked.color).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.racha(.callout))
            HStack {
                Spacer()
                if inSheet { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(u.phase == .installing) }
                if case .available(let r) = u.phase {
                    Button("Install \(r.version) and Relaunch") { u.install(r) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button("Check for Updates") { u.check() }
                        .disabled(u.phase == .checking || u.phase == .installing || Updater.repo == nil && Updater.feed == nil)
                }
            }
        }
    }
}
