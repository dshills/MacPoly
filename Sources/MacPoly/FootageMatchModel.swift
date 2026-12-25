import AVFoundation
import Observation
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// What the panel "Match Video" knows. Nothing changes in the project until the scene is set up.
@MainActor @Observable
final class FootageMatchModel {
    static let formats = ["mp4", "mov", "m4v"]
    /// What a click in the picture does.
    enum Tool: Hashable { case floor, size }
    struct Watching {
        let name: String
        var share = 0.0
        var isSolving = false
        var picture: CGImage?
        var places = [SIMD2<Double>]()
        /// Of the movie, for the places.
        var width = 1.0
    }
    struct Line: Equatable { var from: SIMD2<Double>; var to: SIMD2<Double> }

    let editor: DocumentEditorState
    private(set) var watching: Watching?
    private(set) var match: FootageMatch?
    /// The solution with a floor. Nil until a floor is known.
    private(set) var placed: FootageSolution?
    private(set) var problem: String?
    private(set) var picture: CGImage?
    var tool = Tool.floor
    var frame = 0 { didSet { if frame != oldValue { showPicture() } } }
    private(set) var isPlaying = false
    /// The known length: two places in the picture of one frame.
    private(set) var line: (Line, frame: Int)?
    /// How long it is, in meters.
    private(set) var length = 1.0
    @ObservationIgnored private var click: (pixel: SIMD2<Double>, frame: Int)?
    /// Meters for each unit of the solution, once something was measured.
    @ObservationIgnored private var scale: Double?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var playing: Task<Void, Never>?
    @ObservationIgnored private var showing: Task<Void, Never>?
    @ObservationIgnored private var pictures: ClipPictures?
    @ObservationIgnored private var turn = UUID()

    init(_ editor: DocumentEditorState) { self.editor = editor }

    static func canRead(_ url: URL) -> Bool { formats.contains(url.pathExtension.lowercased()) }
    var frames: ClosedRange<Int> { match.map { $0.solution.firstFrame...($0.solution.firstFrame + max(1, $0.solution.poses.count) - 1) } ?? 0...0 }
    var isMeasured: Bool { scale != nil }
    /// The picture on its way is not here yet.
    var isShowingOlder: Bool { showing != nil }

    // MARK: Matching

    func read(_ url: URL) {
        stop()
        let turn = UUID()
        self.turn = turn
        (match, placed, problem, picture, line, click, scale) = (nil, nil, nil, nil, nil, nil, nil)
        tool = .floor
        watching = Watching(name: url.lastPathComponent)
        work = Task {
            do {
                let job = Task.detached(priority: .userInitiated) { [weak self] in
                    try await FootageMovie.match(url, pictures: true) { step in
                        // Without a picture there is nothing new to see.
                        if case .following(_, _, _, nil) = step { return }
                        Task { @MainActor in self?.show(step, turn) }
                    }
                }
                let found = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard self.turn == turn else { return }
                watching = nil
                match = found
                pictures = ClipPictures(found.clip)
                do { placed = try found.solution.standing() } catch { problem = error.localizedDescription }
                frame = frames.lowerBound + frames.count / 2
                showPicture()
            } catch {
                guard self.turn == turn else { return }
                watching = nil
                if !(error is CancellationError) { problem = error.localizedDescription }
            }
        }
    }

    private func show(_ step: FootageMovie.Step, _ turn: UUID) {
        guard self.turn == turn, watching != nil else { return }
        switch step {
        case .following(let done, let places, let width, let picture):
            watching?.share = done * 0.8
            watching?.places = places
            watching?.width = Double(width)
            watching?.picture = picture
        case .solving(let done):
            watching?.isSolving = true
            watching?.share = 0.8 + done * 0.2
        }
    }

    func stop() {
        turn = UUID()
        work?.cancel()
        showing = nil
        pause()
        watching = nil
    }

    // MARK: Floor and size

