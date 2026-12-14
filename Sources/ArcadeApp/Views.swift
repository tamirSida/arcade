import SwiftUI
import MetalKit
import ArcadeKit

private let neon = Color(red: 0.18, green: 0.90, blue: 0.84)
private let violet = Color(red: 0.42, green: 0.28, blue: 1.0)
private let gold = Color(red: 1.0, green: 0.88, blue: 0.29)
typealias ArcadeButton = ArcadeKit.Button
private let arcadeFont = Font.system(size: 14, weight: .bold, design: .monospaced)

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch model.screen {
            case .menu:
                MenuView()
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.985)))
            case let .game(i):
                GameScreenView(index: i)
                    .id(i)
                    .transition(reduceMotion ? .identity : .opacity)
            case let .highScores(i):
                HighScoresView(index: i)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .frame(minWidth: 600, minHeight: 680)
        .sheet(isPresented: $model.showSettings) {
            SettingsView().environmentObject(model).environmentObject(model.settings)
        }
    }
}

/// Key hint chip, e.g. [ENTER] PLAY.
struct KeyHint: View {
    let key: String
    let label: String
    var body: some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.14)))
            Text(label).font(.system(size: 11, design: .monospaced))
        }
        .foregroundStyle(.white.opacity(0.75))
        .accessibilityElement(children: .combine)
    }
}

/// Live attract preview; observes only the preview object, so the rest of the menu stays still.
struct PreviewView: View {
    @ObservedObject var preview: PreviewModel
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.06))
            if let img = preview.image {
                Image(nsImage: img)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 224, height: 288)
            }
        }
        .frame(width: 248, height: 312)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(violet.opacity(0.8), lineWidth: 2))
        .accessibilityElement()
        .accessibilityLabel("Live attract-mode preview")
    }
}

struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: ArcadeSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let keys = settings.bindings
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("ARCADE")
                    .font(.system(size: 46, weight: .heavy, design: .monospaced))
                    .foregroundStyle(neon)
                    .shadow(color: neon.opacity(0.8), radius: 10)
                    .accessibilityAddTraits(.isHeader)
                Text("SELECT A GAME")
                    .font(arcadeFont)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.top, 22)

            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(model.games.enumerated()), id: \.offset) { i, g in
                        Button {
                            model.selected = i
                            model.play(i)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text((model.selected == i ? "> " : "  ") + g.info.title)
                                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                                Text(g.info.subtitle)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.65))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(12)
                            .frame(width: 270, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(model.selected == i ? neon.opacity(0.08) : .clear))
                            .background(RoundedRectangle(cornerRadius: 8)
                                .stroke(model.selected == i ? neon : violet.opacity(0.5), lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(model.selected == i ? neon : .white)
                        .accessibilityLabel("\(g.info.title). \(g.info.subtitle)")
                        .accessibilityHint("Starts the game")
                        .accessibilityAddTraits(model.selected == i ? .isSelected : [])
                    }
                    Text("More cabinets coming soon...")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.leading, 4)
                    Spacer().frame(height: 8)
                    if model.games.indices.contains(model.selected) {
                        TopScoresView(gameID: model.games[model.selected].info.id)
                    }
                }
                // Live attract-mode preview in a little cabinet frame.
                PreviewView(preview: model.preview)
            }

            HStack(spacing: 12) {
                ForEach(MenuAction.allCases, id: \.rawValue) { a in
                    menuButton(a)
                }
            }
            .padding(.top, 4)

            HStack(spacing: 14) {
                KeyHint(key: keys.label(.start), label: "select")
                KeyHint(key: "←→", label: "choose")
                KeyHint(key: keys.label(.action), label: "scores")
                KeyHint(key: keys.label(.pause), label: "settings")
                KeyHint(key: "⌃⌘F", label: "full screen")
            }
            Spacer(minLength: 0)
        }
        .padding()
        // (A static glow: an endlessly animated shadow cost ~5% CPU while idle in the menu.)
    }

    func menuButton(_ a: MenuAction) -> some View {
        let focused = model.menuFocus == a
        return Button { model.menuFocus = a; model.perform(a) } label: {
            Text(a.title)
                .font(arcadeFont)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 5).fill(focused ? gold.opacity(0.16) : .clear))
                .background(RoundedRectangle(cornerRadius: 5).stroke(focused ? gold : violet, lineWidth: focused ? 2 : 1.5))
        }
        .buttonStyle(.plain)
        .foregroundStyle(focused ? gold : .white)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }
}

struct TopScoresView: View {
    @EnvironmentObject var model: AppModel
    let gameID: String

    var body: some View {
        let entries = model.store.entries(for: gameID)
        VStack(alignment: .leading, spacing: 3) {
            Text("TOP SCORES").font(arcadeFont).foregroundStyle(neon)
            if entries.isEmpty {
                Text("No scores yet. Be the first!").font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(Array(entries.prefix(5).enumerated()), id: \.offset) { i, e in
                Text(HighScoresView.row(i, e))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(i == 0 ? gold : .white)
            }
        }
        .id(model.scoresVersion)
    }
}

struct HighScoresView: View {
    @EnvironmentObject var model: AppModel
    let index: Int

