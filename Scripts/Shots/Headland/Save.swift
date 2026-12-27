let url = file("Saltwind.macpoly")
_ = try PackageWriter().write(snapshot: doc, to: url)
let reopened = try PackageReader().read(at: url).snapshot
print("Reopened", reopened.objects.count, reopened.meshCaches.count, reopened.clips[cid]!.tracks.count)
precondition(reopened.renderSettings.activeCameraID == cam && reopened.renderSettings.activeClipID == cid)
precondition(reopened.clips[cid]!.endFrame == end && reopened.clips[cid]!.fps == fps)
precondition(reopened.meshCaches.count == 8 && reopened.skeletons[made.skeletonID] != nil)
for (id, cache) in reopened.meshCaches {
    precondition(cache.span.lowerBound == 0 && cache.span.upperBound >= Double(end) / Double(fps))
    precondition(cache.motion.digest == doc.meshCaches[id]?.motion.digest)
}
