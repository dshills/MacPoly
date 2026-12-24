import XCTest
import PolyCore
@testable import PolyStorage

final class VertexGroupStorageTests: XCTestCase {
    private func save(_ scene: DocumentSnapshot) throws -> (URL, PackageManifest) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("groups-\(UUID().uuidString).macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, try PackageWriter().write(snapshot: scene, to: url).manifest)
    }

    func testGroupsAndLimitsSurviveSaving() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        let weights = VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, Float($0 + 1) / 11) }))
        let group = VertexGroup(name: "Worn edge", weights: weights)
        data.vertexGroups = [group]
        data.modifiers = [ModifierSpec(kind: .smooth(factor: 0.5, iterations: 2), reach: .init(.group(group.id), inverted: true), hiddenIn: [.editMode]),
                          ModifierSpec(kind: .displace(strength: 0.1, scale: 2, octaves: 2, seed: 1), reach: .init(.mask))]
        scene.objects[id]?.kind = .mesh(data)
        let (url, manifest) = try save(scene)
        XCTAssertTrue(manifest.requiredFeatures.contains("vertex-groups.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(opened.objects[id]?.kind.meshData?.vertexGroups, [group])
        XCTAssertEqual(opened.objects[id]?.kind.meshData?.vertexGroups.first?.weights.values, weights.values)
        XCTAssertEqual(opened.objects[id]?.kind.meshData?.modifiers, data.modifiers)
    }

    func testNewModifiersAndMeasuredAreasSurviveSaving() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let other = try XCTUnwrap(scene.objects.keys.first { $0 != id })
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let height = ModifierReach(.height(.init(axis: .z, from: -0.25, to: 0.5)), inverted: true)
        let near = ModifierReach(.near(.init(object: other, full: 0.5, end: 2)))
        data.modifiers = [ModifierSpec(kind: .shape(.waves(.init(shape: .rings, center: other))), reach: height),
                          ModifierSpec(kind: .shape(.hide), reach: near), ModifierSpec(kind: .shape(.triangulate)),
                          ModifierSpec(kind: .shape(.build(.init(order: .scatter, wholeParts: true, seconds: 3)))),
                          ModifierSpec(kind: .shape(.span(.init(from: other, to: nil, leaving: .negY)))),
                          ModifierSpec(kind: .shape(.relief(.init(image: nil, height: 0.25, direction: .z))))]
        scene.objects[id]?.kind = .mesh(data)
        let (url, manifest) = try save(scene)
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        XCTAssertFalse(manifest.requiredFeatures.contains("surface-modifiers.v1"))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.objects[id]?.kind.meshData?.modifiers, data.modifiers)
    }

    func testProjectsWithoutGroupsStayAsTheyWere() throws {
        let scene = DocumentSnapshot.makeDefault()
        XCTAssertFalse(try save(scene).1.requiredFeatures.contains("vertex-groups.v1"))
        let text = String(decoding: try PackageCodec.encodeScene(from: scene), as: UTF8.self)
        for word in ["vertexGroups", "reach", "hiddenIn"] { XCTAssertFalse(text.contains("\"\(word)\"")) }
    }

    /// Other programs read the scene schema, which is written by hand. Everything that MacPoly writes must pass it.
    func testTheSceneSchemaAcceptsGroupsAreasAndNewModifiers() throws {
        typealias Object = [String: Any]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Schemas/scene.schema.json"))) as? Object)
        let parts = try XCTUnwrap(schema["$defs"] as? Object)
        /// The rules that these parts of the schema use.
        func problems(_ value: Any, _ rule: Object, _ path: String) -> [String] {
            if let name = (rule["$ref"] as? String)?.split(separator: "/").last.map(String.init) { return problems(value, parts[name] as? Object ?? [:], path) }
            var found = [String]()
            func need(_ holds: Bool, _ word: String) { if !holds { found.append("\(path): \(word)") } }
            if let wanted = rule["const"] { need((wanted as? NSObject) == (value as? NSObject), "const") }
            if let wanted = rule["enum"] as? [NSObject] { need(wanted.contains { $0 == value as? NSObject }, "enum") }
            if let number = value as? NSNumber {
                if let low = rule["minimum"] as? Double { need(number.doubleValue >= low, "minimum") }
                if let low = rule["exclusiveMinimum"] as? Double { need(number.doubleValue > low, "exclusiveMinimum") }
                if let high = rule["maximum"] as? Double { need(number.doubleValue <= high, "maximum") }
            }
            if let kind = rule["type"] as? String {
                switch kind {
                case "object": need(value is Object, kind)
                case "array": need(value is [Any], kind)
                case "string": need(value is String, kind)
                default: need(value is NSNumber, kind)
                }
            }
            if let fields = value as? Object {
                let known = rule["properties"] as? Object ?? [:]
                for name in rule["required"] as? [String] ?? [] { need(fields[name] != nil, "needs \(name)") }
                if let least = rule["minProperties"] as? Int { need(fields.count >= least, "minProperties") }
                if let most = rule["maxProperties"] as? Int { need(fields.count <= most, "maxProperties") }
                for (name, field) in fields {
                    if let next = known[name] as? Object { found += problems(field, next, "\(path).\(name)") }
                    else { need(rule["additionalProperties"] as? Bool != false, "does not know \(name)") }
                }
            }
            if let list = value as? [Any], let next = rule["items"] as? Object { for item in list { found += problems(item, next, path + "[]") } }
            return found
        }

        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id), other = try XCTUnwrap(scene.objects.keys.first { $0 != id })
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let group = VertexGroup(name: "Edge", weights: VertexWeights([1: 0.5, 2: 1]))
        let kinds: [ShapingModifier] = [.relief(PictureReliefSettings(image: nil)), .waves(WaveSettings()), .hide, .triangulate, .span(SpanSettings(from: other, to: nil)), .build(BuildSettings()), .follow(FollowSettings(target: nil)), .body(BodySettings()), .project(PictureProjectionSettings(source: other))]
        let areas: [ModifierReach.Source] = [.group(group.id), .bone(JointID()), .mask, .height(.init(from: 0, to: 1)), .near(.init(object: other)),
                                             .picture(.init(image: ImageID())), .picture(.init(image: ImageID(), uvLayer: 2))]
        data.vertexGroups = [group]
        data.modifiers = kinds.enumerated().map { ModifierSpec(kind: .shape($1), reach: $0 < areas.count ? .init(areas[$0]) : nil, hiddenIn: .all) }
        scene.objects[id]?.kind = .mesh(data)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: PackageCodec.encodeScene(from: scene)) as? Object)
        let object = try XCTUnwrap((written["objects"] as? [Object])?.first { $0["vertexGroups"] != nil })
        let modifiers = try XCTUnwrap(object["modifiers"] as? [Object]), known = try XCTUnwrap((parts["modifier"] as? Object)?["properties"] as? Object)
        XCTAssertEqual(modifiers.count, kinds.count)
        for name in ["reach", "hiddenIn"] { XCTAssertNotNil(known[name], name) }
        let groups = try XCTUnwrap(((parts["sceneObject"] as? Object)?["properties"] as? Object)?["vertexGroups"] as? Object)
        XCTAssertEqual(problems(try XCTUnwrap(object["vertexGroups"]), groups, "vertexGroups"), [])
        for modifier in modifiers { XCTAssertEqual(problems(modifier, try XCTUnwrap(parts["modifier"] as? Object), "modifier"), []) }
        // The check itself must notice a mistake.
        var wrong = modifiers[0]
        wrong["hiddenIn"] = 8
        wrong["reach"] = ["inverted": false, "place": "here"]
        XCTAssertEqual(problems(wrong, try XCTUnwrap(parts["modifier"] as? Object), "modifier").count, 2)
    }
}
