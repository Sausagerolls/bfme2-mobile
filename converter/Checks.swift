// What the Mac needs before a conversion can start. Only looks; every fix is started by the player. GPL-3.0.
import AppKit
import Foundation

struct Output {
    var code: Int32
    var text: String
}

enum Shell {
    /// Runs a program to its end, off the main thread.
    static func run(_ tool: String, _ args: [String], developer: String? = nil, folder: URL? = nil) async -> Output {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let p = Process(), pipe = Pipe()
                p.executableURL = URL(fileURLWithPath: tool)
                p.arguments = args
                if let folder { p.currentDirectoryURL = folder }
                var env = ProcessInfo.processInfo.environment
                if let developer { env["DEVELOPER_DIR"] = developer }
                p.environment = env
                p.standardOutput = pipe
                p.standardError = pipe
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    done.resume(returning: Output(code: -1, text: error.localizedDescription))
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                done.resume(returning: Output(code: p.terminationStatus, text: String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

enum Goal: String, CaseIterable, Identifiable {
    case iphone, android, mac, ipa
    var id: String { rawValue }
    var title: String {
        switch self {
        case .iphone: "Play on my iPhone or iPad"
        case .android: "Play on my Android phone"
        case .mac: "Play on this Mac"
        case .ipa: "Save an .ipa file"
        }
    }
    var detail: String {
        switch self {
        case .iphone: "Installs the game by cable. Free: an ordinary Apple Account is enough."
        case .android: "Installs the game by cable. Free, and no account is needed."
        case .mac: "Makes a Mac app with your game inside."
        case .ipa: "For people who already use AltStore or a similar installer."
        }
    }
    var symbol: String {
        switch self {
        case .iphone: "iphone.landscape"
        case .android: "candybarphone"
        case .mac: "desktopcomputer"
        case .ipa: "shippingbox"
        }
    }
    var needsXcode: Bool { self == .iphone || self == .ipa }
    var installs: Bool { self == .iphone || self == .android }
}

struct Need: Identifiable {
    enum State { case ok, missing, advice }
    var id: String
    var title: String
    var detail: String
    var state: State
    var button: String?
    var action: (@MainActor () -> Void)?
}

struct Phone: Identifiable, Hashable {
    var id: String
    var name: String
    var model: String
    var system: String
    var developerMode: Bool
    var paired: Bool
    var connected: Bool
}

/// What `python -m bfmeport android-phones` says about a phone.
struct Android: Identifiable, Hashable, Decodable {
    var id: String
    var state: String
    var name: String
    var system: String
    var api: Int
    var arm64: Bool
    var free: Int64
    var installed: Bool
}

struct Team: Identifiable, Hashable {
    var id: String
    var name: String
    var free: Bool
}

enum Checks {
    static let oldestXcode = 26

    /// The newest Xcode on this Mac: (its Developer folder, its version).
    static func xcode() -> (developer: String, version: String)? {
        var apps = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "com.apple.dt.Xcode")
        let usual = URL(fileURLWithPath: "/Applications/Xcode.app")
        if FileManager.default.fileExists(atPath: usual.path), !apps.contains(usual) { apps.append(usual) }
        let found = apps.compactMap { url -> (String, String)? in
            guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
                  let version = info["CFBundleShortVersionString"] as? String else { return nil }
            return (url.appendingPathComponent("Contents/Developer").path, version)
        }
        return found.max { $0.1.compare($1.1, options: .numeric) == .orderedAscending }
    }

    /// Where the compilers are: Xcode, or Apple's much smaller command line tools.
    static func developer(for goal: Goal) -> String? {
        if let x = xcode(), major(x.version) >= oldestXcode { return x.developer }
        let small = "/Library/Developer/CommandLineTools"
        return !goal.needsXcode && FileManager.default.fileExists(atPath: small + "/usr/bin/clang") ? small : nil
    }

    static func major(_ version: String) -> Int { Int(version.split(separator: ".").first ?? "") ?? 0 }

    static func teams() -> [Team] {
        guard let all = UserDefaults(suiteName: "com.apple.dt.Xcode")?.dictionary(forKey: "IDEProvisioningTeamByIdentifier") else { return [] }
        var seen = Set<String>()
        return all.values.flatMap { $0 as? [[String: Any]] ?? [] }.compactMap { t in
            guard let id = t["teamID"] as? String, seen.insert(id).inserted else { return nil }
            return Team(id: id, name: t["teamName"] as? String ?? id, free: (t["isFreeProvisioningTeam"] as? NSNumber)?.boolValue ?? false)
        }.sorted { ($0.free ? 1 : 0, $0.name) < ($1.free ? 1 : 0, $1.name) }
    }

    static func phones(developer: String) async -> [Phone] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bfme-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = await Shell.run("/usr/bin/xcrun", ["devicectl", "list", "devices", "--timeout", "8", "--json-output", file.path], developer: developer)
        guard let data = try? Data(contentsOf: file), let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (top["result"] as? [String: Any])?["devices"] as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            let h = d["hardwareProperties"] as? [String: Any] ?? [:], p = d["deviceProperties"] as? [String: Any] ?? [:]
            let c = d["connectionProperties"] as? [String: Any] ?? [:]
            guard h["reality"] as? String == "physical", ["iPhone", "iPad"].contains(h["deviceType"] as? String ?? ""),
                  let id = h["udid"] as? String else { return nil }
            return Phone(id: id, name: p["name"] as? String ?? "iPhone", model: h["marketingName"] as? String ?? "",
                         system: p["osVersionNumber"] as? String ?? "", developerMode: p["developerModeStatus"] as? String == "enabled",
                         paired: c["pairingState"] as? String == "paired",
                         connected: c["transportType"] != nil && c["tunnelState"] as? String != "unavailable")
        }.filter(\.connected)
    }

    /// Google's tool that talks to Android phones. It is fetched once its licence is accepted.
    static func hasAdb(_ workspace: URL) -> Bool {
        FileManager.default.fileExists(atPath: workspace.appendingPathComponent("toolchain/sdk/platform-tools/adb").path)
    }

    static func androids(_ workspace: URL, developer: String, get: Bool = false) async -> (phones: [Android], problem: String?) {
        let r = await Shell.run("/usr/bin/python3", ["-B", "-m", "bfmeport", "android-phones"] + (get ? ["--get"] : []), developer: developer, folder: workspace)
        // adb and the download may write lines before the list
        let lines = r.text.components(separatedBy: "\n")
        if r.code == 0, let start = lines.lastIndex(where: { $0 == "[" || $0 == "[]" }),
           let list = try? JSONDecoder().decode([Android].self, from: Data(lines[start...].joined(separator: "\n").utf8)) { return (list, nil) }
        return ([], r.text.split(separator: "\n").last.map(String.init) ?? "Android's tools did not answer")
    }

    @MainActor static func androidNeeds(_ phone: Android?, accepted: Bool, getting: Bool, problem: String?, accept: @escaping @MainActor () -> Void) -> [Need] {
        guard accepted else {
            return [Need(id: "android", title: "Google's Android tools", detail: "Free, fetched by this converter: with the build, about 13 GB in its own folder. Google asks you to accept its licence first.",
                         state: .missing, button: "Review…", action: accept)]
        }
        if getting { return [Need(id: "android", title: "Google's Android tools", detail: "Fetching the part that finds your phone…", state: .missing)] }
        if let problem {
            return [Need(id: "android", title: "Google's Android tools", detail: problem, state: .missing, button: "Try Again", action: accept)]
        }
        var out = [Need(id: "android", title: "Google's Android tools", detail: "Licence accepted. What is missing is downloaded during the conversion.", state: .ok)]
        guard let phone else {
            return out + [Need(id: "phone", title: "Your Android phone",
                               detail: "1. On the phone, open Settings > About phone and tap Build number seven times (on a Samsung it is under Software information).\n"
                                   + "2. In the new Developer options, turn on USB debugging.\n3. Plug the phone in with a cable that carries data. It appears here by itself.", state: .missing)]
        }
        func stop(_ title: String, _ detail: String) { out.append(Need(id: "phone", title: title, detail: detail, state: .missing)) }
        if phone.state == "unauthorized" {
            stop("Allow this Mac", "Unlock the phone and accept \u{201C}Allow USB debugging?\u{201D}. If it does not ask, unplug it and plug it in again.")
        } else if phone.state != "device" {
            stop("The phone is not answering", "Unplug it, unlock it and plug it in again.")
        } else if !phone.arm64 {
            stop("A 64-bit phone", "\(phone.name) has a processor the game cannot use.")
        } else if phone.api < 28 {
            stop("A newer Android", "\(phone.name) has Android \(phone.system). The game needs Android 9 or later.")
        } else if !phone.installed, phone.free < 10_000_000_000 {
            stop("Free space on \(phone.name)", "The game needs 10 GB and there is \(phone.free / 1_000_000_000) GB. Free some space on the phone first.")
        } else {
            out.append(Need(id: "phone", title: phone.name, detail: "Android \(phone.system), ready", state: .ok))
        }
        return out
    }

    @MainActor static func installTools() {
        Task { _ = await Shell.run("/usr/bin/xcode-select", ["--install"]) }
    }

    @MainActor static func openStorage() { open("x-apple.systempreferences:com.apple.settings.Storage") }

    @MainActor static func open(_ address: String) { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }

    @MainActor static func openXcode() {
        if let x = xcode() { NSWorkspace.shared.open(URL(fileURLWithPath: x.developer).deletingLastPathComponent().deletingLastPathComponent()) }
    }

    static func free(_ folder: URL) -> Int64 {
        // the folder may be a link to another drive, whose free space macOS reports only as the plain figure
        let values = try? folder.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    @MainActor static func needs(for goal: Goal, teams: [Team], phones: [Phone], phone: Phone?, workspace: URL, firstTime: Bool, android: [Need] = []) async -> [Need] {
        var out: [Need] = []
        let system = ProcessInfo.processInfo.operatingSystemVersion
        #if !arch(arm64)
        out.append(Need(id: "chip", title: "A Mac with Apple silicon", detail: "This Mac has an Intel processor, which cannot be used.", state: .missing))
        #endif
        if goal.needsXcode {
            let x = xcode()
            if x == nil || major(x!.version) < oldestXcode {
                out.append(Need(id: "xcode", title: x == nil ? "Xcode" : "A newer Xcode",
                                detail: "Apple's free app for building iPhone apps. A large download from the App Store: leave it running, then open Xcode once and let it finish setting up."
                                    + (system.majorVersion < 15 ? " Your macOS may need updating first." : ""),
                                state: .missing, button: "Get Xcode", action: { open("macappstore://apps.apple.com/app/xcode/id497799835") }))
                return out + [space(workspace, goal, firstTime)]
            }
            out.append(Need(id: "xcode", title: "Xcode \(x!.version)", detail: "Installed", state: .ok))
            let ready = await Shell.run("/usr/bin/xcrun", ["xcodebuild", "-checkFirstLaunchStatus"], developer: x!.developer)
            let sdk = await Shell.run("/usr/bin/xcrun", ["--sdk", "iphoneos", "--show-sdk-version"], developer: x!.developer)
            if ready.code != 0 {
                out.append(Need(id: "first", title: "Finish setting up Xcode", detail: "Open Xcode, accept its terms and let it install its components. Include iOS if it asks.",
                                state: .missing, button: "Open Xcode", action: openXcode))
            } else if sdk.code != 0 {
                out.append(Need(id: "sdk", title: "Xcode's iOS component", detail: "In Xcode, open Settings > Components and install iOS.",
                                state: .missing, button: "Open Xcode", action: openXcode))
            }
        } else {
            let has = developer(for: goal) != nil
            out.append(Need(id: "tools", title: "Apple's command line tools", detail: has ? "Installed" : "A free download from Apple. A window opens: choose Install.",
                            state: has ? .ok : .missing, button: has ? nil : "Install",
                            action: has ? nil : installTools))
        }
        if goal == .android, out.allSatisfy({ $0.state != .missing }) { out += android }
        if goal == .iphone, out.allSatisfy({ $0.state != .missing }) {
            out.append(teams.isEmpty
                ? Need(id: "account", title: "Your Apple Account in Xcode", detail: "In Xcode, open Settings > Accounts, press + and sign in with the account you use on your iPhone or iPad. It is free, and no developer membership is needed.",
                       state: .missing, button: "Open Xcode", action: openXcode)
                : Need(id: "account", title: "Apple Account", detail: "Signed in to Xcode", state: .ok))
            if let phone {
                if !phone.paired {
                    out.append(Need(id: "phone", title: "Trust this Mac", detail: "Unlock \(phone.name) and tap Trust.", state: .missing))
                } else if !phone.developerMode {
                    out.append(Need(id: "phone", title: "Developer Mode on \(phone.name)", detail: "On the device: Settings > Privacy & Security > Developer Mode, at the bottom. Turn it on and restart the device.", state: .missing))
                } else if phone.system.compare("16.0", options: .numeric) == .orderedAscending {
                    out.append(Need(id: "phone", title: "A newer iOS", detail: "\(phone.name) has iOS \(phone.system). The game needs iOS 16 or later.", state: .missing))
                } else {
                    out.append(Need(id: "phone", title: phone.name, detail: "\(phone.model), ready. It needs about 9 GB free.", state: .ok))
                }
            } else {
                out.append(Need(id: "phone", title: "Your iPhone or iPad", detail: "Plug it in with a cable, unlock it and tap Trust. It appears here by itself.", state: .missing))
            }
        }
        if goal == .ipa {
            out.append(Need(id: "installer", title: "An installer such as AltStore",
                            detail: "The file cannot be opened on an iPhone or iPad by itself. If you have no installer yet, \u{201C}Play on my iPhone or iPad\u{201D} is easier.",
                            state: .advice, button: "altstore.io", action: { open("https://altstore.io") }))
        }
        return out + [space(workspace, goal, firstTime)]
    }

    @MainActor static func space(_ folder: URL, _ goal: Goal, _ firstTime: Bool) -> Need {
        let ndk = folder.appendingPathComponent("toolchain/ndk/android-ndk-r28c").path
        let need: Int64 = (firstTime ? 8 : 4) + (goal == .android && !FileManager.default.fileExists(atPath: ndk) ? 4 : 0), have = free(folder) / 1_000_000_000
        if have >= need { return Need(id: "space", title: "Free space on this Mac", detail: "\(have) GB free", state: .ok) }
        return Need(id: "space", title: "Free space on this Mac", detail: "Building needs \(need) GB and there is \(have) GB. Free some space first.",
                    state: .missing, button: "Open Storage", action: openStorage)
    }
}
