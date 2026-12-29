// Exactly the same native hairstyle as Character Studio. An edited v8
// recipe may be supplied for another take without changing the performance.
hero.wearsHair = true
if hero.strandHair == nil {
    hero.strandHair = .init(length: 0.84, density: 0.9, windResponse: 1, scalpCoverage: 0.94)
}
try hero.encoded().write(to: file("Iona.mpcharacter"))
doc = try hero.addingStrands(to: doc, on: bodyID, clips: [cid])
