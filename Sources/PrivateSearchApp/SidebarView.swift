import PrivateSearchCore
import SwiftUI

struct SidebarView: View {
    let model: AppModel

    var body: some View {
        List {
            Section("Folders") {
                ForEach(model.folders, id: \.self) { folder in
                    let name = (folder as NSString).lastPathComponent
                    let found = FileManager.default.fileExists(atPath: folder)
                    Label(found ? name : "\(name) (not available)",
                          systemImage: found ? "folder" : "questionmark.folder")
                        .help(folder)
                        .contextMenu { Button("Remove from Index") { model.remove(folder: folder) } }
                        .accessibilityLabel(found ? "Folder \(name)" : "Folder \(name), not available")
                        .accessibilityAction(named: "Remove from index") { model.remove(folder: folder) }
                }
                Button("Add Folder…", systemImage: "plus") { model.chooseFolder() }
                    .buttonStyle(.borderless)
            }
            if !model.problems.isEmpty {
                Section("Not indexed") {
                    ForEach(model.problems, id: \.path) { problem in
                        VStack(alignment: .leading) {
                            Text((problem.path as NSString).lastPathComponent)
                            Text(problem.note).font(.caption).foregroundStyle(.secondary)
                        }
                        .help(problem.path)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { status }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.isIndexing {
                if let progress = model.progress {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                        Text("Indexing \(progress.done) of \(progress.total)")
                    }
                } else {
                    ProgressView("Checking for changes…").controlSize(.small)
                }
                Button("Stop") { Task { await model.stopIndexing() } }
            } else {
                Text("\(model.counts.files) files, \(model.counts.passages) passages")
                if !model.folders.isEmpty { Button("Update Index") { model.reindex() } }
            }
            Label("Stays on this Mac", systemImage: "lock").foregroundStyle(.secondary)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
}
