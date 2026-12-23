// The converter's window. GPL-3.0.
import SwiftUI
import UniformTypeIdentifiers

@main
struct ConverterApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window("BFME Converter", id: "main") {
            Main(model: model)
                .frame(minWidth: 640, idealWidth: 700, minHeight: 620, idealHeight: 720)
                .onAppear { delegate.model = model }
        }
        .windowResizability(.contentMinSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    weak var model: Model?

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.working else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop the conversion?"
        alert.informativeText = "What was already downloaded and built is kept for next time."
        alert.addButton(withTitle: "Keep Going")
        alert.addButton(withTitle: "Stop and Quit")
        if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        model.stop()
        return .terminateNow
    }
}

struct Main: View {
    @ObservedObject var model: Model

    var body: some View {
        Group {
            switch model.page {
            case .choose: Choose(model: model)
            case .working: Working(model: model)
            case .finished: Finished(model: model)
            case .failed: Failed(model: model)
            }
        }
        .task {
            while !Task.isCancelled {
                await model.look()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
}

struct Choose: View {
    @ObservedObject var model: Model
    @State private var over = false
    @State private var help = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("What would you like to do?") {
                        VStack(spacing: 8) { ForEach(Goal.allCases) { goal in card(goal) } }
                    }
                    section("Your game files") { files }
                    if model.goal == .iphone && (model.phones.count > 1 || model.teams.count > 1) || model.goal == .android && model.androids.count > 1 { section("Use") { pickers } }
                    if model.goal == .iphone { section("Afterwards") { renewal } }
                    section("What you need") {
                        VStack(alignment: .leading, spacing: 12) {
                            if model.needs.isEmpty { HStack { ProgressView().controlSize(.small); Text("Checking this Mac…").foregroundStyle(.secondary) } }
                            ForEach(model.needs) { NeedRow(need: $0) }
                        }
                    }
                }
                .padding(24)
            }
            Divider()
            HStack {
                Text("The finished game contains your own game files. Please keep it to yourself.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(model.goal.installs ? "Install" : "Convert") { model.start() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(!model.ready)
            }
            .padding(16)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ goal: Goal) -> some View {
        let chosen = model.goal == goal
        return Button { model.goal = goal } label: {
            HStack(spacing: 14) {
                Image(systemName: goal.symbol).font(.title2).frame(width: 34).foregroundStyle(chosen ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(goal.title).fontWeight(.medium)
                    Text(goal.detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen ? Color.accentColor : .secondary)
            }
            .padding(12)
            .contentShape(Rectangle())
            .background(chosen ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var files: some View {
        HStack(spacing: 14) {
            Image(systemName: model.source == nil ? "folder.badge.plus" : "folder.fill").font(.title2).frame(width: 34).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.source?.lastPathComponent ?? "Drop your games here").fontWeight(.medium)
                Text(model.source == nil
                    ? "The folder with The Battle for Middle-earth II (1.06) and The Rise of the Witch-king (2.01), without mods, or bfme-game-files.tar"
                    : (model.source?.deletingLastPathComponent().path ?? ""))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { help = true } label: { Image(systemName: "questionmark.circle") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("How to get your game files")
                .popover(isPresented: $help) { FilesHelp() }
            Button(model.source == nil ? "Choose…" : "Change…") { model.chooseSource() }
        }
        .padding(12)
        .background(over ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.source = url
            return true
        } isTargeted: { over = $0 }
    }

    private var renewal: some View {
        Toggle(isOn: $model.renewal) {
            Text("Keep it from expiring with Renewal")
            Group {
                if Model.hasRenewal { Text("Renewal gets a copy of the app and installs it again before it expires. If its library is on a server, it keeps your game files there too and can put them back.") }
                else { Text("Needs [Renewal](https://github.com/Sausagerolls/renewal), a free tool for this Mac. Install it, then open this window again.") }
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .disabled(!Model.hasRenewal)
    }

    private var pickers: some View {
        Form {
            if model.goal == .android {
                Picker("Device", selection: $model.androidID) { ForEach(model.androids) { Text("\($0.name) (\($0.id))").tag($0.id) } }
            }
            if model.goal == .iphone, model.phones.count > 1 {
                Picker("Device", selection: $model.phoneID) { ForEach(model.phones) { Text("\($0.name) (\($0.model))").tag($0.id) } }
            }
            if model.goal == .iphone, model.teams.count > 1 {
                Picker("Account", selection: $model.teamID) { ForEach(model.teams) { Text($0.name + ($0.free ? " (free)" : "")).tag($0.id) } }
            }
        }
    }
}

struct FilesHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Getting your games from a PC").font(.headline)
            Text("1. On the Windows PC where the games are installed and patched (1.06 and 2.01), open C:\\Program Files (x86)\\Electronic Arts.")
            Text("2. Copy both game folders to a USB drive formatted as exFAT. They need about 10 GB.")
            Text("3. Plug the drive into this Mac and choose the folder that holds both.")
            Text("Only original, English versions work, without mods. Your files are only read, never changed.").foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 340).padding(18)
    }
}

struct NeedRow: View {
    var need: Need

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            switch need.state {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Ready")
            case .missing: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).accessibilityLabel("Needed")
            case .advice: Image(systemName: "info.circle.fill").foregroundStyle(.blue).accessibilityLabel("Advice")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(need.title)
                Text(need.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let button = need.button, let action = need.action { Button(button, action: action) }
        }
    }
}

struct StepList: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(model.steps) { step in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        switch step.state {
                        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).frame(width: 18)
                        case .running: ProgressView().controlSize(.small).frame(width: 18)
                        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red).frame(width: 18)
                        case .waiting: Image(systemName: "circle").foregroundStyle(.tertiary).frame(width: 18)
                        }
                        Text(step.title).foregroundStyle(step.state == .waiting ? .secondary : .primary)
                        Spacer()
                        if step.state == .running, let p = model.progress { Text(p, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary) }
                    }
                    if step.state == .running, let p = model.progress { ProgressView(value: p).padding(.leading, 28) }
                }
            }
        }
    }
}

