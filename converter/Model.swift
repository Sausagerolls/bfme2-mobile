// Runs the conversion (bfmeport, in Python) and keeps what the window shows. GPL-3.0.
import AppKit
import SwiftUI

struct Step: Identifiable {
    enum State { case waiting, running, done, failed }
    var id: String
    var title: String
    var state: State = .waiting
}

@MainActor
final class Model: ObservableObject {
    enum Page { case choose, working, finished, failed }

    @Published var page = Page.choose
    @Published var goal: Goal { didSet { UserDefaults.standard.set(goal.rawValue, forKey: "goal"); Task { await look() } } }
    @Published var source: URL? { didSet { UserDefaults.standard.set(source?.path, forKey: "source") } }
    @Published var renewal = UserDefaults.standard.object(forKey: "renewal") as? Bool ?? true { didSet { UserDefaults.standard.set(renewal, forKey: "renewal") } }
    @Published var needs: [Need] = []
    @Published var phones: [Phone] = []
    @Published var phoneID = ""
    @Published var androids: [Android] = []
    @Published var androidID = ""
    @Published var teams: [Team] = []
    @Published var teamID = ""
    @Published var steps: [Step] = []
    @Published var progress: Double?
    @Published var message = ""
    @Published var result: [String: Any] = [:]
    @Published var log: [String] = []

    let workspace: URL
    private var task: Process?
    private var activity: NSObjectProtocol?
    private var looking = false
    private var getting = false
    private var unpacked = false
    private var androidProblem: String?
    private var androidAccepted = UserDefaults.standard.bool(forKey: "androidLicence")
    private var stopped = false
    private var started = false
    private var destination: URL?

    init() {
        goal = Goal(rawValue: UserDefaults.standard.string(forKey: "goal") ?? "") ?? .iphone
        if let path = UserDefaults.standard.string(forKey: "source"), FileManager.default.fileExists(atPath: path) { source = URL(fileURLWithPath: path) }
        if let other = ProcessInfo.processInfo.environment["BFME_WORKSPACE"] {
            workspace = URL(fileURLWithPath: other)
        } else {
            workspace = URL.applicationSupportDirectory.appendingPathComponent("BFME Converter")
        }
        try? FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    /// Renewal is a separate tool: github.com/Sausagerolls/renewal
    static var hasRenewal: Bool { FileManager.default.isExecutableFile(atPath: NSHomeDirectory() + "/Library/Application Support/Renewal/renewal.py") }

    var phone: Phone? { phones.first { $0.id == phoneID } }
    var android: Android? { androids.first { $0.id == androidID } }
    var team: Team? { teams.first { $0.id == teamID } }
    var ready: Bool { source != nil && !needs.isEmpty && needs.allSatisfy { $0.state != .missing } && (goal != .iphone || (phone != nil && team != nil))
        && (goal != .android || android != nil) }
    var working: Bool { page == .working }

    /// Looks at the Mac again. Called every few seconds, so that what was just installed ticks itself off.
    func look() async {
        guard page == .choose, !looking else { return }
        looking = true
        let asked = goal
        if goal == .iphone, let x = Checks.xcode(), Checks.major(x.version) >= Checks.oldestXcode {
            teams = Checks.teams()
            if team == nil { teamID = teams.first?.id ?? "" }
            phones = await Checks.phones(developer: x.developer)
            if phone == nil { phoneID = phones.first?.id ?? "" }
        }
        if goal == .android, androidAccepted, !getting, let developer = Checks.developer(for: goal) {
            if !Checks.hasAdb(workspace), androidProblem == nil {
                getAndroidTools(developer)
            } else if Checks.hasAdb(workspace) {
                if !unpacked {                 // an earlier version of the converter may have left its scripts here
                    try? unpack()
                    unpacked = true
                }
                let found = await Checks.androids(workspace, developer: developer)
                (androids, androidProblem) = (found.phones, found.problem)
                if android == nil { androidID = androids.first?.id ?? "" }
            }
        }
        let android = Checks.androidNeeds(android, accepted: androidAccepted, getting: getting, problem: androidProblem) { [weak self] in self?.reviewAndroid() }
        let first = !FileManager.default.fileExists(atPath: workspace.appendingPathComponent("toolchain/godot").path)
        let found = await Checks.needs(for: goal, teams: teams, phones: phones, phone: phone, workspace: workspace, firstTime: first, android: android)
        looking = false
        if asked != goal { return await look() }
        needs = found
        if ready, !started, ProcessInfo.processInfo.environment["BFME_START"] != nil {     // for testing: press the button
            started = true
            start()
        }
    }

    /// Fetches adb, so that the phone can be found before the conversion starts.
    private func getAndroidTools(_ developer: String) {
        getting = true
        Task {
            do {
                try unpack()
                androidProblem = await Checks.androids(workspace, developer: developer, get: true).problem
            } catch { androidProblem = error.localizedDescription }
            getting = false
            await look()
        }
    }

    private func reviewAndroid() {
        if !androidAccepted {
            let alert = NSAlert()
            alert.messageText = "Accept Google's licence for the Android tools?"
            alert.informativeText = "The converter downloads Android's SDK and NDK from Google, and Java from Eclipse Adoptium, into its own folder. "
                + "Using Google's tools means agreeing to the Android Software Development Kit License Agreement."
            alert.addButton(withTitle: "Read It")
            alert.addButton(withTitle: "Accept")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: return Checks.open("https://developer.android.com/studio/terms")
            case .alertSecondButtonReturn: break
            default: return
            }
            androidAccepted = true
            UserDefaults.standard.set(true, forKey: "androidLicence")
        }
        androidProblem = nil
        Task { await look() }
    }

