/// The next free name, numbered the way the app does it: Camera, Camera.001, Camera.002.
public func freeName(_ base: String, among taken: some Sequence<String>) -> String {
    NumberedName.unused(base, among: Set(taken))
}
