#if canImport(SwiftUI)
import SwiftUI

extension View {
    /// Records the screen each time this view appears.
    public func monoidScreen(_ name: String) -> some View {
        onAppear { Monoid.screen(name) }
    }
}
#endif
