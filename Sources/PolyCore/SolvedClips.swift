import Foundation

// Physics writes its motion into a clip that the next run replaces. Its keys and strips are therefore read-only,
// and work continues in the clip it was solved from or in a copy.
public extension DocumentSnapshot {
    func isSolvedClip(_ clipID: ClipID) -> Bool { physics?.result?.clipID == clipID }

    /// The animation a solved clip was made from, or nil when physics started without one.
    func sourceClip(ofSolved clipID: ClipID) -> AnimationClip? {
        guard isSolvedClip(clipID) else { return nil }
        return physics?.result?.sourceClipID.flatMap { clips[$0] }
    }

    /// What a copy of a solved clip cannot take along, or nil.
    func editableCopyNote(of clipID: ClipID) -> String? {
        guard isSolvedClip(clipID), !meshMotions.isEmpty else { return nil }
        return "Cloth and soft body motion stays with ‘\(clips[clipID]?.name ?? "Physics")’. The copy holds only keys and strips."
    }

    /// A clip of its own that plays the same keys and strips.
    func editableCopy(of clipID: ClipID) throws -> AnimationClip {
        guard let clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        let names = Set(clips.values.map(\.name))
        var name = clip.name + " Copy", number = 2
        while names.contains(name) { (name, number) = ("\(clip.name) Copy \(number)", number + 1) }
        var copy = AnimationClip(name: name, fps: clip.fps, startFrame: clip.startFrame, endFrame: clip.endFrame,
                                 terminalKeyFrame: clip.terminalKeyFrame, tracks: clip.tracks, action: clip.action)
        copy.action?.tweakStripID = nil
        copy.setBlockHeels(standing(clip.blockHeels ?? []))
        // A clip with layers plays its own keys through a strip. The copy has to play its own keys as well, not those of the original.
        for layer in copy.action?.layers.indices ?? 0..<0 {
            for strip in copy.action!.layers[layer].strips.indices where copy.action!.layers[layer].strips[strip].clipID == clipID {
                copy.action!.layers[layer].strips[strip].clipID = copy.id
            }
        }
        return copy
    }

    /// Makes the copy and shows it, as one step.
    func editableCopyCommand(of clipID: ClipID) throws -> (command: DocumentCommand, clip: AnimationClip) {
        let copy = try editableCopy(of: clipID)
        var settings = renderSettings
        settings.activeClipID = copy.id
        var commands = [DocumentCommand.createClip(clip: copy)]
        // Property curves are stored beside the clips. A result has some only when they were keyed before results became read-only.
        if var animation = propertyAnimation, case let own = animation.curves.filter({ $0.clipID == clipID }), !own.isEmpty {
            animation.curves += own.map { curve in
                let id = TrackID()
                var channel = curve.channel
                channel?.trackID = id
                return PropertyCurve(id: id, clipID: copy.id, target: curve.target, keys: curve.keys, extrapolation: curve.extrapolation, channel: channel)
            }
            commands.append(.setPropertyAnimation(animation))
        }
        return (.batch(commands: commands + [.updateRenderSettings(settings)], label: "Make Editable Copy"), copy)
    }
}

extension DocumentSnapshot {
    /// Property curves are stored together for all clips, so a change is refused only when it reaches a solved one.
    /// Deleting a whole curve stays possible, because it goes along when its object is deleted.
    func refuseSolvedCurves(in next: PropertyAnimation?) throws {
        guard let id = physics?.result?.clipID, let reason = keyEditRefusal(clipID: id) else { return }
        let old = Dictionary((propertyAnimation?.curves ?? []).map { ($0.id, $0) }) { a, _ in a }
        if next?.curves.contains(where: { old[$0.id] != $0 && ($0.clipID == id || old[$0.id]?.clipID == id) }) == true { throw PolyCoreError.invalidOperation(reason) }
    }

    /// The layers of a solved clip are read-only. Its markers are not, so settings that change nothing else are taken.
    func settingAction(_ settings: ActionSettings?, clipID: ClipID) throws -> DocumentSnapshot {
        guard let old = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        func plain(_ action: ActionSettings?) -> ActionSettings {
            var action = action ?? ActionSettings()
            action.markers = []
            return action
        }
        if isSolvedClip(clipID), plain(settings) != plain(old.action), let reason = keyEditRefusal(clipID: clipID) {
            throw PolyCoreError.invalidOperation(reason)
        }
        var next = self
        // Replacing whole action channels must obey the same scale limits
        // as adjusting their handles or modifiers in the curve editor.
        let changed = Set(old.action?.channels ?? []).symmetricDifference(settings?.channels ?? [])
        let changedIDs = Set(changed.map(\.trackID))
        for track in old.tracks where changedIDs.contains(track.id) {
            try track.validateScale(in: settings)
        }
        next.clips[clipID]?.action = settings
        let markers = settings?.markers ?? []
        guard markers != old.action?.markers ?? [], clipsSharingMarkers(with: clipID).count > 1 else { return next }
        return try next.settingMarkers(markers, clipID: clipID)
    }
}
