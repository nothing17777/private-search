import PrivateSearchCore
import QuickLook
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        if let problem = model.startupError {
            ContentUnavailableView("Private Search cannot start", systemImage: "exclamationmark.triangle",
                                   description: Text(problem))
        } else {
            NavigationSplitView {
                SidebarView(model: model).navigationSplitViewColumnWidth(min: 200, ideal: 240)
            } detail: {
                SearchView(model: model)
            }
            .quickLookPreview($model.previewURL)
        }
    }
}
