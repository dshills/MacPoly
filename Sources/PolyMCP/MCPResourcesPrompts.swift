import Foundation
import PolyCore

// MARK: - MCP Resources & Prompts

internal struct MCPResourcePromptRegistry: Sendable {
    let host: any MCPDocumentHost
    let tools: MCPToolRegistry

    init(host: any MCPDocumentHost, tools: MCPToolRegistry) {
        self.host = host
        self.tools = tools
    }

    // MARK: - Resources

    static let resourceList: [JSONValue] = [
        .object([
            "uri": .string("macpoly://scene/summary"),
            "name": .string("Scene Summary"),
            "description": .string("Full JSON summary of the current MacPoly scene including objects, bounds, materials, lights, cameras, clips, and semanticHash."),
            "mimeType": .string("application/json")
        ]),
        .object([
            "uri": .string("macpoly://scene/tree"),
            "name": .string("Scene Hierarchy Tree"),
            "description": .string("Parent-child hierarchy tree of collections and scene objects."),
            "mimeType": .string("application/json")
        ]),
        .object([
            "uri": .string("macpoly://scene/diagnostics"),
            "name": .string("Scene Validation Diagnostics"),
            "description": .string("Complete topology, modifier, resource, and animation validation report."),
            "mimeType": .string("application/json")
        ]),
        .object([
            "uri": .string("macpoly://scene/history"),
            "name": .string("Undo/Redo History"),
            "description": .string("Current undo/redo stack summary and document dirty state."),
            "mimeType": .string("application/json")
        ])
    ]

    func readResource(uri: String) async throws -> JSONValue {
        let text: String
        switch uri {
        case "macpoly://scene/summary":
            text = await tools.buildSceneInspectJSON().toPrettyJSONString()

        case "macpoly://scene/tree":
            let snapshot = await host.readSnapshot()
            text = buildHierarchyTree(snapshot: snapshot).toPrettyJSONString()

        case "macpoly://scene/diagnostics":
            text = await tools.buildSceneValidateJSON().toPrettyJSONString()

        case "macpoly://scene/history":
            let summary = await host.readHistorySummary()
            text = tools.historySummaryJSON(summary).toPrettyJSONString()

        default:
            throw MCPToolError(
                code: "RESOURCE_NOT_FOUND",
                message: "Unknown resource URI '\(uri)'.",
                suggestedAction: "Call resources/list to see valid macpoly:// resource URIs."
            )
        }

        return .object([
            "contents": .array([
                .object([
                    "uri": .string(uri),
                    "mimeType": .string("application/json"),
                    "text": .string(text)
                ])
            ])
        ])
    }

    private func buildHierarchyTree(snapshot: DocumentSnapshot) -> JSONValue {
        func buildObjectNode(_ oid: ObjectID) -> JSONValue {
            guard let obj = snapshot.objects[oid] else { return .null }
            let children = snapshot.childObjectIDs(of: oid).map(buildObjectNode)
            let kindName: String = {
                switch obj.kind {
                case .mesh: return "mesh"
                case .empty: return "empty"
                case .camera: return "camera"
                case .light: return "light"
                }
            }()
            return .object([
                "id": .string(oid.uuidString),
                "name": .string(obj.name),
                "kind": .string(kindName),
                "children": .array(children)
            ])
        }

        let roots = snapshot.objectOrder
            .filter { snapshot.objects[$0]?.parentID == nil }
            .map(buildObjectNode)

        return .object([
            "sceneName": .string(snapshot.name),
            "rootCollectionID": .string(snapshot.rootCollectionID.uuidString),
            "roots": .array(roots)
        ])
    }

    // MARK: - Prompts

    static let promptList: [JSONValue] = [
        .object([
            "name": .string("build_prop_workflow"),
            "description": .string("Step-by-step hard-surface 3D prop modeling, modifier, UV, PBR material, and multiview verification workflow."),
            "arguments": .array([
                .object([
                    "name": .string("subject"),
                    "description": .string("The 3D prop or asset to build (e.g., 'retro desk lamp', 'sci-fi crate')."),
                    "required": .bool(true)
                ]),
                .object([
                    "name": .string("style"),
                    "description": .string("Optional visual style (e.g., 'stylized', 'realistic', 'industrial')."),
                    "required": .bool(false)
                ])
            ])
        ]),
        .object([
            "name": .string("lookdev_critique"),
            "description": .string("Render a 2x2 multiview contact sheet and beauty frame, inspect materials & lighting, and iterate on lookdev polish."),
            "arguments": .array([
                .object([
                    "name": .string("mood"),
                    "description": .string("Target lighting mood (e.g., 'studio', 'sunset', 'daylight', 'courtyard')."),
                    "required": .bool(false)
                ])
            ])
        ]),
        .object([
            "name": .string("animate_turntable_loop"),
            "description": .string("Create a seamless 360-degree turntable animation clip, verify poses, and render an MP4 or ProRes showcase movie."),
            "arguments": .array([
                .object([
                    "name": .string("target"),
                    "description": .string("Object or parent pivot name to rotate."),
                    "required": .bool(false)
                ]),
                .object([
                    "name": .string("durationSeconds"),
                    "description": .string("Loop duration in seconds (default 4)."),
                    "required": .bool(false)
                ])
            ])
        ])
    ]

