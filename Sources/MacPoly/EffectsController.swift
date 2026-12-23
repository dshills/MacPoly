import Foundation
import Observation
import PolyCore
import PolyEvaluation
import simd

/// The document that particles and shattering read and write.
@MainActor
protocol EffectsHost: AnyObject {
    /// The committed document, without a live preview.
    var effectsDocument: DocumentSnapshot { get }
    /// An open tool preview, during which nothing can be committed.
    var isEffectsBlocked: Bool { get }
    /// Makes one undo step. False when the document refused it.
    func applyEffects(_ command: DocumentCommand) -> Bool
    /// Newly solved particles can be shown.
    func showSolvedParticles()
}

/// Follows particles while they are solved, and breaks objects beside the interface. One for each document.
@MainActor
@Observable
final class EffectsController {
    /// Set before the first use. Only pictures and tests change it.
    @ObservationIgnored var service = EffectsService.live

    // MARK: - Particles

    private(set) var items = [ParticleStore.Progress]()
    private var wasStopped = false
    @ObservationIgnored private weak var host: (any EffectsHost)?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var redraw: Task<Void, Never>?

    func state(in document: DocumentSnapshot) -> ParticleRunState {
        ParticleRunState(items.filter { document.objects[$0.emitter]?.particles?.isEnabled == true }, wasStopped: wasStopped)
    }

    /// Starts to follow the store. Asking again changes nothing.
    func follow(_ host: some EffectsHost) {
        self.host = host
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: ParticleStore.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }
        }
        look()
    }

    /// Reads the progress again. The canvas is drawn again only when something was solved, so that drawing cannot ask for itself forever.
    private func look() {
        guard let host else { return }
        let now = service.progress(host.effectsDocument.documentID)
        guard now != items else { return }
        let isFurther = now.contains { item in items.first { $0.emitter == item.emitter }.map { $0.fraction < item.fraction || $0.isSolving != item.isSolving } ?? true }
        items = now
        if now.contains(where: \.isSolving) { wasStopped = false }
        guard isFurther, redraw == nil else { return }
        // Many frames can be ready within one refresh of the screen.
        redraw = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled else { return }
            self.redraw = nil
            self.host?.showSolvedParticles()
        }
    }

    func stopParticles() {
        guard let host else { return }
        redraw?.cancel()
        redraw = nil
        service.cancel(host.effectsDocument.documentID)
        items = items.map { var item = $0; item.isSolving = false; return item }
        wasStopped = true
    }

    /// Solving goes on as soon as the canvas asks for its frame again.
    func resumeParticles() {
        wasStopped = false
        host?.showSolvedParticles()
    }

    // MARK: - Shattering

    /// What the next Shatter uses.
    var shatter = ShatterSettings() { didSet { if shatter != oldValue { failure = nil } } }
    /// The object that the breaking point was clicked on. Others break evenly.
    private var aimed: ObjectID?

    func settings(for id: ObjectID) -> ShatterSettings {
        var result = shatter
        if aimed != id { result.focus = nil }
        return result
    }

    func aim(at point: SIMD3<Double>?, on id: ObjectID) {
        aimed = point == nil ? nil : id
        shatter.focus = point
    }

    private(set) var breaking: ObjectID?
    private(set) var failure: PhysicsFailure?
    @ObservationIgnored private var job: Task<ShatterResult, any Error>?
    @ObservationIgnored private var serial = 0

    /// A failure belongs to the object it is about.
    func failure(for id: ObjectID) -> PhysicsFailure? { failure?.objectID == id ? failure : nil }

    func shatter(_ id: ObjectID, in host: some EffectsHost) {
        guard breaking == nil else { return }
        guard !host.isEffectsBlocked else { return failure = .init(message: "Apply or cancel the active tool first.", objectID: id) }
        let document = host.effectsDocument, service = service, settings = settings(for: id)
        serial += 1
        let serial = serial
        (failure, breaking) = (nil, id)
        let job = Task { try await service.pieces(of: id, in: document, settings: settings) }
        self.job = job
        Task { [weak self, weak host] in
            let result = await job.result
            // An open preview may still be cancelled, which leaves the document as it was.
            while let self, let host, self.serial == serial, host.isEffectsBlocked { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, let host, self.serial == serial else { return }
            (self.job, self.breaking) = (nil, nil)
            switch result {
            case .failure(is CancellationError): break
            case .failure(let error): self.failure = .init(message: error.localizedDescription, objectID: id)
            case .success(let pieces):
                let now = host.effectsDocument
                guard now.documentID == document.documentID, now.revision == document.revision else {
                    return self.failure = .init(message: "The scene changed while the object was breaking, so nothing was applied.", objectID: id)
                }
                guard host.applyEffects(.shatter(pieces)) else {
                    return self.failure = .init(message: "The pieces could not be added to the scene.", objectID: id)
                }
                // The point belonged to the object that is hidden now.
                self.aim(at: nil, on: id)
            }
        }
    }

    func cancelShatter() {
        serial += 1
        job?.cancel()
        (job, breaking) = (nil, nil)
    }

    /// Ends all work for a document that closes.
    func close() {
        cancelShatter()
        redraw?.cancel()
        redraw = nil
        if let host { service.cancel(host.effectsDocument.documentID) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        host = nil
    }
}
