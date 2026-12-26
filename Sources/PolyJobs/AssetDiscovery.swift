import Foundation
import NaturalLanguage
import Synchronization

/// A snapshot of the providers' metadata. Build a fresh index when a connected
/// catalog changes. Search and planning never ask a provider for asset files.
public final class AssetDiscovery: Sendable {
    public static let shared = AssetDiscovery()

    public struct Match: Sendable, Hashable {
        public let providerID: String
        public let asset: OnlineAsset
        /// Relative relevance, not a probability.
        public let score: Double
        public let reason: String
    }

    public struct Placement: Sendable, Hashable {
        public let match: Match
        public let request: String
        /// Bottom center in meters. Positive Z points toward the viewer.
        public let position: SIMD3<Double>
        public let yawDegrees: Double
    }

    public struct Plan: Sendable {
        public let placements: [Placement]
        public let floor: Match?
        public let floorSize: SIMD2<Double>
        public let environment: Match?
        public let omissions: [String]
        public let notes: [String]
    }

    private struct Record: Sendable {
        let provider: String
        let asset: OnlineAsset
        let name: Set<String>
        let words: Set<String>
        let text: String
    }

    private struct Posting: Sendable {
        let index: Int
        let weight: Double
    }

    private let records: [Record]
    private let index: [String: [Posting]]
    public let usesEmbeddings: Bool

    // NLEmbedding is not Sendable. Only its local lookup and bounded cache
    // share this lock. The immutable catalog can be searched concurrently.
    private struct Semantics {
        let model: NLEmbedding?
        var cache: [String: [String]] = [:]
    }
    private let semantics: Mutex<Semantics>

    public init(providers: [any OnlineAssetProvider] = OnlineAssets.providers, useEmbeddings: Bool = true) {
        var records = [Record](), index = [String: [Posting]]()
        var seen = Set<String>()
        for provider in providers where seen.insert(provider.id).inserted {
            let source = Self.tokens(provider.id + " " + provider.name)
            for asset in provider.catalog {
                let name = Self.tokens(asset.name)
                let tags = Self.tokens(([asset.category, asset.pack ?? ""] + asset.tags).joined(separator: " "))
                let metadata = source + Self.tokens([asset.id, asset.author, asset.kind.rawValue].joined(separator: " "))
                var weights = [String: Double]()
                for term in metadata { weights[term] = 2 }
                for term in tags { weights[term] = 5 }
                for term in name { weights[term] = 11 }
                for (term, weight) in weights {
                    index[term, default: []].append(Posting(index: records.count, weight: weight))
                }
                records.append(Record(provider: provider.id, asset: asset, name: Set(name),
                                      words: Set(name + tags), text: (name + tags).joined(separator: " ")))
            }
        }
        self.records = records
        self.index = index
        let model = useEmbeddings ? NLEmbedding.wordEmbedding(for: .english) : nil
        usesEmbeddings = model != nil
        semantics = Mutex(Semantics(model: model))
    }

    // Reversible vocabulary choices such as couch/sofa work even when no
    // local language model is installed. Keep object and surface terms distinct.
    private static let vocabulary: [String: String] = {
        let groups = [
            "sofa couch settee loveseat chesterfield", "chair seat", "plant houseplant potplant greenery",
            "pot potted", "lamp lamplight", "lighting illumination daylight hdri sky environment panorama",
            "floor flooring floorboard floorboards", "wood wooden hardwood timber", "metal metallic",
            "fabric textile cloth", "stone rocky", "tile tiled", "concrete cement", "gray grey",
            "scandinavian nordic scandi", "minimal minimalist minimalistic", "modern contemporary",
            "vintage retro antique", "cozy cosy", "material texture pbr", "stylized stylised cartoon",
            "character avatar humanoid", "animation motion animated", "rigged skinned",
            "tool tools", "crate bin", "barrel drum", "shelf shelves shelving", "cabinet cupboard",
            "car automobile auto", "bike bicycle", "tv television", "rug carpet", "art artwork",
            "sculpture statue", "vase urn", "cactus cacti", "sunset dusk", "morning dawn sunrise",
            "outdoor outside exterior", "indoor inside interior", "seatback backrest", "running run jog jogging sprint sprinting", "walking walk"
        ]
        var result = [String: String]()
        for group in groups {
            let words = group.components(separatedBy: " ")
            for word in words { result[word] = words[0] }
        }
        return result
    }()