    /// A click in the picture, in pixels of the movie.
    func pick(_ pixel: SIMD2<Double>) {
        guard let match, tool == .floor else { return }
        pause()
        do {
            placed = try match.solution.standing(at: (pixel, frame), scale: scale)
            click = (pixel, frame)
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    /// Draws the known length. The size changes when the hand lets go.
    func measure(from: SIMD2<Double>, to: SIMD2<Double>, isDone: Bool) {
        guard tool == .size, placed != nil else { return }
        pause()
        line = (Line(from: from, to: to), frame)
        guard isDone else { return }
        if simd_distance(from, to) < 8 { line = nil } else { size(length) }
    }

    /// Says how long the line is.
    func size(_ meters: Double) {
        guard let match, let placed, let line else { return }
        do {
            let sized = try placed.sized(from: line.0.from, to: line.0.to, frame: line.frame, meters: meters)
            self.placed = sized
            length = meters
            scale = sized.scale(over: match.solution)
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    /// Meters between the ends of the line, as the scene has it now.
    func measured(_ line: Line, frame: Int) -> Double? {
        guard let placed, let a = try? placed.floor(at: line.from, frame: frame), let b = try? placed.floor(at: line.to, frame: frame) else { return nil }
        return simd_distance(a, b)
    }

    // MARK: Looking

    func togglePlay() {
        if isPlaying { pause(); return }
        guard let match, let pictures else { return }
        isPlaying = true
        playing = Task { [weak self] in
            let clock = ContinuousClock(), began = clock.now, pace = match.clip.rate.value
            guard let first = self?.frame, let frames = self?.frames else { return }
            while !Task.isCancelled {
                let passed = (clock.now - began) / .seconds(1), next = frames.lowerBound + (first - frames.lowerBound + Int(passed * pace)) % frames.count
                let image = await pictures.image(at: next)
                guard !Task.isCancelled, let self else { return }
                self.shown(image, next)
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    func pause() {
        playing?.cancel()
        playing = nil
        isPlaying = false
    }

    private func shown(_ image: CGImage?, _ next: Int) {
        // The picture and the grid over it change together.
        isShowing = true
        frame = next
        isShowing = false
        if let image { picture = image }
    }
    @ObservationIgnored private var isShowing = false

    /// One picture is read at a time, and then the newest wanted one. Stopping a read would also stop every other read of the clip.
    private func showPicture() {
        guard !isShowing, showing == nil, let pictures else { return }
        let turn = turn
        showing = Task { [weak self] in
            var done: Int?
            while let wanted = self?.frame, wanted != done, self?.turn == turn, self?.isPlaying == false {
                let image = await pictures.image(at: wanted)
                done = wanted
                if let self, self.turn == turn, !self.isPlaying, let image { self.picture = image }
            }
            if self?.turn == turn { self?.showing = nil }
        }
    }

    // MARK: The scene

    /// Puts the camera and the clip into the project. One undo step takes them away again.
    func setUp() -> Bool {
        guard let match, let placed else { return false }
        pause()
        do {
            let made = try placed.command(for: match.clip, tracks: match.tracks, in: editor.committedSnapshot)
            guard editor.commit(made.command) else { return false }
            if editor.editorCamera.activeSceneCameraID != made.camera { editor.lookThrough(made.camera) }
            editor.statusBannerMessage = "“\(match.clip.url.deletingPathExtension().lastPathComponent)” is in your scene. What you put on the floor stays there."
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
}

/// Reads single pictures of a clip, by their number.
private struct ClipPictures: @unchecked Sendable {
    private let generator: AVAssetImageGenerator
    private let rate: RationalRate

    init(_ clip: FootageClip) {
        generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1440, height: 1440)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.6 / clip.rate.value, preferredTimescale: 60_000)
        generator.requestedTimeToleranceAfter = .zero
        rate = clip.rate
    }

    func image(at frame: Int) async -> CGImage? {
        try? await generator.image(at: CMTime(seconds: (Double(frame) + 0.25) / rate.value, preferredTimescale: 60_000)).image
    }
}