    func chooseSource() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.message = "Choose the folder that holds both games, or the file bfme-game-files.tar"
        panel.prompt = "Choose"
        if panel.runModal() == .OK { source = panel.url }
    }

    func start() {
        guard ready, let source, let developer = Checks.developer(for: goal) else { return }
        var args = ["-u", "-m", "bfmeport", "convert", "--to", goal.rawValue, "--source", source.path]
        destination = nil
        if goal == .iphone {
            args += ["--device", phoneID, "--team", teamID]
            args.append(renewal && Model.hasRenewal ? "--renewal" : "--no-renewal")
            if let id = ProcessInfo.processInfo.environment["BFME_BUNDLE_ID"] { args += ["--bundle-id", id] }
        } else if goal == .android {
            args += ["--device", androidID]
        } else {
            guard let folder = chooseDestination() else { return }
            destination = folder
            args += ["--dest", folder.path]
        }
        do { try unpack() } catch {
            fail("The converter could not prepare its folder: \(error.localizedDescription)")
            return
        }
        log = []
        steps = []
        progress = nil
        stopped = false
        page = .working
        launch(args, developer: developer)
    }

    private func chooseDestination() -> URL? {
        if let folder = ProcessInfo.processInfo.environment["BFME_DEST"] { return URL(fileURLWithPath: folder) }     // for testing
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = goal == .mac ? URL(fileURLWithPath: "/Applications") : URL.downloadsDirectory
        panel.message = goal == .mac ? "Where should the game go? It needs about 8 GB." : "Where should the .ipa file go? It and the videos need about 6 GB."
        panel.prompt = "Save Here"
        guard panel.runModal() == .OK, let folder = panel.url else { return nil }
        if goal == .mac, (try? folder.resourceValues(forKeys: [.volumeSupportsSymbolicLinksKey]).volumeSupportsSymbolicLinks) != true {
            tell("That drive cannot hold Mac apps", "It uses a Windows format. Choose a folder on this Mac or on a drive in Mac format (APFS).")
            return nil
        }
        let name = goal == .mac ? "BFME II.app" : "BFME II.ipa"
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) {
            let alert = NSAlert()
            alert.messageText = "Replace \u{201C}\(name)\u{201D}?"
            alert.informativeText = "There is already one in \u{201C}\(folder.lastPathComponent)\u{201D}."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn { return nil }
        }
        return folder
    }

    private func tell(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    /// The scripts run from a folder of their own, because an app may not write inside itself.
    private func unpack() throws {
        guard let packed = Bundle.main.resourceURL?.appendingPathComponent("project") else { return }
        for name in ["bfmeport", "phone", "requirements.txt"] {
            let to = workspace.appendingPathComponent(name)
            if ProcessInfo.processInfo.environment["BFME_WORKSPACE"] != nil, FileManager.default.fileExists(atPath: to.path) { continue }
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.copyItem(at: packed.appendingPathComponent(name), to: to)
        }
    }

    private func launch(_ args: [String], developer: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = args
        p.currentDirectoryURL = workspace
        var env = ProcessInfo.processInfo.environment
        env["DEVELOPER_DIR"] = developer
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        for k in ["PYTHONPATH", "PYTHONHOME", "SDKROOT", "CFLAGS", "CXXFLAGS", "LDFLAGS"] { env[k] = nil }
        p.environment = env
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Converting the game")
        do { try p.run() } catch {
            fail(error.localizedDescription)
            return
        }
        task = p
        Task.detached { [weak self] in
            // the last lines have arrived once the loop ends
            do { for try await line in pipe.fileHandleForReading.bytes.lines { await self?.read(line) } } catch {}
            p.waitUntilExit()
            await self?.ended()
        }
    }

    private func read(_ line: String) {
        guard line.hasPrefix("@@"), let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(2).utf8)) as? [String: Any] else {
            log.append(line)
            if log.count > 4000 { log.removeFirst(1000) }
            // the compiler counts its files: [12/1972]
            if let m = line.firstMatch(of: #/^\[(\d+)/(\d+)\]/#), let a = Double(m.1), let b = Double(m.2), b > 0 { progress = a / b }
            return
        }
        switch event["event"] as? String {
        case "plan":
            steps = (event["steps"] as? [[String: String]] ?? []).map { Step(id: $0["id"] ?? "", title: $0["title"] ?? "") }
        case "step":
            progress = nil
            for i in steps.indices {
                if steps[i].state == .running { steps[i].state = .done }
                if steps[i].id == event["id"] as? String { steps[i].state = .running }
            }
        case "progress":
            progress = event["value"] as? Double
        case "done":
            for i in steps.indices { steps[i].state = .done }
            result = event
            page = .finished
        case "error":
            fail(event["message"] as? String ?? "")
        default: break
        }
    }

    private func ended() {
        task = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if stopped {
            page = .choose
        } else if page == .working {
            fail("The conversion stopped without saying why. The log has the details.")
        }
        if page == .choose { Task { await look() } }
    }

    private func fail(_ text: String) {
        if stopped { return }
        message = text
        for i in steps.indices where steps[i].state == .running { steps[i].state = .failed }
        page = .failed
    }

    func stop() {
        stopped = true
        task?.terminate()
    }

    func again() {
        page = .choose
        Task { await look() }
    }

    func reveal() {
        if let path = result["path"] as? String { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    }

    func revealKit() {
        if let path = result["kit"] as? String { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    }

    func openResult() {
        if let path = result["path"] as? String { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    }

    func copyLog() {
        NSPasteboard.general.clearContents()
        let text = log.suffix(400).joined(separator: "\n").replacingOccurrences(of: NSHomeDirectory(), with: "~")
        NSPasteboard.general.setString(message + "\n\n" + text, forType: .string)
    }
}