    private static let filler: Set<String> = [
        "a","an","the","to","on","in","of","for","and","at","or","my","me","with","it","is","are","that",
        "show","find","search","get","want","need","create","make","design","build","place","arrange","add",
        "some","this","please","like","would","looking","scene","asset","3d","using","style","around","beside",
        "next","near","smallest","from","by","into","featuring","include","including","put","can","you"
    ]
    private static let styles: [String: [String]] = [
        "scandinavian": ["minimal","modern","wood","natural","bright","fabric","clean","neutral"],
        "industrial": ["metal","steel","workshop","factory","concrete"],
        "rustic": ["wood","worn","vintage","farmhouse","natural"],
        "cozy": ["fabric","soft","warm","residential","wood"],
        "modern": ["minimal","sleek","clean","simple"],
        "stylized": ["game","low","poly"], "vintage": ["classic","ornate","aged","old"]
    ]
    private static let concepts: [String: [String]] = [
        "oak": ["wood","parquet","plank"], "floor": ["parquet","plank","tile","deck"],
        "plant": ["pot","succulent","leaf","foliage","orchid"], "lamp": ["lantern","sconce","light"],
        "sofa": ["seating","sectional"], "seating": ["chair","armchair","sofa","stool","bench"],
        "chair": ["armchair","stool"], "table": ["nightstand","desk"], "storage": ["crate","box","shelf","cabinet"],
        "furniture": ["chair","sofa","table","desk","bed"], "vehicle": ["car","truck","van","bike","ambulance","firetruck","sedan","hatchback","tractor","racer"],
        "cream": ["beige","white","ivory","neutral"], "soft": ["overcast","diffuse","natural","cloudy"],
        "afternoon": ["day","sunny","sunlight"], "lighting": ["outdoor","indoor","studio"],
        "museum": ["artifact","history","sculpture","art"], "forest": ["tree","woodland","pine"],
        "warehouse": ["industrial","storage","pallet","crate"], "garden": ["plant","flower","tree"],
        "cooking": ["kitchen","pan","pot"], "office": ["desk","keyboard","computer"],
        "nature": ["tree","plant","rock"], "reading": ["desk","table","floor"]
    ]

