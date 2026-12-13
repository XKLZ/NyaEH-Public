import SwiftUI

extension View {
    // Keep SwiftUI's window delegate. An in-flight image load or commit must
    // finish before this window can disappear; pending edits stay dismissible
    // only after the user explicitly discards them.
    func resourceWindowProtection(store: ResourceManagementStore) -> some View {
        modifier(ResourceWindowProtection(store: store))
    }
}

private struct ResourceWindowProtection: ViewModifier {
    let store: ResourceManagementStore

    func body(content: Content) -> some View {
        let l = store.localizer
        content
            .windowDismissBehavior(store.busyEditing ? .disabled : .automatic)
            .dismissalConfirmationDialog(l.string(.resourceCloseTitle), shouldPresent: store.isDirty) {
                Button(l.string(.resourceDiscard), role: .destructive) { store.revert() }
                Button(l.string(.cancel), role: .cancel) {}
            } message: {
                Text(l.string(.resourceCloseHint))
            }
    }
}
