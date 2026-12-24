import PolyCore
import SwiftUI

/// Says at the right place that an object used here was deleted.
struct MissingLinkNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11.5)).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("macpoly.inspector.missingLink")
    }
}

/// Keeps a picker from looking empty while it still points to a deleted object.
struct DeletedObjectChoice: View {
    let id: ObjectID?
    let scene: DocumentSnapshot

    var body: some View {
        if let id, scene.objects[id] == nil { Text("Deleted Object").tag(ObjectID?.some(id)) }
    }
}