    private static func raw(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func word(_ token: String) -> String {
        if let value = vocabulary[token] { return value }
        var singular = token
        if token.count > 4, token.hasSuffix("ies") { singular = token.dropLast(3) + "y" }
        else if token.hasSuffix("ches") || token.hasSuffix("xes") || token.hasSuffix("sses") { singular = String(token.dropLast(2)) }
        else if token.count > 3, token.hasSuffix("s"), !token.hasSuffix("ss"), !token.hasSuffix("us"), !token.hasSuffix("is") { singular.removeLast() }
        return vocabulary[singular] ?? singular
    }

    private static func tokens(_ text: String) -> [String] { raw(text).map(word) }

    private static let anchors = Set(("chair armchair sofa lamp plant vase rug table floor wood tile shelf cabinet desk stool bench tree sculpture bed car tool "
        + "truck crate light bird stone metal fabric cloud forest landscape field workshop nature coast ocean building animal vehicle dog cat house "
        + "castle flower cup bottle kitchen book food sky brick leather beach mountain city street industrial medieval modern vintage minimal abstract").split(separator: " ").map(String.init)).sorted()

    private func related(to word: String) -> [String] {
        guard usesEmbeddings, word.count > 2, !Self.anchors.contains(word) else { return [] }
        return semantics.withLock { state in
            if let found = state.cache[word] { return found }
            guard let model = state.model else { return [] }
            let near = Self.anchors.compactMap { term -> (String, Double)? in
                let distance = model.distance(between: word, and: term)
                return distance < 0.89 ? (term, distance) : nil
            }.sorted { $0.1 < $1.1 }.prefix(2).map(\.0)
            if state.cache.count >= 512 { state.cache.removeAll(keepingCapacity: true) }
            state.cache[word] = near
            return near
        }
    }

    public func search(_ query: String, kind: OnlineAssetKind? = nil, providerID: String? = nil,
                       license: OnlineLicenseFilter = .all, limit: Int = 30) -> [Match] {
        let terms = Self.tokens(String(query.prefix(1024))).filter { !Self.filler.contains($0) && Self.counts[$0] == nil }
        guard !terms.isEmpty, limit > 0 else { return [] }
        let unique = Array(Set(terms.prefix(24))).sorted()
        let focus = Self.focus(terms)
        let preferred: OnlineAssetKind? = if kind != nil { kind }
            else if terms.contains("lighting") && focus != "lamp" { .environment }
            else if terms.contains("material") || (terms.contains("floor") && focus == nil) { .material }
            else if terms.contains("animation") { .animation }
            else if terms.contains("character") { .character }
            else if focus != nil || terms.contains("seating") || terms.contains("vehicle") { .model }
            else { nil }
        let lowPoly = unique.contains("poly") && unique.contains("low")
        var totals = [Int: Double]()
        for term in unique {
            var hits = [Int: Double]()
            func add(_ key: String, _ factor: Double) {
                guard let postings = index[key] else { return }
                for hit in postings {
                    // “Low poly” describes the art style even when “low” also occurs in the model name.
                    let weight = term == "low" && lowPoly ? min(5, hit.weight) : hit.weight
                    hits[hit.index] = max(hits[hit.index] ?? 0, factor * weight)
                }
            }
            add(term, term == focus || term == "seating" || term == "vehicle" ? 2 : 1)
            for related in Self.concepts[term] ?? [] { add(related, 0.34) }
            for related in Self.styles[term] ?? [] { add(related, 0.22) }
            if Self.concepts[term] == nil, Self.styles[term] == nil {
                for neighbor in related(to: term) { add(neighbor, 0.24) }
            }
            for (id, weight) in hits { totals[id, default: 0] += weight }
        }
        var ranked = [(Int, Double)]()
        let phrase = terms.joined(separator: " ")
        for (id, value) in totals {
            let row = records[id]
            guard providerID == nil || row.provider == providerID, kind == nil || row.asset.kind == kind,
                  license.allows(row.asset) else { continue }
            var score = value
            if let preferred, row.asset.kind == preferred { score *= 1.35 }
            if let preferred, [.character, .animation, .environment, .material].contains(preferred), row.asset.kind != preferred { score *= 0.45 }
            if row.text.contains(phrase) { score += 4 }
            if unique.contains("soft"), row.text.contains("low contrast") { score += 12 }
            if unique.contains("scandinavian"), !row.words.isDisjoint(with: ["gothic","ornate","victorian","vintage","worn"]) { score *= 0.68 }
            if unique.contains("afternoon"), row.asset.kind == .environment, !row.words.contains("afternoon") { score *= 0.75 }
            if unique.contains("reading"), row.name.contains("lamp") {
                if !row.name.isDisjoint(with: ["street","wall","ceiling","hanging"]) { score *= 0.35 }
                if row.words.contains("mounted") { score *= 0.65 }
            }
            if unique.contains("floor"), row.asset.kind == .material, !row.words.isDisjoint(with: ["bark","trunk"]) { score *= 0.15 }
            if unique.contains("plant"), row.name.contains("pot") { score *= 1.4 }
            if unique.contains("vehicle"), !row.name.isDisjoint(with: ["debris","cone","box","wheel","tire"]) { score *= 0.35 }
            if let focus, row.name.contains(focus) { score += 5 }
            ranked.append((id, score))
        }
        ranked.sort { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            let x = records[a.0], y = records[b.0]
            return (x.provider, x.asset.id) < (y.provider, y.asset.id)
        }
        return ranked.prefix(limit).map { id, score in
            let row = records[id]
            let exact = unique.filter(row.words.contains)
            let expanded = unique.flatMap { (Self.styles[$0] ?? []) + (Self.concepts[$0] ?? []) }.filter(row.words.contains)
            let evidence = Array(Set(exact + expanded)).sorted().prefix(5).joined(separator: ", ")
            let reason = evidence.isEmpty ? "Related \(row.asset.category.lowercased())" : evidence
            return Match(providerID: row.provider, asset: row.asset, score: score, reason: reason)
        }
    }

    private static let objects: Set<String> = [
        "chair","armchair","sofa","plant","lamp","desk","shelf","table","bed","rug","vase","stool","bench",
        "cabinet","bookcase","nightstand","tv","tree","pot","mug","cup","bottle","bowl","teapot","book",
        "keyboard","monitor","computer","radio","guitar","fan","hammer","tool","wrench","drill","pallet",
        "crate","box","barrel","rack","bucket","cone","robot","car","truck","bike","statue","sculpture",
        "rock","flower","cactus","castle","house","boat","dog","cat","sword","shield","basket","clock"
    ]
    private static func focus(_ terms: [String]) -> String? {
        terms.last(where: objects.contains)
    }
    private static let counts = ["one": 1, "two": 2, "pair": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                                 "seven": 7, "eight": 8, "nine": 9, "ten": 10, "dozen": 12]
    private static let finishes: [String: SIMD4<Double>] = [
        "cream": [0.87, 0.77, 0.57, 1], "red": [0.58, 0.04, 0.03, 1], "blue": [0.04, 0.14, 0.46, 1],
        "green": [0.07, 0.27, 0.10, 1], "yellow": [0.88, 0.59, 0.05, 1], "pink": [0.85, 0.32, 0.43, 1],
        "white": [0.9, 0.9, 0.9, 1], "black": [0.015, 0.015, 0.015, 1], "gray": [0.22, 0.22, 0.22, 1],
        "orange": [0.88, 0.19, 0.025, 1], "purple": [0.29, 0.08, 0.38, 1], "beige": [0.66, 0.54, 0.39, 1],
        "brown": [0.19, 0.075, 0.028, 1]
    ]
    private static let colors = Set(finishes.keys)

    static func finish(for request: String, model: OnlineAsset) -> (name: String, color: SIMD4<Double>)? {
        let words = tokens(request)
        guard let noun = focus(words), ["sofa", "chair", "armchair", "stool", "bench"].contains(noun) else { return nil }
        let colors = Self.colors.intersection(words)
        guard colors.count == 1, let name = colors.first, let color = finishes[name],
              !tokens(([model.name, model.category] + model.tags).joined(separator: " ")).contains(name) else { return nil }
        return (name, color)
    }

    private struct Request {
        let text: String
        let focus: String
        let count: Int
        var terms: [String] { AssetDiscovery.tokens(text) }
    }

    private struct Brief {
        var requests = [Request]()
        var exclusions = Set<String>()
        var room: String?
        var styles = [String]()
        var floor: String?
        var sky: String?
        var omissions = [String]()

        static let defaults = [
            "reading nook": ["armchair","reading lamp","plant"],
            "living room": ["sofa","coffee table","plant"], "lounge": ["sofa","coffee table"],
            "office": ["desk","office chair","desk lamp"], "bedroom": ["bed","nightstand"],
            "dining room": ["dining table","four dining chairs"], "warehouse": ["pallet","three crates","barrel"],
            "workshop": ["shelf","tool cart","tool box"], "kitchen": ["table","two chairs"],
            "garden": ["tree","bench","two plants"], "forest": ["three trees","two rocks"],
            "garage": ["tool cart","tire rack","barrel"], "gallery": ["sculpture"]
        ]

        init(_ prompt: String) {
            let input = String(prompt.prefix(1600)).lowercased()
                .replacingOccurrences(of: " on an ", with: " beside an ")
                .replacingOccurrences(of: " on a ", with: " beside a ")
                .replacingOccurrences(of: "reading light", with: "reading lamp")
                .replacingOccurrences(of: "next to", with: "beside")
                .replacingOccurrences(of: "surrounded by", with: "beside")
                .replacingOccurrences(of: "on top of", with: "beside")
            let words = AssetDiscovery.tokens(input)
            let phrase = " " + words.joined(separator: " ") + " "
            room = Self.defaults.keys.sorted().first { name in
                guard phrase.contains(" " + name + " ") else { return false }
                // An office chair or a garden bench on its own is a single prop.
                return !AssetDiscovery.objects.contains(where: { phrase.contains(" " + name + " " + $0 + " ") })
            }
            styles = words.filter { AssetDiscovery.styles[$0] != nil }
            let fragments = input.components(separatedBy: CharacterSet(charactersIn: ",;.!?\n+&"))
            for fragment in fragments {
                var clause = [String]()
                var negative = false
                for token in AssetDiscovery.raw(fragment) {
                    if ["with","and","featuring","including","plus","beside","without","no","except","but"].contains(token)
                        || (negative && token == "or") {
                        read(clause, excluding: negative)
                        negative = ["no","except","without","or"].contains(token)
                        clause.removeAll()
                    } else {
                        clause.append(token)
                    }
                }
                read(clause, excluding: negative)
            }
            if let room {
                if requests.isEmpty && omissions.isEmpty {
                    for label in Self.defaults[room] ?? [] { read(AssetDiscovery.raw(label), excluding: false) }
                }
                let outdoors = ["garden","forest"].contains(room)
                let industrial = ["warehouse","workshop","garage"].contains(room)
                if floor == nil { floor = outdoors ? "grass ground" : industrial ? "concrete floor" : "wood floor" }
                if sky == nil { sky = outdoors ? "outdoor natural daylight" : industrial ? "industrial indoor natural lighting" : "indoor residential natural lighting" }
            }
            requests.removeAll { exclusions.contains($0.focus) }
            if exclusions.contains("floor") { floor = nil }
            if exclusions.contains("lighting") { sky = nil }
            if prompt.count > 1600 { omissions.append("The request was shortened to 1,600 characters.") }
        }

        private mutating func read(_ raw: [String], excluding: Bool) {
            let count = raw.first?.first?.isNumber == true ? Int(raw[0]) ?? 99 : raw.compactMap { AssetDiscovery.counts[$0] }.first ?? 1
            var words = raw.filter { !AssetDiscovery.filler.contains($0) && AssetDiscovery.counts[$0] == nil && Int($0) == nil }
            if let room, words.joined(separator: " ").contains(room) {
                let context = room.components(separatedBy: " ") + ["room","home"]
                words.removeAll { context.contains($0) || AssetDiscovery.styles[AssetDiscovery.word($0)] != nil }
                if AssetDiscovery.focus(words.map(AssetDiscovery.word)) == nil && !words.contains("flooring") && !words.contains("lighting") { return }
            }
            guard !words.isEmpty else { return }
            let terms = words.map(AssetDiscovery.word)
            let label = words.joined(separator: " ")
            let object = AssetDiscovery.focus(terms)
            if object == nil, terms.contains("floor") || terms.contains("ground") || terms.contains("parquet") {
                if excluding { exclusions.insert("floor") }
                else if floor == nil { floor = label }
                else { omissions.append("Only one floor can be used. Skipped “\(label)”.") }
            } else if object == nil, !Set(terms).isDisjoint(with: ["lighting","light","sunset","sunlight","sunrise","afternoon","night","morning"]) {
                if excluding { exclusions.insert("lighting") }
                else if sky == nil { sky = label }
                else { omissions.append("Only one panorama can be used. Skipped “\(label)”.") }
            } else if let noun = object ?? terms.last {
                if excluding || count == 0 { exclusions.insert(noun); return }
                if count > 12 { omissions.append("Limited “\(label)” to 12 copies.") }
                requests.append(Request(text: label, focus: noun, count: min(12, count)))
            }
        }
    }

    public func plan(_ prompt: String, license: OnlineLicenseFilter = .all) -> Plan {
        let brief = Brief(prompt)
        var omissions = brief.omissions, notes = [String]()
        let style = brief.styles.joined(separator: " ")
        let indoor = brief.room.map { !["garden","forest"].contains($0) } ?? false
        func terms(_ match: Match) -> Set<String> { Set(Self.tokens(([match.asset.name, match.asset.category] + match.asset.tags).joined(separator: " "))) }
        func options(_ query: String, kind: OnlineAssetKind) -> [Match] {
            search(query + " " + style, kind: kind, license: license, limit: 80)
        }
        var floor: Match?, environment: Match?
        if let query = brief.floor {
            let words = Set(Self.tokens(query))
            let substance = words.intersection(["oak","wood","marble","tile","grass","concrete","stone","brick","parquet","sand","snow","metal","carpet"])
            let surfaces = options(query, kind: .material)
            floor = surfaces.first { item in
                let words = terms(item)
                return words.isDisjoint(with: ["bark","trunk"]) && !words.isDisjoint(with: substance.isEmpty ? ["floor","ground","parquet"] : substance)
            }
            if floor == nil, substance.contains("oak") {
                floor = surfaces.first { item in
                    let labels = terms(item)
                    return labels.contains("wood") && labels.contains("floor")
                }
                if let floor { notes.append("Suggested \(floor.asset.name) because no oak floor was available.") }
            }
            if let floor {
                if terms(floor).contains("veneer") { notes.append("The floor uses a veneer texture. It has no individual floorboards.") }
            } else { omissions.append(query) }
        }
        if let query = brief.sky {
            let words = Set(Self.tokens(query))
            let room = brief.room ?? ""
            let context = ["warehouse","workshop","garage"].contains(room) ? " industrial" : " residential"
            let hints = indoor && !words.contains("outdoor") ? " indoor" + context + " " + room : ""
            let skies = options(query + hints, kind: .environment)
            environment = skies.first { match in
                let labels = terms(match)
                return (!indoor || labels.contains("indoor") || words.contains("outdoor"))
                    && (!words.contains("night") || labels.contains("night"))
            } ?? skies.first
            if let environment {
                let wanted = words.intersection(["night","sunset","morning","afternoon","studio","outdoor","indoor"])
                if !wanted.isSubset(of: terms(environment)) { notes.append("The closest panorama to “\(query)” is \(environment.asset.name).") }
            } else { omissions.append(query) }
        }
        var layout = Layout()
        // Place supporting furniture before objects that belong on it.
        let supports: Set<String> = ["table", "desk", "nightstand"]
        let requested = brief.requests.prefix(16)
        let ordered = requested.filter { supports.contains($0.focus) } + requested.filter { !supports.contains($0.focus) }
        for request in ordered {
            let noun = request.focus
            let label = request.text
            let query = noun == "plant" && indoor ? "potted " + label : label
            let candidates = options(query, kind: .model)
            var match = candidates.first { item in
                let name = Set(Self.tokens(item.asset.name))
                guard name.contains(noun) || (noun == "chair" && name.contains("armchair"))
                    || (noun == "plant" && name.contains("orchid")) else { return false }
                if noun == "lamp", !request.terms.contains("ceiling") && !request.terms.contains("wall") {
                    return name.isDisjoint(with: ["ceiling","wall","hanging","street","oil","mounted"])
                }
                return true
            }
            if match == nil, !Self.objects.contains(noun), let neighbor = related(to: noun).first,
               let substitute = candidates.first(where: { Self.tokens($0.asset.name).contains(neighbor) }) {
                match = substitute
                notes.append("Suggested \(substitute.asset.name) as a related model for “\(label)”.")
            }
            guard let match else { omissions.append(label); continue }
            let missing = Self.colors.intersection(request.terms).subtracting(terms(match)).sorted()
            if let finish = Self.finish(for: label, model: match.asset) {
                notes.append("Use a solid \(finish.name) base color on \(match.asset.name) if it has one opaque material. Keep the surface relief.")
            } else if !missing.isEmpty { notes.append("\(match.asset.name) has no confirmed \(missing.joined(separator: " ")) finish.") }
            for _ in 0..<request.count {
                guard layout.items.count < 16 else {
                    omissions.append("Reached the 16-object limit before completing “\(label)”.")
                    break
                }
                if noun == "lamp", match.asset.dimensions.count == 3, match.asset.dimensions[1] < 1.1 {
                    if !layout.hasSurface, !brief.exclusions.contains("table"), layout.items.count < 15,
                       let support = options("side table", kind: .model).first(where: { item in
                           let name = Self.tokens(item.asset.name)
                           return name.contains("table") && name.contains("side") && item.asset.dimensions.count == 3
                       }) {
                        layout.add(support, request: "side table", noun: "table")
                        notes.append("Added \(support.asset.name) to support \(match.asset.name).")
                    }
                    if !layout.hasSurface { notes.append("\(match.asset.name) needs a tabletop.") }
                }
                layout.add(match, request: label, noun: noun)
            }
        }
        if brief.requests.count > 16 { omissions.append("Only the first 16 object requests were considered.") }
        if layout.items.isEmpty && floor == nil && environment == nil && omissions.isEmpty {
            omissions.append("Describe a room, object, floor or lighting.")
        }
        return Plan(placements: layout.items, floor: floor, floorSize: floor == nil ? .zero : layout.size,
                    environment: environment, omissions: omissions, notes: notes)
    }

    private struct Layout {
        var items = [Placement]()
        var size = SIMD2<Double>(12, 14)
        var hasSurface: Bool { !surfaces.isEmpty }
        private var surfaces = [SIMD3<Double>]()
        private var occupied = [(center: SIMD2<Double>, half: SIMD2<Double>)]()
        private var counts = [String: Int]()

        mutating func add(_ match: Match, request: String, noun: String) {
            let number = counts[noun, default: 0]
            counts[noun] = number + 1
            let d = match.asset.dimensions
            let measured = d.count == 3 && d.allSatisfy { $0.isFinite && $0 > 0 && $0 < 1000 }
            let width = measured ? d[0] : 1, depth = measured ? d[2] : 1
            let side = number.isMultiple(of: 2) ? 1.0 : -1.0
            let labels = AssetDiscovery.tokens(request)
            var center: SIMD2<Double>, yaw = 0.0
            switch noun {
            case "sofa","bed","desk": center = [0, -1.15]
            case "table" where labels.contains("side"), "nightstand":
                center = items.contains(where: { $0.request.contains("armchair") }) ? [-0.55, 0.2] : [1.55 * side, -1.05]
            case "table","rug": center = [0, 0.35]
            case "chair","armchair","stool":
                if let table = items.first(where: { $0.request.contains("dining table") }), table.match.asset.dimensions.count == 3 {
                    let span = table.match.asset.dimensions
                    let row = (number / 2).isMultiple(of: 2) ? -1.0 : 1.0
                    center = [side * span[0] / 4, table.position.z + row * (span[2] / 2 + depth / 2 + 0.15)]
                    yaw = row > 0 ? 180 : 0
                } else if items.contains(where: { $0.request.contains("desk") }) {
                    center = [0, 0.1]
                    yaw = 180
                } else {
                    center = [-1.55 * side, 0.45]
                    yaw = 65 * side
                }
            case "lamp": center = [1.65 * side, -0.9]
            case "plant","tree": center = [-2.1 * side, -1.15]; yaw = -18 * side
            case "cabinet","shelf","rack","bookcase": center = [-1.65 * side, -1.65]
            default: center = [0, 0]
            }
            if labels.contains("left") { center.x = -max(1.5, abs(center.x)) }
            if labels.contains("right") { center.x = max(1.5, abs(center.x)) }
            if labels.contains("front") { center.y = 1.35 }
            if ["lamp","mug","bottle","vase","keyboard","cup","bowl","book"].contains(noun),
               (!measured || d[1] < 1.1), let top = surfaces.popLast() {
                items.append(Placement(match: match, request: request, position: top, yawDegrees: 0))
                return
            }
            // Reserve rotated footprints. Expand around the intended position
            // rather than piling several requests on a single point.
            let angle = yaw * .pi / 180
            let c = abs(cos(angle)), s = abs(sin(angle))
            let half = SIMD2(width * c + depth * s, depth * c + width * s) / 2
            func free(_ point: SIMD2<Double>) -> Bool {
                occupied.allSatisfy { other in
                    abs(point.x - other.center.x) >= half.x + other.half.x + 0.12 ||
                    abs(point.y - other.center.y) >= half.y + other.half.y + 0.12
                }
            }
            if noun != "rug" {
                let origin = center
                var step = 0
                while !free(center) {
                    let ring = Double(step / 4 + 1)
                    let direction: SIMD2<Double> = [[side, 0], [-side, 0], [0, 1], [0, -1]][step % 4]
                    center = origin + direction * (half * 2 + 0.2) * ring
                    step += 1
                    if step > 4 * occupied.count + 20 { center = [size.x / 2 + half.x + 0.2, 0]; break }
                }
                occupied.append((center, half))
            }
            let position = SIMD3(center.x, 0, center.y)
            items.append(Placement(match: match, request: request, position: position, yawDegrees: yaw))
            if measured, ["table","desk","nightstand"].contains(noun) { surfaces.append(position + SIMD3(0, d[1], 0)) }
            size.x = max(size.x, 2 * (abs(center.x) + half.x + 2))
            size.y = max(size.y, 2 * (abs(center.y) + half.y + 2))
        }
    }
}
