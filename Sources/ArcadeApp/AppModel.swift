import AppKit
import SwiftUI
import Combine
import ArcadeKit
import WispChase

/// Installed game modules. To add a game: implement `ArcadeGame` in a new module and list it here.
enum GameCatalog {
    static let all: [GameDescriptor] = [
        GameDescriptor(WispChaseGame.self),
    ]
}

enum Screen: Equatable {
    case menu
    case game(Int)
    case highScores(Int)
}

/// Buttons along the bottom of the front-end menu (keyboard/gamepad focus moves with left/right).
enum MenuAction: Int, CaseIterable {
    case play, scores, settings, quit
    var title: String {
        switch self {
        case .play: return "PLAY"
        case .scores: return "HIGH SCORES"
        case .settings: return "SETTINGS"
        case .quit: return "QUIT"
        }
    }
}

/// The menu's live attract preview lives in its own object so only the preview view
/// re-renders at 30 Hz, not the whole menu.
final class PreviewModel: ObservableObject {
    @Published var image: NSImage?
}

/// App-level state: which screen is shown, menu navigation (keyboard + gamepad), audio, settings.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var screen: Screen = .menu
    @Published var selected = 0 { didSet { if selected != oldValue { resetPreview() } } }
    @Published var menuFocus: MenuAction = .play
    @Published var showSettings = false
    @Published var scoresVersion = 0
    let preview = PreviewModel()
    /// Gamepad/keyboard menu input is ignored while a screen transition runs (avoids the old and
    /// new screen both reading the shared input) and while a confirmation dialog is up.
    private var inputBlockedUntil = Date.distantPast
    var confirmingDialog = false
    /// The running game's host (weak): Back to Menu stops it at once, quit saves pending initials.
    weak var activeHost: GameHost?

    let settings = ArcadeSettings(
        systemReduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        systemDifferentiateWithoutColor: NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor)
    let store = HighScoreStore()
    let input = InputManager()
    let audio = ArcadeAudio()
    let games = GameCatalog.all
    private var menuTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private var previewGame: ArcadeGame?
    private var previewFB: Framebuffer?
    private var previewTick = 0

    init() {
        let s = settings
        settings.$volume.sink { [weak self] v in self?.audio.masterVolume = v }.store(in: &cancellables)
        settings.$muted.sink { [weak self] m in self?.audio.muted = m }.store(in: &cancellables)
        settings.$uiSounds.sink { [weak self] on in self?.audio.uiGain = on ? 1 : 0 }.store(in: &cancellables)
        Publishers.CombineLatest3(settings.$musicVolume, settings.$effectsVolume, settings.$ambientVolume)
            .sink { [weak self] m, e, a in self?.audio.busGains = BusGains(music: m, effects: e, ambient: a) }
            .store(in: &cancellables)
        settings.$bindings.sink { [weak self] b in
            KeyBindings.active = b
            self?.input.bindings = b
            // A key held across a rebind would otherwise never see its matching key-up.
            self?.input.accumulator.releaseAll()
        }.store(in: &cancellables)
        Publishers.CombineLatest(settings.$reducedFlashing, settings.$colorBlindMode)
            .sink { [weak self] r, c in self?.previewGame?.setOptions(GameOptions(reducedFlashing: r, colorBlind: c)) }
            .store(in: &cancellables)
        settings.$freePlay.sink { [weak self] fp in self?.previewGame?.setCabinet(CabinetStatus(credits: 0, freePlay: fp)) }
            .store(in: &cancellables)
        _ = s
        resetPreview()
    }

    private var started = false

    func start() {
        guard !started else { return }
        started = true
        input.start()
        audio.masterVolume = settings.volume
        audio.muted = settings.muted
        audio.busGains = settings.busGains
        audio.uiGain = settings.uiSounds ? 1 : 0
        audio.start()
        startMenuTimer()
    }

    private func startMenuTimer() {
        guard menuTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.menuTick() }
        t.tolerance = 0.002
        RunLoop.main.add(t, forMode: .common)
        menuTimer = t
    }

    private func stopMenuTimer() {
        menuTimer?.invalidate()
        menuTimer = nil
    }

    func shutdown() {
        activeHost?.finalizeBeforeExit()
        menuTimer?.invalidate()
        audio.submit(.silent)
        audio.stop()
        input.stop()
    }

    func ui(_ e: UIEffect) { audio.playUI(e) }

    // MARK: Navigation

    private func go(_ s: Screen) {
        input.accumulator.releaseAll()
        inputBlockedUntil = Date().addingTimeInterval(0.3)
        if case .game = s { stopMenuTimer() } else if started { startMenuTimer() }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            screen = s
        } else {
            withAnimation(.easeInOut(duration: 0.22)) { screen = s }
        }
    }

    func play(_ index: Int) {
        guard games.indices.contains(index) else { return }
        ui(.start)
        go(.game(index))
    }

    func exitGame() {
        guard case .game = screen else { return }
        // Stop the outgoing game immediately (it keeps drawing during the fade transition).
        if let h = activeHost {
            h.finalizeBeforeExit()
            h.setPaused(true)
            h.onSound = nil
            h.onUIEffect = nil
        }
        activeHost = nil
        audio.submit(.silent)
        scoresVersion += 1
        menuFocus = .play
        resetPreview()
        go(.menu)
    }

    func showScores(_ index: Int) {
        guard games.indices.contains(index) else { return }
        ui(.select)
        go(.highScores(index))
    }

    func backToMenu() {
        ui(.back)
        menuFocus = .play
        go(.menu)
    }

    func openSettings() {
        ui(.select)
        showSettings = true
    }

    func perform(_ a: MenuAction) {
        switch a {
        case .play: play(selected)
        case .scores: showScores(selected)
        case .settings: openSettings()
        case .quit: NSApp.terminate(nil)
        }
    }

    /// The app's main window (never a sheet, panel or tooltip).
    static var mainWindow: NSWindow? {
        if let w = NSApp.mainWindow, w.sheetParent == nil { return w }
        return NSApp.windows.first { $0.canBecomeMain && $0.sheetParent == nil && $0.collectionBehavior.contains(.fullScreenPrimary) }
            ?? NSApp.windows.first { $0.canBecomeMain && $0.sheetParent == nil }
    }

    func toggleFullscreen() {
        AppModel.mainWindow?.toggleFullScreen(nil)
    }

    /// Menu/high-score screens consume input here; the game screen consumes it in its render loop.
    private func menuTick() {
        if case .game = screen { return }
        guard !games.isEmpty else { return }
        if showSettings {
            // A gamepad can close Settings (Back, Pause or Start), so pad-only players aren't stuck.
            let f = input.nextFrame()
            if f.wasPressed(.back) || f.wasPressed(.pause) {
                ui(.back)
                showSettings = false
                input.captureNextKey = nil
            }
            return
        }
        guard NSApp.isActive else { return }
        if case .menu = screen, AppModel.mainWindow?.occlusionState.contains(.visible) ?? true { tickPreview() }
        let f = input.nextFrame()
        if Date() < inputBlockedUntil || confirmingDialog { return }
        switch screen {
        case .menu:
            if f.wasPressed(.up) && games.count > 1 { selected = (selected - 1 + games.count) % games.count; ui(.move) }
            if f.wasPressed(.down) && games.count > 1 { selected = (selected + 1) % games.count; ui(.move) }
            let n = MenuAction.allCases.count
            if f.wasPressed(.left) { menuFocus = MenuAction(rawValue: (menuFocus.rawValue - 1 + n) % n)!; ui(.move) }
            if f.wasPressed(.right) { menuFocus = MenuAction(rawValue: (menuFocus.rawValue + 1) % n)!; ui(.move) }
            if f.wasPressed(.start) { perform(menuFocus) }
            else if f.wasPressed(.coin) { play(selected) }
            else if f.wasPressed(.action) { showScores(selected) }
            else if f.wasPressed(.pause) { openSettings() }
        case .highScores:
            if f.wasPressed(.back) || f.wasPressed(.start) || f.wasPressed(.pause) { backToMenu() }
        case .game:
            break
        }
    }

    // MARK: Live attract preview in the menu

    private func resetPreview() {
        guard games.indices.contains(selected) else { return }
        let d = games[selected]
        let g = d.make(GameContext(highScore: store.topScore(for: d.info.id)))
        g.setHighScoreTable(store.entries(for: d.info.id))
        g.setCabinet(CabinetStatus(credits: 0, freePlay: settings.freePlay))
        g.setOptions(settings.gameOptions)
        // Skip the first second so the title already has something on it.
        for _ in 0..<60 { g.update(input: .none) }
        previewGame = g
        previewFB = Framebuffer(width: d.info.screenWidth, height: d.info.screenHeight)
        previewTick = 0
        renderPreview()
    }

    private func tickPreview() {
        guard let g = previewGame else { return }
        g.update(input: .none)
        previewTick &+= 1
        if previewTick % 2 == 0 { renderPreview() }
    }

    private func renderPreview() {
        guard let g = previewGame, let fb = previewFB else { return }
        g.render(into: fb)
        preview.image = AppModel.image(from: fb)
    }

    static func makePreview(_ d: GameDescriptor, highScore: Int = 0) -> NSImage {
        let g = d.make(GameContext(highScore: highScore))
        for _ in 0..<320 { g.update(input: .none) }
        let fb = Framebuffer(width: d.info.screenWidth, height: d.info.screenHeight)
        g.render(into: fb)
        return image(from: fb)
    }

    static func image(from fb: Framebuffer) -> NSImage {
        let data = fb.withUnsafeBytes { Data($0) }
        let provider = CGDataProvider(data: data as CFData)!
        let cg = CGImage(width: fb.width, height: fb.height, bitsPerComponent: 8, bitsPerPixel: 32,
                         bytesPerRow: fb.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return NSImage(cgImage: cg, size: NSSize(width: fb.width, height: fb.height))
    }
}
