import Kit
import Library
import SwiftUI
import Testing

/// Stands for any feature's file. It compiles only while Kit's names differ from SwiftUI's.
private struct SampleView: View {
    @Binding var words: String
    let tab: WorkspaceTab
    let keys: KeyBinding

    var body: some View { TextField(tab.view, text: $words) }
}

@MainActor @Test func kitAndSwiftUICanBeUsedInOneFile() {
    let view = WorkspaceView(id: "sample") { tab, _ in
        let keys = KeyBinding(mode: .any, keys: [Key("x")], command: "sample")
        return NSHostingController(rootView: SampleView(words: .constant(""), tab: tab, keys: keys))
    }
    let work = Workspace(store: LibraryStore(root: URL(filePath: "/nowhere")))
    #expect(view.make(WorkspaceTab(view: view.id), work) is NSHostingController<SampleView>)
}