struct LogView: View {
    @ObservedObject var model: Model

    var body: some View {
        DisclosureGroup("Details") {
            ScrollView {
                Text(model.log.suffix(200).joined(separator: "\n")).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(height: 180).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .defaultScrollAnchor(.bottom)
        }
    }
}

struct Working: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.goal == .iphone ? "Putting the game on your iPhone or iPad" : model.goal == .android ? "Putting the game on your phone" : "Making your game").font(.title2.bold())
                Text("The first time takes longest, because the tools are downloaded and the engine is built. You can use the Mac meanwhile."
                    + (model.goal == .iphone ? " Keep the phone plugged in and unlocked. If the Mac asks for your password to sign the app, choose Always Allow." : "")
                    + (model.goal == .android ? " Keep the phone plugged in. If it asks whether to install or check the app, allow it." : ""))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            StepList(model: model)
            LogView(model: model)
            Spacer()
            HStack { Spacer(); Button("Stop", role: .cancel) { model.stop() } }
        }
        .padding(24)
    }
}

struct Finished: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text(title).font(.title.bold())
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: note.0).frame(width: 22).foregroundStyle(.secondary)
                        Text(note.1).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer()
            HStack {
                Button("Back") { model.again() }
                Spacer()
                if !model.goal.installs { Button("Show in Finder") { model.reveal() }.buttonStyle(.borderedProminent) }
                if model.goal == .mac { Button("Play") { model.openResult() } }
                if model.goal == .iphone, model.result["kit"] != nil { Button("Show Renewal Copy") { model.revealKit() } }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        switch model.goal {
        case .iphone: "BFME II is on your iPhone or iPad"
        case .android: "BFME II is on your Android phone"
        case .mac: "Your Mac app is ready"
        case .ipa: "Your .ipa file is ready"
        }
    }

    private var notes: [(String, String)] {
        switch model.goal {
        case .iphone:
            var out: [(String, String)] = []
            if model.result["trust"] as? Bool == true {
                out.append(("hand.raised", "One last step on the device: open Settings > General > VPN & Device Management, tap your Apple Account and choose Trust. Then open BFME II."))
            } else if model.result["opened"] as? Bool == true {
                out.append(("play", "The game is opening on your device now. The first start takes a little longer."))
            } else {
                out.append(("play", "Open BFME II on your device. If it says the developer is not trusted, go to Settings > General > VPN & Device Management, tap your Apple Account and choose Trust."))
            }
            let until = (model.result["until"] as? String).flatMap { try? Date($0, strategy: .iso8601.year().month().day()) }
            let date = until.map { $0.formatted(date: .long, time: .omitted) }
            if model.team?.free ?? true {
                out.append(("calendar", "With a free account, Apple stops the app from opening after 7 days\(date.map { ", on \($0)" } ?? ""). Plug the phone in and press Install here again: it is quick, and your saved games stay."))
            } else if let date {
                out.append(("calendar", model.result["renewal"] as? Bool == true ? "The app opens until \(date). Renewal has a copy and installs it again before then." : "The app opens until \(date). Before then, plug the phone in and press Install here again: it is quick, and your saved games stay."))
            }
            if model.result["icloud"] as? Bool == true {
                out.append(("icloud", "Saved games are shared through iCloud with your other iPhones and iPads that have the game installed from this Mac, when they are signed in to the same iCloud account."))
            }
            if model.result["kit"] != nil {
                out.append(("pc", "To renew it from a Windows PC instead, take the folder \u{201C}BFME II renewal\u{201D} from Downloads. It holds the app without the game, and how to install it again with the same Apple Account."))
            }
            out.append(("exclamationmark.triangle", "Do not delete the app to renew it. That would delete your saved games too."))
            return out
        case .android:
            return [
                ("play", model.result["opened"] as? Bool == true ? "The game is opening on your phone now. The first start takes a little longer." : "Open BFME II on your phone."),
                ("arrow.clockwise", "To update the game later, press Install here again on this Mac. Your saved games stay."),
                ("exclamationmark.triangle", "Do not remove the app to update it. That would delete your saved games too."),
                ("lock", "You can turn USB debugging off again when you are done."),
            ]
        case .mac:
            return [("play", "Double-click BFME II to play. It works on its own: the converter and your original files are not needed any more.")]
        case .ipa:
            return [
                ("iphone", "AltStore: on this Mac, hold Option, click the AltServer icon in the menu bar, choose Sideload .ipa and pick the file. Use a cable, as it is large."),
                ("film", "The cutscenes are in a separate folder, because AltStore cannot open files over 4 GB. The game works without them. To add them, open the game once, then select your iPhone or iPad in Finder, open Files and drag the \u{201C}videos\u{201D} folder onto BFME II."),
            ]
        }
    }
}

struct Failed: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundStyle(.orange)
            Text("The conversion could not finish").font(.title2.bold())
            ScrollView { Text(model.message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 160)
            StepList(model: model)
            LogView(model: model)
            Spacer()
            HStack {
                Button("Back") { model.again() }
                Spacer()
                Button("Copy Log") { model.copyLog() }
                Button("Try Again") { model.start() }.buttonStyle(.borderedProminent).disabled(!model.ready)
            }
        }
        .padding(24)
    }
}
