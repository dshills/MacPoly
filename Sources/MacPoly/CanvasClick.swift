/// What a click on the canvas can select. Joints, forces and the outlines of smoke, fire and fog are drawn over the model, so they come before it.
///
/// Every tool asks here, so nothing can be clicked with one tool and not with another. Something new to click becomes a case,
/// and the canvas does not compile until it handles it.
enum CanvasClick: CaseIterable {
    case joint, force, volume, picture, model

    /// Joints and reference pictures are selected alone, never added to a selection.
    var joinsSelection: Bool { self != .joint && self != .picture }

    /// The first thing that takes the click. `take` selects what is there and says whether it was hit.
    static func hit(adding: Bool, _ take: (CanvasClick) -> Bool) -> CanvasClick? {
        allCases.first { ($0.joinsSelection || !adding) && take($0) }
    }
}
