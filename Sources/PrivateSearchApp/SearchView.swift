import PrivateSearchCore
import SwiftUI

struct SearchView: View {
    @Bindable var model: AppModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search by words or meaning", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($searchFocused)
                    .onSubmit { model.open() }
                    // Arrows move through results without leaving the field.
                    .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
                    .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
                    .onKeyPress(.escape) { model.query = ""; return .handled }
                    .accessibilityLabel("Search documents")
                Picker("Ranking", selection: $model.mode) {
                    Text("Both").tag(SearchMode.combined)
                    Text("Words").tag(SearchMode.keyword)
                    Text("Meaning").tag(SearchMode.vector)
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            .padding(12)
            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { searchFocused = true }
        .onChange(of: model.focusRequests) { searchFocused = true }
    }

    @ViewBuilder private var content: some View {
        if model.folders.isEmpty {
            ContentUnavailableView {
                Label("Choose what to search", systemImage: "folder.badge.plus")
            } description: {
                Text("Pick folders of documents, screenshots or photos. They are read on this Mac and never uploaded.")
            } actions: {
                Button("Add Folder…") { model.chooseFolder() }.buttonStyle(.borderedProminent)
            }
        } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
            ContentUnavailableView("Type to search", systemImage: "magnifyingglass",
                                   description: Text("Words you remember, or a description of what it was about."))
        } else if !model.results.isEmpty {
            results
        } else if model.isSearching {
            ProgressView("Searching…")
        } else {
            ContentUnavailableView.search(text: model.query)
        }
    }

    private var results: some View {
        ScrollViewReader { scroll in
            List(model.results, selection: $model.selection) { result in
                ResultRow(result: result)
                    .contextMenu {
                        Button("Open") { model.selection = result.id; model.open() }
                        Button("Quick Look") { model.selection = result.id; model.quickLook() }
                        Button("Show in Finder") { model.selection = result.id; model.reveal() }
                    }
                    .accessibilityAction(named: "Quick Look") { model.selection = result.id; model.quickLook() }
                    .accessibilityAction(named: "Show in Finder") { model.selection = result.id; model.reveal() }
            }
            .onKeyPress(.space) { model.quickLook(); return .handled }
            .onKeyPress(.return) { model.open(); return .handled }
            .onChange(of: model.selection) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
    }
}
