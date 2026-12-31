import Foundation
import PolyCore
import PolyStorage

/// Helps an agent choose among several hundred tools: a short everyday list, a search for the rest,
/// and whether a tool only looks or also changes something.
enum MCPToolGuide {
    // MARK: Everyday tools

    static let everyday: [String] = [
        "session_status", "session_say", "session_wait", "tools_find", "tools_run", "build_steps", "build_commands",
        "script_run", "script_wait", "script_guide",
        "scene_new", "scene_open", "scene_save", "scene_inspect", "scene_undo",
        "render_frame", "render_multiview_contact_sheet",
        "object_add_primitive", "object_add_rounded_box", "object_add_light", "object_add_camera", "object_add_empty",
        "object_transform", "object_duplicate", "object_rename", "object_reparent", "object_delete",
        "mesh_extrude", "mesh_boolean", "modifier_add",
        "material_create", "material_assign",
        "environment_set", "camera_frame_subject", "scene_auto_place_on_ground",
        "export_glb", "export_usdz"
    ]

    static var everydaySchemas: [MCPToolSchema] {
        everyday.compactMap { name in
            guard let schema = byName[name] else { return nil }
            guard name == "build_steps" else { return schema }
            // Keep the worked example in tools_find and the complete registry.
            return MCPToolSchema(name: name, description:
                "Run steps in order as one undo. A refusal changes nothing. Use names as IDs, including new parts. "
                + "Meters, Y up. See build_commands for fields. Search tools_find for build_steps for a full example. "
                + #"Example steps [{"op":"object.add","name":"Top","primitive":"cube"}]"#,
                inputSchema: schema.inputSchema)
        }
    }
    static let byName = Dictionary(MCPToolRegistry.allSchemas.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

    static let schemas: [MCPToolSchema] = [
        MCPToolSchema(
            name: "tools_find",
            description: "Find tools by task and get their input schemas.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "query": MCPSchemaBuilder.string("Task, e.g. spiral staircase."),
                "limit": MCPSchemaBuilder.integer("Full results (1-10, default 4).")
            ], required: ["query"])
        ),
        MCPToolSchema(
            name: "tools_run",
            description: "Run any tool by name.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "tool": MCPSchemaBuilder.string("Tool name from tools_find."),
                "settings": .object(["type": .string("object"), "description": .string("As in its inputSchema.")])
            ], required: ["tool"])
        )
    ]

    // MARK: Looking or changing

    private static let looks: Set<String> = [
        "session_status", "session_wait", "session_say", "tools_find", "build_commands", "script_wait", "script_guide",
        "inspect_blend", "convert_blend", "scene_examples", "scene_inspect", "scene_validate", "scene_diff", "scene_history", "scene_save", "scene_summary_stats", "scene_health_audit",
        "scene_audit_materials", "scene_analyze_lighting_contrast", "scene_inspect_material_usage", "scene_print_prep_check",
        "scene_blender_parity_report", "scene_v7_grand_showcase_audit", "scene_v8_milestone_report", "scene_compare_render_modes",
        "mesh_inspect", "pose_evaluate", "animation_curves", "constraint_list", "node_graph_validate", "material_list_patterns", "shader_nodes_inspect_msl",
        "material_nodes_catalog", "material_nodes_get", "geo_nodes_spreadsheet", "deliver_asset_package", "collection_export_all",
        "game_asset_check", "game_asset_export", "game_set_looks", "game_set_check", "motion_check",
        "character_studio_inspect", "character_studio_review", "character_studio_review_add",
        "character_studio_review_bake",
        "character_studio_keys", "character_studio_shape",
        "character_studio_groom",
        "character_studio_fit",
        "character_studio_preview", "character_studio_export", "character_studio_recipe", "character_studio_open", "character_studio_save",
        "geo_nodes_catalog", "geo_nodes_get", "geo_group_list", "geo_group_get", "rig_get_weights", "motion_trails", "mesh_points",
        "cad_link_status", "cad_link_return", "deliver_shots", "light_layers"
    ]
    private static let writesFiles: Set<String> = ["convert_blend", "character_studio_export", "character_studio_save", "light_layers", "scene_save", "deliver_asset_package", "collection_export_all", "game_asset_export", "cad_link_return", "deliver_shots", "render_dispatch", "render_jobs"]

    /// Tools that look or change, depending on their action. Stopping one's own bake leaves the project as it is.
    private static let lookingActions: [String: Set<String>] = [
        "asset_library": ["list", "onlineSearch", "credits", "discover", "planScene"],
        "scene_volume": ["inspect"], "volume_bake": ["status", "cancel"],
        "object_physics": ["inspect"], "physics_joint": ["list"], "physics_scene": ["inspect"], "physics_simulate": ["status"],
        "motion_to_keys": ["list", "preview"], "key_set": ["list"]
    ]

    /// True when a call leaves the project as it is. It may still write a file. Unknown tools count as changing.
    static func onlyLooks(_ tool: String, _ settings: [String: JSONValue] = [:]) -> Bool {
        if tool == "make_realistic", settings["preview"]?.boolValue == true { return true }
        if let action = settings["action"]?.stringValue, lookingActions[tool]?.contains(action) == true { return true }
        return looks.contains(tool) || ["render_", "export_", "scene_export_"].contains { tool.hasPrefix($0) }
    }

    /// Queue actions can send work to other machines even though the project stays unchanged.
    static func requiresControl(_ tool: String, _ settings: [String: JSONValue]) -> Bool {
        switch tool {
        case "render_dispatch": return settings["action"]?.stringValue != "check"
        case "render_jobs": return !["list", "status"].contains(settings["action"]?.stringValue ?? "")
        default: return !onlyLooks(tool, settings)
        }
    }

    static func annotations(for tool: String, includeTitle: Bool = true) -> JSONValue {
        let still = onlyLooks(tool)
        let writes = writesFiles.contains(tool) || ["export_", "scene_export_"].contains { tool.hasPrefix($0) }
        var hints: [String: JSONValue] = [
            "readOnlyHint": .bool(still && !writes),
            "destructiveHint": .bool(["_delete", "_remove", "_clear", "_purge_unused_materials"].contains { tool.hasSuffix($0) }),
            "openWorldHint": .bool(["asset_library", "render_dispatch", "render_jobs"].contains(tool))
        ]
        // The short list already carries the name from which this label is derived.
        if includeTitle { hints["title"] = .string(words(tool)) }
        return .object(hints)
    }

    // MARK: Search

    private static let alike: [Set<String>] = [
        ["stairs", "staircase", "steps"], ["round", "bevel", "chamfer", "fillet", "rounded"], ["cut", "slice", "bisect", "knife"],
        ["hole", "subtract", "difference", "boolean", "combine", "union"], ["light", "lamp", "lighting"], ["tree", "forest", "pine"],
        ["copy", "duplicate", "clone"], ["color", "colour", "material"], ["picture", "image", "render"], ["sky", "environment", "sunset", "hdri"],
        ["fog", "mist", "haze", "atmosphere"], ["smoke", "fire", "flame", "flames", "steam", "campfire", "volume"], ["move", "transform", "position", "rotate", "scale"], ["animate", "animation", "keyframe", "clip"],
        ["house", "cabin", "chalet", "cottage", "villa"], ["ground", "terrain", "landscape", "floor"], ["smooth", "subdivide", "subdivision"],
        ["bone", "skeleton", "rig"], ["cloth", "fabric"], ["attach", "hold", "carry", "wear", "grab"], ["undo", "history"], ["text", "letters", "lettering"], ["movie", "video", "mp4"],
        ["game", "unreal", "unity", "godot", "engine"], ["lod", "lods", "detail"], ["collision", "collider", "colliders", "hitbox"]
    ]

    /// What people call these tools when neither the name nor the description says it that way.
    private static let nicknames: [String: Set<String>] = [
        "composite_graph": ["look", "looks", "cinema", "cinematic", "noir", "dreamy", "crisp", "glow", "grade", "grading", "finish", "filter", "style", "mood", "vignette", "shot", "film"],
        "make_realistic": ["look", "looks", "surfaces", "surface", "details"],
        "scene_examples": ["gallery", "browse", "featured", "learn", "studies", "examples"],
        "scene_open": ["example", "examples", "sample", "demo", "library", "project", "file", "load"],
        "weather": ["rain", "raining", "rainy", "snow", "snowing", "snowfall", "snowflakes", "storm", "stormy", "thunderstorm", "blizzard", "downpour", "drizzle", "shower", "wet", "street", "ground", "winter", "sunny", "fair"],
        "rig_animate": ["idle", "walk", "run", "jump", "attack", "wave", "cycle", "loop", "animation", "animate", "character", "keyframes", "poses"],
        "character_add": ["character", "person", "detailed", "realistic", "fingers", "face", "body", "hero", "human", "humanoid", "npc", "low", "poly", "biped", "player", "enemy", "villager", "animated", "walking"],
        "animal_add": ["animal", "dog", "horse", "deer", "wolf", "fox", "cow", "pony", "donkey", "pig", "sheep", "goat", "cat", "pet", "creature", "beast", "quadruped", "four", "legged", "legs", "farm", "forest", "mount", "wildlife", "hooves", "paws", "antlers"],
        "animal_shape": ["animal", "shape", "taller", "longer", "legs", "neck", "tail", "ears", "antlers", "mane", "slider", "proportions", "breed", "reshape"],
        "animal_moves": ["animal", "dog", "horse", "deer", "trot", "gallop", "turn", "quadruped", "gait"],
        "scene_inspect_material_usage": ["materials", "material", "list", "ids", "id", "colors", "used"],
        "mesh_points": ["points", "vertices", "vertex", "positions", "coordinates", "read"],
        "rig_reduce_bones": ["bones", "joints", "fewer", "reduce", "remove", "game", "optimize", "budget", "skeleton"],
        "character_hair": ["hair", "hairstyle", "haircut", "ponytail", "braid", "bun", "curls", "curly", "spiky", "bob", "wig", "blond", "cards", "strands", "fringe", "anime", "locks", "plaits", "pigtails", "ribbon"],
        "character_face": ["face", "anime", "eyes", "eyelashes", "lashes", "jaw", "chin", "cheeks", "brows", "eyebrows", "nose", "mouth", "lips", "expression", "smirk", "fierce", "iris", "manga"],
        "character_studio_inspect": ["measure", "measurements", "height", "proportions", "landmarks", "armspan", "cranial", "depth", "portrait", "photo"],
        "character_studio_review": ["resize", "preview", "taller", "shorter", "cranial", "skull", "depth", "Iona", "photo", "fit", "profile", "front", "portrait", "landmarks"],
        "game_set_looks": ["set", "sets", "assets", "matching", "low", "poly", "kit", "pack", "props", "forest", "pirate", "space", "castle", "game"],
        "game_set_build": ["set", "sets", "assets", "matching", "low", "poly", "kit", "pack", "props", "restyle", "game"],
        "game_set_check": ["set", "matching", "fit", "consistent", "rules", "guide", "game"],
        "rig_set_weights": ["weights", "exact", "skin", "vertex", "bone", "influence", "bind"], "rig_get_weights": ["weights", "skin", "vertex", "bone", "influence"],
        "character_hands": ["hand", "hands", "finger", "fingers", "thumb", "fist", "grip", "hold", "grab", "point", "pointing", "pinch", "fingertips", "hip", "gesture", "hammer", "handle"],
        "character_ruffle": ["ruffle", "ruffles", "frill", "frills", "skirt", "overskirt", "petticoat", "gown", "lace", "collar", "cuffs", "pleats", "gathers", "folds", "cloth", "anime", "costume"],
        "character_strap": ["belt", "belts", "strap", "straps", "buckle", "buckles", "leather", "lace", "laces", "lacing", "corset", "cuff", "cuffs", "bracer", "harness", "pouch", "holster", "rivet", "rivets", "eyelets", "stitching", "watch", "gear"],
        "character_dress": ["clothes", "clothing", "outfit", "dress", "wear", "shirt", "jacket", "coat", "trousers", "pants", "jeans", "boots", "shoes", "hat", "costume", "garment", "undress"],
        "character_gun": ["gun", "rifle", "pistol", "handgun", "shoot", "shooter", "fire", "reload", "magazine", "slide", "bolt", "aim", "weapon", "soldier"],
        "character_moves": ["wave", "waving", "hello", "greet", "goodbye", "nod", "yes", "shake", "head", "no", "point", "pointing", "cheer", "celebrate", "victory", "sit", "sitting", "chair", "talk", "talking", "speak", "gesture", "gestures", "dance", "dancing", "emote", "emotes", "friendly", "down", "idle", "walk", "run", "jump", "attack", "flip", "somersault", "backflip", "sword", "weapon", "slash", "stance", "combat", "fight", "cycle", "loop", "animation", "animate", "ready", "locomotion", "moveset"],
        "match_video": ["video", "movie", "footage", "clip", "film", "camera", "track", "tracking", "matchmove", "solve", "vfx", "real", "place", "mp4"],
        "move_transfer": ["retarget", "retargeting", "mocap", "motion", "capture", "bvh", "mixamo", "video", "movie", "mp4", "film", "another", "skeleton", "armature", "copy", "animation", "transfer", "clip"],
        "motion_check": ["gravity", "flight", "sliding", "slide", "feet", "foot", "skating", "loop", "seam", "validate", "speed", "gap", "animation"],
        "rig_add_human": ["character", "person", "hero", "human", "humanoid", "npc", "low", "poly", "skeleton", "biped"],
        "texture_set": ["atlas", "combine", "merge", "shared", "share", "pack", "one", "material", "draw", "calls"],
        "light_layers": ["pass", "passes", "aov", "aovs", "exr", "separate", "split", "compositing", "diffuse", "specular", "glossy", "reflection", "emission", "indirect", "render"],
        "light_bake": ["lightmap", "shadow", "shadows", "lighting", "baked", "second", "uv", "ambient", "bounce", "game"],
        "detail_bake": ["high", "low", "poly", "highpoly", "lowpoly", "roughness", "metal", "emission", "glow", "transfer", "texture", "normal"],
        "game_asset_palette": ["texture", "atlas", "swatch", "swatches", "recolor", "shared", "material", "colors"],
        "project_palette": ["palette", "colors", "theme", "season", "summer", "winter", "night", "look", "looks", "recolor", "swap", "scheme"],
        "scene_scatter_objects": ["trees", "tree", "grass", "rock", "ground", "forest"],
        "object_rule_set": ["constraint", "foot", "feet", "ground", "floor", "piston", "rod", "rope", "bumper", "hinge", "latch", "lid", "driver", "driven", "stick", "terrain", "shrinkwrap", "limit", "between", "average", "gear", "wheel"],
        "constraint_add": ["aim", "at", "copy", "location", "child", "orbit", "look", "track", "match", "place", "turn", "size", "follow"],
        "objects_join": ["meshes", "mesh", "merge", "combine", "weld", "single", "one", "attach", "together", "unite"],
        "material_vary_copies": ["vary", "variation", "variety", "random", "randomize", "bricks", "planks", "tiles", "stones", "crates", "stamped", "repeated", "identical", "different"],
        "material_relief": ["normal", "map", "bump", "bumps", "dents", "inverted", "inside", "out", "green", "directx", "opengl", "flip"],
        "image_add": ["texture", "picture", "import", "load", "swatches", "png", "jpeg"],
        "game_asset_set": ["level", "lod", "collision", "collider", "hitbox", "unreal", "unity", "godot"],
        "game_asset_hollow": ["collision", "collider", "arch", "door", "doorway", "chair", "hut", "walk", "through", "hollow", "opening", "convex", "decomposition"],
        "game_asset_textures": ["texture", "image", "size", "resolution", "shrink", "downscale", "smaller", "memory", "budget", "optimize", "big"],
        "game_asset_far_picture": ["impostor", "imposter", "billboard", "card", "cards", "distance", "distant", "tree", "foliage", "background"],
        "mesh_turn_right_side_out": ["inside", "outside", "inverted", "flipped", "normals", "dark", "black", "unlit", "backfaces", "winding"],
        "game_asset_check": ["ready", "budget", "triangles", "validate", "unreal", "unity", "godot"],
        "game_asset_export": ["fbx", "gltf", "unreal", "unity", "godot", "engine"],
        "scene_palette_harmonize": ["style", "theme", "colors", "mood"],
        "build_steps": ["mesh", "custom", "vertices", "faces", "parts", "batch"]
    ]

    /// What people say when they want something done, in their words, with the tools that do it. These count like the name of a tool.
    /// Every new feature adds the words a person would use here, and one sentence to ToolGuideTests.
    static let sayings: [String: Set<String>] = [
        "make_realistic": ["realistic", "real", "realism", "photorealism", "photorealistic", "photoreal", "lifelike", "believable", "realistically", "natural", "pbr"],
        "weather": ["weather", "storm", "stormy", "rain", "raining", "rainfall", "drizzle", "downpour", "snow", "snowing", "snowfall", "flurries", "precipitation"],
        "cad_link_studio": ["assembly", "linked", "maccad", "product", "photograph"],
        "object_transform": ["bigger", "smaller", "larger", "taller", "higher", "lower", "wider", "narrower", "thinner", "thicker", "size", "resize", "left", "right", "up", "down", "closer", "apart", "turn", "rotate", "upside", "tall", "wide", "move"],
        "object_delete": ["rid", "remove", "erase", "delete", "gone", "away"],
        "material_anime": ["cartoon", "anime", "drawn", "comic", "ghibli", "toon", "cel"],
        "animation_create_turntable": ["spin", "spinning"],
        "render_movie": ["movie", "video", "film"],
        "curve_draw": ["path", "freehand", "spline"],
        "draw_piece": ["rope", "vine", "ivy", "fence", "wooden", "draw", "surface"],
        "scene_summary_stats": ["many", "count", "triangles", "statistics"],
        "object_duplicate": ["copy", "clone", "copies", "another", "twice", "row", "several"],
        "scene_undo": ["undo", "back", "wrong", "revert", "before", "mistake", "oops"],
        "object_add_3d_text": ["write", "words", "letters", "sign"],
        "scene_new": Set(["start", "scratch", "fresh", "blank"]).union(StudioStarter.featured.map(\.rawValue)),
        "scene_open": ["open", "load"],
        "render_workers": ["paired", "devices", "computers"],
        "render_dispatch": ["distributed", "farm", "offload", "remote", "pool"],
        "render_jobs": ["queue", "pause", "resume", "cancel", "progress"],
        "render_frame": ["picture", "photo", "image", "render", "quality", "final", "photorealistic", "poster", "wallpaper", "grainy", "noisy", "show", "see"],
        "camera_frame_subject": ["zoom", "closer", "closeup", "above", "below", "behind", "angle", "view", "side", "see", "shoot", "camera", "frame"],
        "camera_edit": ["blur", "blurry", "background", "lens", "focus"],
        "asset_library": ["simready", "nvidia", "smithsonian", "museum", "semantic", "furnish", "layout", "sofa", "sketchfab", "attribution", "polyhaven", "haven", "ambientcg", "kenney", "quaternius", "props", "catalog", "online", "download", "workshop", "fake", "plastic", "texture", "textures", "materials", "wood", "wooden", "oak", "walnut", "pine", "planks", "stone", "brick", "bricks",
                          "marble", "concrete", "plaster", "tiles", "metal", "steel", "copper", "gold", "golden", "rust", "rusty", "leather", "linen", "wool", "velvet", "fabric", "water", "sea", "ice", "sand", "soil", "grass", "moss",
                          "bark", "glass", "wax", "skin", "paper", "shiny", "shinier", "worn", "weathered", "dirty", "old"],
        "material_create": ["red", "blue", "green", "yellow", "orange", "purple", "pink", "black", "white", "brown", "gray", "gold", "golden", "silver", "paint", "shiny", "shinier", "matte", "glow", "glowing", "transparent", "color", "mirror", "reflect", "reflective", "chrome"],
        "material_assign": ["paint", "color"],
        "environment_set": ["rainy", "day", "daytime", "night", "nighttime", "sunny", "morning", "evening", "sunset", "sunrise", "bright", "brighter", "dark", "darker", "mood", "beach"],
        "sky_edit": ["day", "daytime", "night", "nighttime", "stars", "moon", "moonlight", "sun", "sunny", "sunset", "sunrise", "noon", "morning", "evening", "dusk", "dawn"],
        "light_edit": ["bright", "brighter", "dark", "darker", "dim", "dimmer", "warm", "warmer", "cooler", "softer", "shadow", "shadows"],
        "object_particles": ["sparks", "dust", "confetti", "leaves"], "object_add_particle_emitter": ["sparks", "fireflies", "embers"],
        "scene_volume": ["smoke", "fire", "flames", "breathe", "steam", "mist"],
        "object_physics": ["fall", "falls", "falling", "bounce", "bouncing", "topple", "collapse", "drop", "crash", "throw", "collide"],
        "object_shatter": ["break", "broken", "smash", "pieces", "explode"],
        "physics_simulate_cloth": ["flag", "cape", "cloak", "curtain", "blanket", "tablecloth"], "force_field": ["wind", "windy", "breeze"],
        "character_add": ["girl", "boy", "woman", "man", "lady", "guy", "child", "kid", "people", "somebody", "king", "queen", "princess", "wizard", "witch", "knight", "warrior", "pirate", "elf"],
        "character_face": ["sad", "happy", "angry", "smile", "smiling", "frown", "laugh", "surprised", "mood"], "face_slider_edit": ["sad", "happy", "angry", "smile", "smiling", "frown", "laugh", "surprised", "blink"],
        "character_moves": ["runs", "running", "walks", "walking", "jumps", "jumping", "dance", "dancing"],
        "rig_pose_edit": ["sit", "sitting", "head", "arm", "arms", "leg", "legs", "bend", "raise", "lean"],
        "object_add_concept_supercar": ["car", "vehicle", "automobile"], "object_add_katana": ["sword", "blade"], "object_add_vintage_motorcycle": ["bike", "motorbike"],
        "build_steps": ["truck", "bus", "spaceship", "robot", "shield", "axe", "furniture", "sofa", "couch", "table", "bed", "shelf", "toy", "machine", "cup"],
        "mesh_boolean": ["hole", "holes", "subtract", "union"],
        "mesh_bevel": ["edges", "softer", "rounder", "sharp"],
        "scene_reference_picture": ["photo", "guide", "reference", "drawing", "sketch"],
        "inspect_blend": ["blender", "inventory", "migration"],
        "convert_blend": ["blender", "migration", "linked", "libraries"],
        "export_blend": ["blend", "native", "copy", "preflight"],
        "export_glb": ["blender", "web", "website", "send"], "export_usdz": ["iphone", "ipad", "ar", "vision", "quicklook"],
        "mesh_decimate": ["fewer", "lighter", "simpler"]
    ]

    /// Words that only the search reads. In the text of the tool they would repeat its choices and make the short list longer.
    private static let searchWords = [
        "modifier_add": "mirror, array, bevel, solidify, subdivide, simpleDeform, displace, shrinkwrap, transfer, lattice, weightedNormal, weld, boolean, remesh, decimate, smooth, wireframe, screw, curve, curveArray"
    ]

    /// Words of a sentence that say nothing about the tool. People and agents search with whole sentences.
    private static let small: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "it", "its", "i", "me", "my", "we", "us", "our", "you", "your", "he", "him", "his", "she", "her", "they", "them", "their",
        "to", "of", "with", "and", "or", "for", "in", "on", "into", "onto", "by", "as", "so", "if", "than", "then", "but", "is", "are", "was", "be", "am", "s", "m", "t", "d", "ll", "re", "ve",
        "make", "makes", "making", "add", "create", "some", "any", "please", "can", "could", "would", "should", "will", "want", "wants", "need", "needs", "let", "lets", "do", "does", "did", "have", "has",
        "more", "very", "too", "much", "really", "just", "now", "bit", "little", "nice", "like", "who", "what", "how", "there", "here"
    ]
    /// Words that count, but less than the thing they stand beside: "look" in "make it look old".
    private static let weak: Set<String> = ["build", "look", "looks", "looking", "show", "see", "put", "use", "using", "get", "give", "take", "go", "from", "at", "other", "side", "one", "old", "new", "whole", "change", "all", "not", "object", "scene", "thing"]

    /// The choices that a tool offers, in single words, so that "noir" or "brick" finds the tool that has it.
    private static let choices: [String: Set<String>] = Dictionary(MCPToolRegistry.allSchemas.map { schema in
        var words = Set<String>()
        func read(_ value: JSONValue) {
            if let list = value.arrayValue { list.forEach(read) }
            for (key, inner) in value.objectValue ?? [:] {
                if key == "enum" { for choice in inner.arrayValue ?? [] { words.formUnion(split(spaced(choice.stringValue ?? ""))) } } else { read(inner) }
            }
        }
        read(schema.inputSchema)
        return (schema.name, words)
    }, uniquingKeysWith: { first, _ in first })

    /// "auroraNight" as "aurora Night".
    private static func spaced(_ text: String) -> String {
        var result = "", small = false
        for letter in text {
            if letter.isUppercase, small { result.append(" ") }
            result.append(letter); small = letter.isLowercase || letter.isNumber
        }
        return result
    }

    /// Invert the catalog once. Each posting stores the strongest way a word
    /// matches a tool, so finding a word twice in a schema cannot outweigh a name.
    private static let matches: [String: [String: Int]] = {
        var postings = [String: [String: Int]]()
        for schema in MCPToolRegistry.allSchemas {
            let tool = schema.name
            let name = split(tool)
            let text = Set(split(schema.description + " " + (searchWords[tool] ?? "")))
            func add(_ word: String, _ weight: Int) {
                if weight > (postings[word]?[tool] ?? 0) { postings[word, default: [:]][tool] = weight }
            }
            for family in alike {
                if name.contains(where: family.contains) { for word in family { add(word, 6) } }
                else if !text.isDisjoint(with: family) { for word in family { add(word, 2) } }
            }
            for word in text {
                add(word, 4)
                if word.hasSuffix("s") { add(String(word.dropLast()), 4) }
            }
            for word in choices[tool] ?? [] { add(word, 4); add(word + "s", 4) }
            for word in name {
                add(word, 12); add(word + "s", 12)
                if word.count > 4 {
                    for length in 4..<word.count { add(String(word.prefix(length)), 8) }
                }
            }
            for word in nicknames[tool] ?? [] { add(word, 11); add(word + "s", 11) }
            for word in sayings[tool] ?? [] { add(word, 13) }
        }
        return postings
    }()

    /// A name copied from the map always opens just that schema, even when
    /// another tool has a stronger synonym or the name includes a filler word.
    private static func exact(_ words: [String]) -> MCPToolSchema? {
        byName[words.joined(separator: "_")]
    }

    static func search(_ query: String) -> [MCPToolSchema] {
        let all = split(query)
        if let named = exact(all) { return [named] }
        let telling = all.filter { !small.contains($0) }
        return rank(telling.isEmpty ? all : telling).map(\.schema)
    }

    // A verb and its subject together carry more meaning than either
    // alone. Keep the ordinary word matches so the alternatives stay visible.
    private static let objects: Set<String> = {
        let props = byName.keys.filter { $0.hasPrefix("object_add_") }.compactMap { split($0).last }
        return Set(props).union(sayings["build_steps"] ?? []).union(["model", "mesh", "object", "prop", "wall", "roof", "door", "tree"])
    }()
    private static let intentions: [(tool: String, actions: Set<String>, subjects: Set<String>)] = [
        ("light_edit", ["dim", "softer", "brighter", "warmer", "cooler", "up", "down"], ["lamp", "lamps", "light", "lights", "shadow", "shadows"]),
        ("scene_auto_light", ["three", "3", "studio", "automatic"], ["lighting", "lights", "softboxes"]),
        ("camera_frame_subject", ["fit", "everything", "frame", "squeeze"], ["shot", "picture", "camera", "view", "photo"]),
        ("cad_link_studio", ["photo", "photograph", "studio", "lighting", "light"], ["assembly", "linked", "maccad", "cad"]),
        ("character_studio_recipe", ["windblown", "windswept", "wind", "blowing", "scalp"], ["hair", "strands", "strand", "hairline"]),
        ("character_studio_inspect", ["studio", "measure", "measurements", "proportions", "height"], ["character", "body", "figure"]),
        ("character_add", ["human", "humanoid", "person"], ["figure", "character", "body"]),
        ("rig_add_human", ["rig", "rigging", "bones", "skeleton"], ["person", "human", "humanoid", "biped"]),
        ("animal_moves", ["walk", "run", "idle", "turn", "locomotion", "walking", "running", "gallop", "trot"], ["horse", "deer", "dog", "animal", "pony", "fox", "wolf"]),
        ("animal_shape", ["ears", "antlers", "mane", "tail", "longer", "shorter", "taller"], ["horse", "deer", "dog", "animal", "pony", "fox", "wolf"]),
        ("mesh_boolean", ["hole", "holes", "opening"], ["cut", "through", "punch", "drill"]),
        ("object_duplicate", ["copy", "duplicate", "clone"], objects),
        ("object_transform", ["taller", "thinner", "wider", "bigger", "smaller", "shorter", "higher", "lower"], objects)
    ]

    private static func rank(_ terms: [String]) -> [(schema: MCPToolSchema, worth: [Int])] {
        let onlyWeak = terms.allSatisfy(weak.contains)
        var hits = terms.map { matches[$0] ?? [:] }
        let words = Set(terms)
        for intent in intentions where !intent.actions.isDisjoint(with: words) && !intent.subjects.isDisjoint(with: words) {
            for (i, word) in terms.enumerated() where intent.actions.contains(word) || intent.subjects.contains(word) {
                hits[i][intent.tool] = 16
            }
        }
        var scores: [String: Int] = [:]
        for (term, tools) in zip(terms, hits) {
            let multiplier = weak.contains(term) && !onlyWeak ? 3 : 10
            for (tool, points) in tools { scores[tool, default: 0] += points * multiplier }
        }
        for tool in everyday where scores[tool] != nil { scores[tool, default: 0] += 5 }
        return scores.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.compactMap { tool, _ in
            guard let schema = byName[tool] else { return nil }
            return (schema, hits.map { $0[tool] ?? 0 })
        }
    }

    /// When no tool fits a search as a whole: the tools that fit single words of it well, with those words. Nil when the best tool does fit.
    static func looseMatches(_ query: String) -> [(tool: String, words: [String])]? {
        let all = split(query)
        if exact(all) != nil { return nil }
        let terms = all.filter { $0.count > 1 && !small.contains($0) && !weak.contains($0) }
        // Only words such as "look": whatever was found is all there is to say.
        guard !terms.isEmpty else { return search(query).isEmpty ? [] : nil }
        let ranked = rank(terms)
        guard let best = ranked.first else { return [] }
        // "A girl with long hair and a blue dress" needs several tools. Together the first three have a name for half of it.
        let together = terms.indices.filter { index in ranked.prefix(3).contains { $0.worth[index] >= 11 } }.count
        guard together < 2 || together * 2 < terms.count else { return nil }
        let met = best.worth.filter { $0 >= 4 }.count
        // What people say for a tool counts by itself. One word in a description may be there by chance. Half of the words, or one in a name, is not.
        guard best.worth.max()! < 13, met * 2 < terms.count || met < terms.count && best.worth.max()! <= 4 else { return nil }
        return ranked.filter { $0.worth.max()! >= 8 }.prefix(5).map { found in
            (found.schema.name, zip(terms, found.worth).filter { $1 >= 8 }.map(\.0))
        }
    }

    // MARK: Map

    /// The areas of the map, in the words of a person. A tool belongs to the first area that has its name, or its first words.
    private static let areas: [(title: String, tools: [String])] = [
        ("Work with the person", ["session_"]), ("Find and run tools", ["tools_", "build_", "script_", "automation_", "action_adjust"]),
        ("Open, save and restore a project", ["scene_examples", "scene_new", "scene_open", "scene_save", "scene_undo", "scene_redo", "scene_history", "history_", "scene_diff"]),
        ("Look at the scene, count and check", ["scene_inspect", "scene_summary_stats", "scene_health_audit", "scene_validate", "scene_audit", "scene_analyze", "scene_blender", "scene_v7", "scene_v8", "scene_print", "scene_purge"]),
        ("Lighting, lamps, sun, sky and weather", ["object_add_light", "add_area_light", "light_", "scene_auto_light", "scene_set_all_lights", "scene_create_rim", "sky_", "weather", "environment_", "configure_atmosphere", "scene_volume", "volume_"]),
        ("Camera and views", ["match_video", "object_add_camera", "camera_", "scene_focus", "scene_auto_compose", "scene_reference"]),
        ("Rain, snow, sparks, falling, cloth, wind, breaking", ["object_add_particle_emitter", "object_particles", "force_", "object_physics", "physics_", "object_shatter"]),
        ("Hair and fur", ["character_hair", "object_add_hair_fur", "mesh_groom"]),
        ("Characters and animals with faces, clothes, hands and ready moves", ["animal_", "character_", "rig_add_human", "rig_add_articulated", "face_", "shape_"]),
        ("Bones, poses and any other move", ["rig_", "pose_", "move_", "motion_", "object_attach_to_bone", "bake_"]),
        ("Motion of things over time", ["animation_", "clip_", "key_", "keyframe_", "fcurve_", "constraint_", "object_rule_set"]),
        ("Surfaces, real materials, colors, patterns, painting and wear", ["make_realistic", "asset_library", "material_", "shader_", "texture_", "image_", "surface_", "object_paint", "object_wear", "mesh_paint", "project_palette", "scene_palette", "scene_batch_material", "scene_replace", "detail_", "uv_"]),
        ("Pictures, movies and looks of the finished picture", ["render_", "composite_", "compositor_", "configure_post", "scene_apply_studio_look", "deliver_shots", "scene_compare", "scene_shader"]),
        ("Matching sets of game pieces from one sentence", ["game_set_"]),
        ("Game assets, web, phone, printing and other exports", ["export_", "scene_export", "game_", "deliver_", "collection_export"]),
        ("MacCad Live Link", ["cad_"]), ("Bring files in", ["import_", "inspect_blend", "convert_blend"]),
        ("Whole surroundings at once", ["scene_create_", "scene_add_", "studio_", "building_"]),
        ("Ready things, each made in one step", ["object_add_"]),
        ("Place, copy, scatter and tidy", ["object_", "objects_", "scene_", "selection_", "group_", "visibility_", "clipboard_"]),
        ("Shape and model by hand", ["mesh_", "modifier_", "curve_", "draw_piece", "edge_", "sculpt_"]),
        ("Rules that build shapes", ["geo_", "geonodes_", "node_"])
    ]

    // Keep full names on the map so callers can use them verbatim.
    private static let sections: [(title: String, tools: [String])] = {
        var lines = areas.map { (title: $0.title, tools: [String]()) }
        lines.append(("Other", []))
        for name in byName.keys.sorted() {
            let area = areas.firstIndex { area in
                area.tools.contains { name == $0 || name.hasPrefix($0.hasSuffix("_") ? $0 : $0 + "_") }
            }
            lines[area ?? areas.count].tools.append(name)
        }
        return lines.filter { !$0.tools.isEmpty }
    }()

    static let map = sections.map { "\($0.title): " + $0.tools.joined(separator: ", ") }

    /// A focused map fits into a follow-up answer without repeating hundreds
    /// of unrelated names. A normal-map request remains a regular search.
    private static func focusedMap(_ subject: [String]) -> MCPToolCallResult {
        let topics = Set(subject.filter { !small.contains($0) })
        let lines = zip(sections, map).compactMap { section, line -> JSONValue? in
            let words = Set(split(section.title) + section.tools.flatMap(split))
            let matches = topics.allSatisfy { word in
                words.contains(word) || words.contains(word + "s") ||
                    (word.hasSuffix("s") && words.contains(String(word.dropLast())))
            }
            return matches ? .string(line) : nil
        }
        if lines.isEmpty { return overview("No matching area. ") }
        return .json(.object([
            "tools": .array([]), "map": .array(lines),
            "note": .string("Search for a tool name to get its settings. Search for map to see every area.")
        ]))
    }

    /// What an agent gets when the search is not sure: everything there is, to choose from.
    private static func overview(_ note: String, _ more: [String: JSONValue] = [:]) -> MCPToolCallResult {
        .json(.object([
            "tools": .array([]), "note": .string(note + "Choose from the map, which names every tool, and search for that name to get its settings. For a wish with several parts, take one thing or action at a time. "
                                                 + "What has no ready tool can be built from parts with build_steps."),
            "map": .array(map.map { .string($0) })
        ].merging(more) { a, _ in a }))
    }

    /// The first search of an agent shows the map as well: a search can be sure and still be wrong. Whoever asks for a tool by its name knows what they want.
    static func find(_ settings: [String: JSONValue], showsMap: @autoclosure () -> Bool = false) throws -> MCPToolCallResult {
        let query = settings["query"]?.stringValue ?? ""
        let words = split(query)
        if query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("map:"), words.count > 1 {
            return focusedMap(Array(words.dropFirst()))
        }
        let named = exact(words)
        let request = words.filter { !small.contains($0) && !["show", "list", "see", "get", "available"].contains($0) }
        if ["map", "tools", "all", "everything", "tool map", "all tools", "tools map", "map tools"].contains(request.joined(separator: " ")) {
            _ = showsMap()
            return overview("")
        }

        // Keep meaningful title words (including apostrophes), but strip a
        // polite opening such as “could you please open” from the search.
        let title = query.lowercased().split(whereSeparator: \.isWhitespace).drop {
            ["can", "could", "would", "you", "please", "open", "load", "show", "me", "start"].contains($0)
        }
        let examples = named == nil ? ExampleDescriptions.names(for: title.joined(separator: " ")).prefix(3).map {
            ExampleDescriptions.entry(for: $0).title
        } : []
        let hint: [String: JSONValue] = examples.isEmpty ? [:] : ["examples": .array(examples.map { .string($0) }), "openExample": .string("Use scene_open with a title as path. Check optional local projects with scene_examples.")]
        var found = search(query)
        if examples.count == 1, words.contains("open") || words.contains("load"), let opener = byName["scene_open"] {
            found.removeAll { $0.name == opener.name }
            found.insert(opener, at: 0)
        } else if let loose = looseMatches(query) {
            _ = showsMap()
            var more = hint
            if !loose.isEmpty { more["onlyForWords"] = .array(loose.map { .object(["tool": .string($0.tool), "words": .array($0.words.map { .string($0) })]) }) }
            return overview((hint.isEmpty ? "No tool clearly does '\(query)'. " : "This sounds like an example. ")
                            + (loose.isEmpty ? "" : "onlyForWords lists tools that fit a single word of it, which may mean something else. "), more)
        }
        let full = min(10, max(1, settings["limit"]?.intValue ?? 4))
        var reply: [String: JSONValue] = [
            "tools": .array(found.prefix(full).map(\.jsonValue)),
            "howToCall": .string("Call tools_run with {\"tool\": name, \"settings\": {...}}. If your client lets you call the tool by its own name, that works too. Search for map to see every tool by area or map: lighting for one topic.")
        ]
        let rest = found.dropFirst(full).prefix(12)
        reply.merge(hint) { a, _ in a }
        if named == nil, showsMap() {
            reply["map"] = .array(map.map { .string($0) })
            reply["aboutMap"] = .string("Every tool by area, only with your first search. Search for map to see it again or map: materials for a single topic. When a tool in the map fits the wish better than those found, search for its name to get its settings.")
        }
        if !rest.isEmpty { reply["alsoFound"] = .array(rest.map { .string($0.name) }) }
        return .json(.object(reply))
    }

    /// The tool and settings that a tools_run call stands for. Other calls come back as they are.
    static func unwrap(_ tool: String, _ settings: [String: JSONValue]) throws -> (tool: String, settings: [String: JSONValue]) {
        guard tool == "tools_run" else { return (tool, settings) }
        try MCPToolRegistry.checkSettings(of: tool, in: settings)
        guard let inner = settings["tool"]?.stringValue, !inner.isEmpty, inner != "tools_run" else {
            throw MCPToolError(code: "MISSING_PARAM", message: "tools_run needs the name of another tool in 'tool'.",
                               suggestedAction: "Find one with tools_find.")
        }
        if let given = settings["settings"], !given.isNull, given.objectValue == nil {
            throw MCPToolError(code: "INVALID_SETTINGS", message: "'settings' has to be an object, such as {\"kind\": \"cube\"}.")
        }
        return (inner, settings["settings"]?.objectValue ?? [:])
    }

    static func unknownTool(_ name: String) -> MCPToolError {
        let near = search(name.replacingOccurrences(of: "_", with: " ")).prefix(5).map(\.name)
        return MCPToolError(code: "UNKNOWN_TOOL", message: "MacPoly has no tool named '\(name)'.",
                            suggestedAction: (near.isEmpty ? "" : "Close ones: \(near.joined(separator: ", ")). ") + "Search with tools_find.")
    }

    // MARK: Words for the person watching

    /// What a call is about to do, such as "Adding Roof". What it did is told from the project itself afterwards.
    static func doing(_ tool: String, _ settings: [String: JSONValue]) -> String {
        let name = settings["name"]?.stringValue
        let object = settings["object"]?.stringValue.flatMap { UUID(uuidString: $0) == nil ? $0 : nil }
        let kind = settings["kind"]?.stringValue
        func with(_ verb: String, _ fallback: String) -> String { "\(verb) \(object ?? name ?? fallback)" }
        switch tool {
        case "render_workers": return "Listing paired render workers"
        case "render_dispatch": return settings["action"]?.stringValue == "submit" ? "Submitting a distributed render" : "Checking a distributed render"
        case "render_jobs":
            switch settings["action"]?.stringValue {
            case "pause": return "Pausing a render job"
            case "resume": return "Resuming a render job"
            case "cancel": return "Cancelling a render job"
            default: return "Checking the render queue"
            }
        case "make_realistic": return settings["preview"]?.boolValue == true ? "Previewing realism changes" : "Making the scene look realistic"
        case "object_add_primitive": return "Adding \(name ?? kind.map { "a \($0)" } ?? "a shape")"
        case "object_add_light", "add_area_light": return "Adding \(name ?? "a light")"
        case "object_add_camera", "camera_frame_subject": return "Setting up the camera"
        case "object_transform": return with("Placing", "an object")
        case "object_duplicate": return with("Copying", "an object")
        case "object_delete": return with("Removing", "an object")
        case "object_rename", "object_reparent": return "Tidying the scene"
        case "motion_to_keys": return "Turning motion into keys"
        case "rig_pose_shape": return settings["action"]?.stringValue == "carry" ? "Carrying a pose forward" : "Shaping a pose"
        case "key_set": return settings["action"]?.stringValue == "key" ? "Adding keys" : "Looking after the key sets"
        case "object_rule_set": return with("Setting a rule for", "an object")
        case "object_attach_to_bone":
            switch settings["action"]?.stringValue {
            case "list": return "Looking at the bones"
            case "detach", "let_go": return with("Letting go of", "an object")
            default: return with("Handing over", "an object")
            }
        case "build_steps": return settings["label"]?.stringValue.map { "Building \($0.prefix(80))" } ?? "Building"
        case "build_commands": return "Looking up commands"
        case "game_asset_set", "game_asset_check", "game_asset_hollow", "game_asset_textures", "game_asset_far_picture": return "Preparing game assets"
        case "game_set_looks": return "Drawing three looks for a game set"
        case "game_set_build": return "Building a game set"
        case "game_set_check": return "Checking what fits the set"
        case "mesh_turn_right_side_out": return "Turning parts right side out"
        case "character_add": return "Bringing \(name ?? "a character") to life"
        case "character_studio_review_bake": return "Reviewing a dynamic bone take"
        case "character_studio_keys": return "Editing a Studio motion track"
        case "character_studio_shape": return "Setting Studio body measurements"
        case "character_studio_groom": return "Editing fitted hair guides"
        case "character_studio_fit": return "Reviewing clothing fit"
        case "character_studio_preview": return "Previewing a character pose"
        case "character_studio_export": return "Checking character delivery"
        case "character_studio_recipe": return "Preparing a character recipe"
        case "character_studio_open": return "Opening a character recipe"
        case "character_studio_save": return "Saving a character recipe"
        case "character_studio_review_add": return "Previewing a new character"
        case "character_studio_inspect": return "Inspecting character measurements"
        case "character_studio_review": return "Previewing a Character Studio edit"
        case "character_studio_apply": return "Applying the reviewed Character Studio edit"
        case "animal_add": return "Bringing \(name ?? "an animal") to life"
        case "animal_shape": return "Shaping \(settings["skeleton"]?.stringValue ?? "an animal")"
        case "animal_moves": return "Teaching \(settings["skeleton"]?.stringValue ?? "an animal") to move"
        case "character_strap": return "Buckling straps on \(settings["character"]?.stringValue ?? "a character")"
        case "character_ruffle": return "Gathering cloth for \(settings["character"]?.stringValue ?? "a character")"
        case "character_face": return "Shaping \(settings["character"]?.stringValue ?? "a character")’s face"
        case "character_hands": return "Posing \(settings["character"]?.stringValue ?? "a character")’s hands"
        case "character_dress": return "Dressing \(settings["character"]?.stringValue ?? "a character")"
        case "character_hair": return "Styling \(settings["character"]?.stringValue ?? "a character")’s hair"
        case "character_gun": return "Giving \(settings["skeleton"]?.stringValue ?? "a character") a \(settings["gun"]?.stringValue ?? "gun")"
        case "character_moves": return "Teaching \(settings["skeleton"]?.stringValue ?? "a character") to move"
        case "match_video": return "Finding how the camera of a video moved"
        case "move_transfer": return "Teaching \(settings["to"]?.stringValue ?? "a character") a move"
        case "motion_check": return "Watching how the characters move"
        case "rig_animate": return "Animating \(settings["clip"]?.stringValue ?? "a character")"
        case "texture_set": return "Sharing one set of textures"
        case "cad_link_load": return "Linking a MacCad assembly"
        case "cad_link_refresh": return "Updating the MacCad assembly"
        case "cad_link_status": return "Checking the MacCad link"
        case "cad_link_finish": return "Adjusting a linked finish"
        case "cad_link_studio": return "Lighting the assembly for a product photograph"
        case "cad_link_sculpt": return "Shaping a linked part"
        case "cad_link_return": return "Saving changes for review in MacCad"
        case "light_bake": return "Baking light and shadow"
        case "detail_bake": return "Drawing fine detail onto light models"
        case "game_asset_palette": return "Sharing one color palette"
        case "project_palette": return "Choosing the colors of the project"
        case "material_relief": return "Checking which way the bumps point"
        case "image_add": return "Adding \(settings["name"]?.stringValue ?? "a picture")"
        case "material_create": return "Mixing \(name ?? "a material")"
        case "material_assign": return with("Coloring", "an object")
        case "modifier_add": return with("Shaping", "an object")
        case "environment_set", "configure_atmosphere": return "Setting the light and sky"
        case "weather":
            switch settings["kind"]?.stringValue {
            case "rain": return "Making it rain"
            case "snow": return "Making it snow"
            case "storm": return "Starting a storm"
            case "stop": return "Clearing the weather"
            default: return "Looking over the scene"
            }
        case "scene_volume", "volume_bake":
            let target = object.map { String($0.prefix(80)) } ?? kind ?? "smoke"
            switch settings["action"]?.stringValue {
            case "add": return "Adding \(name ?? kind ?? "smoke")"
            case "remove": return "Removing \(target)"
            case "run": return "Baking \(target)"
            case "cancel": return "Stopping the bake of \(target)"
            case "clear": return "Clearing the bake of \(target)"
            case "inspect", "status": return "Looking over the scene"
            default: return "Adjusting \(target)"
            }
        case "scene_new": return "Starting a new project"
        case "scene_open": return "Opening a project"
        case "scene_save": return "Saving"
        case "visibility_change": return "Hiding and showing parts"
        case "clipboard_use": return "Copying and pasting"
        case "objects_join": return "Joining \(name ?? "objects")"
        case "objects_edit": return "Changing several objects"
        case "scene_arrange": return "Tidying the scene list"
        case "action_adjust": return "Correcting the last step"
        case "history_go": return "Looking through the steps"
        case "selection_transform": return "Placing the selection"
        case "selection_region": return "Selecting an area"
        case "scene_undo": return "Taking back a step"
        case "scene_redo": return "Repeating a step"
        case "scene_inspect", "scene_validate", "scene_history", "scene_diff": return "Looking over the scene"
        default: break
        }
        if tool.hasPrefix("object_add_") { return "Adding \(name ?? words(String(tool.dropFirst("object_add_".count))).lowercased())" }
        if tool.hasPrefix("render_") { return "Taking a picture" }
        if tool.contains("export_") { return "Exporting" }
        if tool.hasPrefix("import_") { return "Bringing in a file" }
        if tool.hasPrefix("mesh_") { return with("Shaping", "a mesh") }
        if tool.hasPrefix("rig_") { return with("Rigging", "a character") }
        if tool.contains("light") { return "Setting up the lights" }
        if tool.contains("animation") || tool.contains("clip") || tool.contains("keyframe") { return "Animating" }
        if tool.contains("material") || tool.contains("shader") { return "Working on materials" }
        return onlyLooks(tool) ? "Looking over the scene" : "Working on \(words(tool).lowercased())"
    }

    static func words(_ tool: String) -> String {
        let text = tool.split(separator: "_").joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func split(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
