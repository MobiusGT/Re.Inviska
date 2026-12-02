import ReInviskaCore
import SwiftUI

struct ReInviskaCommands: Commands {
    let model: AppViewModel
    let hasFiles: Bool
    let canBeginExtraction: Bool
    let isExtracting: Bool
    let isShowingLog: Bool
    let openAboutWindow: () -> Void

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Re:Inviska") {
                openAboutWindow()
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("Add Files…") {
                model.presentAddFilesPanel()
            }
            .keyboardShortcut("o", modifiers: [.command])

            Button("Add Directory…") {
                model.presentAddDirectoryPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .option])

            Button("Clear List") {
                model.clearList()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(!hasFiles || isExtracting)

            Divider()

            Button("Set Output Directory…") {
                model.presentOutputDirectoryPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Button("Begin Extract") {
                model.beginExtraction()
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .disabled(!canBeginExtraction)
        }

        CommandGroup(after: .toolbar) {
            Button("Expand All") {
                model.expandAll()
            }
            .disabled(!hasFiles)

            Button("Collapse All") {
                model.collapseAll()
            }
            .disabled(!hasFiles)

            Divider()

            Button(isShowingLog ? "Hide Extraction Log & mkvmerge Output" : "Show Extraction Log & mkvmerge Output") {
                model.isShowingLogSheet.toggle()
            }
            .keyboardShortcut("l", modifiers: [.command])
        }
    }
}