    func getPrompt(name: String, arguments: [String: JSONValue]) throws -> JSONValue {
        switch name {
        case "build_prop_workflow":
            let subject = arguments["subject"]?.stringValue ?? "hard-surface 3D prop"
            let style = arguments["style"]?.stringValue ?? "clean industrial PBR"
            let instruction = """
            Build a \(style) 3D model of "\(subject)" in MacPoly using the MCP tools:
            1. Start cleanly with `scene_new` (template: "empty") or inspect existing objects with `scene_inspect`.
            2. Block out primary silhouette using `object_add_primitive` (cube, cylinder, cone, torus, uvSphere) and organize sub-parts under an empty root via `object_add_empty` + `object_reparent`.
            3. Refine geometry using `mesh_inset`, `mesh_extrude` (using normal selectors like "+Y"), `mesh_loop_cut`, and `modifier_add` (bevel, mirror, solidify, subdivide).
            4. Generate clean UVs (`uv_project` or `uv_unwrap_and_pack`), author rich PBR 2.0 materials with `material_create` (clearcoat, metallic, roughness, transmission) and assign them via `material_assign`.
            5. Frame with `object_add_camera`, add studio lighting with `object_add_light` and `environment_set`.
            6. Call `render_multiview_contact_sheet` to visually inspect Front, Right, Top, and 3/4 views, fix any proportion or shading issues, and validate with `scene_validate`.
            """
            return .object([
                "description": .string("3D prop authoring workflow for \(subject)"),
                "messages": .array([
                    .object([
                        "role": .string("user"),
                        "content": .object([
                            "type": .string("text"),
                            "text": .string(instruction)
                        ])
                    ])
                ])
            ])

        case "lookdev_critique":
            let mood = arguments["mood"]?.stringValue ?? "studio"
            let instruction = """
            Perform a look-development critique and polish pass targeting a "\(mood)" mood:
            1. Call `scene_inspect` and `scene_validate` to audit geometry, materials, lights, and cameras.
            2. Call `render_multiview_contact_sheet` and `render_frame` (width: 768, height: 768, samples: 4) to visually inspect silhouette, specular highlights, shadow readability, and material response.
            3. Tune `environment_set` (preset: "\(mood)", exposureStops, ambientIntensity, hdriRotationDegrees), refine light placement/intensity, and upgrade materials (roughness variation, clearcoat, metallic contrast) as needed.
            4. Re-render with `render_frame` to confirm the visual improvement and summarize what changed.
            """
            return .object([
                "description": .string("Lookdev critique and lighting/material polish workflow"),
                "messages": .array([
                    .object([
                        "role": .string("user"),
                        "content": .object([
                            "type": .string("text"),
                            "text": .string(instruction)
                        ])
                    ])
                ])
            ])

        case "animate_turntable_loop":
            let target = arguments["target"]?.stringValue ?? "the hero object"
            let duration = arguments["durationSeconds"]?.intValue ?? 4
            let fps = 24
            let totalFrames = max(24, duration * fps)
            let endFrame = totalFrames - 1
            let instruction = """
            Create a seamless 360-degree turntable loop for \(target) (\(duration)s at \(fps) fps):
            1. Inspect the scene with `scene_inspect` and ensure a centered pivot empty or target object exists.
            2. Create an animation clip using `clip_create` (name: "Turntable", fps: \(fps), startFrame: 0, endFrame: \(endFrame), terminalKeyFrame: \(totalFrames)).
            3. Insert linear rotation keyframes with `keyframe_insert` on channel "rotation" at frames 0 ([0,0,0]), \(totalFrames / 3) ([0,120,0]), \((totalFrames * 2) / 3) ([0,240,0]), and \(totalFrames) ([0,360,0]) for smooth continuous Y-axis spin.
            4. Verify mid-loop pose with `pose_evaluate` and preview frames with `render_frame`.
            5. Export the finished showcase video using `render_movie` (format: "mp4H264" or "proRes422").
            """
            return .object([
                "description": .string("Seamless 360-degree turntable animation workflow"),
                "messages": .array([
                    .object([
                        "role": .string("user"),
                        "content": .object([
                            "type": .string("text"),
                            "text": .string(instruction)
                        ])
                    ])
                ])
            ])

        default:
            throw MCPToolError(
                code: "PROMPT_NOT_FOUND",
                message: "Unknown prompt '\(name)'.",
                suggestedAction: "Call prompts/list to see available MacPoly prompts."
            )
        }
    }
}
