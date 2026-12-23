import AppKit
import PrivateSearchCore
import SwiftUI

@main
struct PrivateSearchApp: App {
    @State private var model = AppModel(arguments: CommandLine.arguments)

    var body: some Scene {
        Window("Private Search", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 720, minHeight: 440)
                .task {
                    await model.start()
                    await Snapshot.runIfAsked(model)
                }
        }
        .defaultSize(width: 960, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Folder…") { model.chooseFolder() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Update Index") { model.reindex() }.keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.isIndexing)
            }
            CommandMenu("Result") {
                Group {
                    Button("Open") { model.open() }.keyboardShortcut("o")
                    Button("Quick Look") { model.quickLook() }.keyboardShortcut("y")
                    Button("Show in Finder") { model.reveal() }.keyboardShortcut("r")
                }
                .disabled(model.selected == nil)
                Divider()
                Button("Find") { model.focusRequests += 1 }.keyboardShortcut("f")
            }
        }
    }

    init() {
        // A bare executable from `swift run` would otherwise start without a Dock icon or keyboard focus.
        NSApplication.shared.setActivationPolicy(.regular)
    }
}