    static func row(_ i: Int, _ e: HighScoreEntry?) -> String {
        func pad(_ s: String, _ n: Int) -> String { String(repeating: " ", count: max(0, n - s.count)) + s }
        let initials = (e?.initials ?? "---").padding(toLength: 3, withPad: " ", startingAt: 0)
        return "\(pad(String(i + 1), 2)).  \(initials)  \(pad(e.map { String($0.score) } ?? "-", 8))  L\(e.map { String($0.level) } ?? "-")"
    }
    @State private var confirmReset = false

    var body: some View {
        let info = model.games[index].info
        let entries = model.store.entries(for: info.id)
        VStack(spacing: 14) {
            Text(info.title).font(.system(size: 30, weight: .heavy, design: .monospaced)).foregroundStyle(neon)
                .shadow(color: neon.opacity(0.6), radius: 8)
            Text("HIGH SCORES").font(arcadeFont).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<HighScoreStore.maxEntries, id: \.self) { i in
                    let e = i < entries.count ? entries[i] : nil
                    Text(HighScoresView.row(i, e))
                        .font(.system(size: 16, design: .monospaced))
                        .foregroundStyle(i == 0 && e != nil ? gold : (e == nil ? .white.opacity(0.6) : .white))
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 8).stroke(violet.opacity(0.6), lineWidth: 1.5))
            .id(model.scoresVersion)
            HStack(spacing: 12) {
                Button("BACK") { model.backToMenu() }
                Button("RESET SCORES…") { confirmReset = true; model.confirmingDialog = true }
            }
            .font(arcadeFont)
            KeyHint(key: model.settings.bindings.label(.start), label: "or \(model.settings.bindings.label(.back)) to return")
        }
        .onChange(of: confirmReset) { _, v in if !v { model.confirmingDialog = false } }
        .confirmationDialog("Reset all high scores for \(info.title)?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                model.store.reset(gameID: info.id)
                model.scoresVersion += 1
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: ArcadeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var capturing: (ArcadeButton, Int)? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.title2.bold())
                Spacer()
                Button("Done") { close() }.keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)
            Form {
                Section("Display") {
                    Toggle("CRT scanlines", isOn: $settings.crtFilter)
                    LabeledContent("Scanline strength") {
                        HStack {
                            Slider(value: $settings.scanlineStrength, in: 0...1).disabled(!settings.crtFilter)
                            Text("\(Int((settings.scanlineStrength * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                    }
                    Toggle("Screen glow", isOn: $settings.screenGlow)
                    Toggle("Cabinet bezel", isOn: $settings.bezel)
                    Toggle("Integer scaling (pixel-perfect)", isOn: $settings.integerScaling)
                    Text("On: every game pixel is an exact block of screen pixels. Off: fills more of the window with sharp, evenly smoothed scaling.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Start in full screen", isOn: $settings.startFullscreen)
                    Toggle("Show FPS", isOn: $settings.showFPS)
                    HStack {
                        Button("Toggle Full Screen Now") { model.toggleFullscreen() }
                        Spacer()
                        Button("Reset Display") { settings.resetDisplay() }
                    }
                }
                Section("Sound") {
                    volumeRow("Master", $settings.volume)
                    volumeRow("Music", $settings.musicVolume)
                    volumeRow("Effects", $settings.effectsVolume)
                    volumeRow("Siren / ambience", $settings.ambientVolume)
                    Toggle("Interface sounds", isOn: $settings.uiSounds)
                    Toggle("Mute", isOn: $settings.muted)
                    HStack { Spacer(); Button("Reset Sound") { settings.resetSound() } }
                }
                Section("Cabinet") {
                    Toggle("Free play (no coins needed)", isOn: $settings.freePlay)
                    Text("PLAY in the menu always starts a game. After game over, insert a coin (\(settings.bindings.label(.coin)) or gamepad Y) and press Start, or turn on free play.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Accessibility") {
                    Toggle("Reduce flashing", isOn: $settings.reducedFlashing)
                    Text("Replaces blinking and strobing with steady changes. Defaults to on when macOS Reduce Motion is on.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Colour-blind friendly palette", isOn: $settings.colorBlindMode)
                    Text("Distinct colours for each chaser plus 1-4 pips that identify them without colour.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    ForEach(ArcadeButton.allCases, id: \.rawValue) { b in
                        HStack {
                            Text(b.displayName).frame(width: 130, alignment: .leading)
                            Spacer()
                            ForEach(0..<KeyBindings.slots, id: \.self) { slot in keyCell(b, slot) }
                        }
                    }
                    if !settings.bindings.unboundButtons.isEmpty {
                        Text("No key for: " + settings.bindings.unboundButtons.map(\.displayName).joined(separator: ", "))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    HStack {
                        Text(capturing == nil ? "Click a key box, then press the new key." : "Press a key… (Esc cancels)")
                            .font(.caption).foregroundStyle(capturing == nil ? .secondary : Color.orange)
                        Spacer()
                        Button("Reset Keys") { cancelCapture(); settings.bindings = .defaults }
                    }
                    Text("Gamepad: stick / D-pad move · A start · B back · X action · Y coin · Menu pause")
                        .font(.caption).foregroundStyle(.secondary)
                    if !model.input.controllerNames.isEmpty {
                        Text("Connected: " + model.input.controllerNames.joined(separator: ", ")).font(.caption)
                    }
                } header: {
                    Text("Controls")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 560, height: 640)
        .onDisappear { cancelCapture() }
    }

    func volumeRow(_ title: String, _ v: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: v, in: 0...1)
                Text("\(Int((v.wrappedValue * 100).rounded()))%").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
    }

    func keyCell(_ b: ArcadeButton, _ slot: Int) -> some View {
        let codes = settings.bindings.keys(for: b)
        let isCapturing = capturing.map { $0.0 == b && $0.1 == slot } ?? false
        let label = isCapturing ? "…" : (slot < codes.count ? KeyBindings.keyName(codes[slot]) : "—")
        return SwiftUI.Button {
            startCapture(b, slot)
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(width: 80)
        }
        .buttonStyle(.bordered)
        .tint(isCapturing ? .orange : nil)
        .contextMenu {
            SwiftUI.Button("Clear") { settings.bindings.clear(b, slot: slot) }
        }
    }

    func startCapture(_ b: ArcadeButton, _ slot: Int) {
        capturing = (b, slot)
        model.input.captureNextKey = { code in
            DispatchQueue.main.async {
                if let code { settings.bindings.assign(code, to: b, slot: slot) }
                capturing = nil
            }
        }
    }

    func cancelCapture() {
        model.input.captureNextKey = nil
        capturing = nil
    }

    func close() {
        cancelCapture()
        model.showSettings = false
        dismiss()
    }
}

/// Hosts the Metal game screen for one game module.
struct GameScreenView: NSViewRepresentable {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: ArcadeSettings
    let index: Int

    final class Coordinator {
        var screen: MetalScreen?
        var host: GameHost?
        var cancellables: [Any] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func style(_ s: ArcadeSettings) -> ScreenStyle {
        ScreenStyle(crt: s.crtFilter, scanlines: s.scanlineStrength, glow: s.screenGlow, bezel: s.bezel, integerScaling: s.integerScaling)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = GameMTKView()
        let host = GameHost(descriptor: model.games[index], store: model.store)
        let audio = model.audio
        host.onSound = { audio.submit($0) }
        host.onUIEffect = { audio.playUI($0) }
        host.showFPS = settings.showFPS
        host.settings = settings
        model.activeHost = host
        guard let screen = MetalScreen(host: host, input: model.input) else {
            // Metal unavailable: don't strand the player on a black screen.
            let m = model
            DispatchQueue.main.async { m.exitGame() }
            return view
        }
        // Instant start: PLAY from the menu drops straight into a game.
        host.startImmediately()
        screen.style = GameScreenView.style(settings)
        let m = model
        screen.onExit = { m.exitGame() }
        // Settings sheet up: the game gets no input; Back/Pause on a gamepad closes the sheet.
        screen.inputBlocked = { m.showSettings }
        screen.onBlockedInput = { f in
            if f.wasPressed(.back) || f.wasPressed(.pause) {
                DispatchQueue.main.async { m.showSettings = false; m.input.captureNextKey = nil }
            }
        }
        view.device = screen.device
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        // Content changes at 60 Hz; on 120 Hz displays extra frames would only repeat the texture.
        view.preferredFramesPerSecond = 60
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        if let layer = view.layer as? CAMetalLayer {
            layer.displaySyncEnabled = true
            layer.maximumDrawableCount = 3
        }
        view.delegate = screen
        context.coordinator.screen = screen
        context.coordinator.host = host
        // Pause when the app loses focus, is hidden, minimised or fully occluded; cut sound at once.
        let pauseNow: (Notification) -> Void = { [weak host] note in
            if note.name == NSWindow.didChangeOcclusionStateNotification,
               let w = note.object as? NSWindow, w.occlusionState.contains(.visible) { return }
            host?.setPaused(true)
            host?.onSound?(.silent)
        }
        let nc = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSApplication.didHideNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
            context.coordinator.cancellables.append(nc.addObserver(forName: name, object: nil, queue: .main, using: pauseNow))
        }
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.screen?.style = GameScreenView.style(settings)
        context.coordinator.host?.showFPS = settings.showFPS
        // Settings sheet over a running game: pause it so keys/time don't leak into play.
        if model.showSettings { context.coordinator.host?.setPaused(true) }
    }

    static func dismantleNSView(_ nsView: MTKView, coordinator: Coordinator) {
        nsView.isPaused = true
        nsView.delegate = nil
        for o in coordinator.cancellables { if let o = o as? NSObjectProtocol { NotificationCenter.default.removeObserver(o) } }
        coordinator.cancellables.removeAll()
        coordinator.host?.finalizeBeforeExit()
        coordinator.host?.onSound?(.silent)
        coordinator.host?.onSound = nil
        coordinator.host?.onUIEffect = nil
        coordinator.screen = nil
        coordinator.host = nil
    }
}
