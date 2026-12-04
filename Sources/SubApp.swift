import SwiftUI

@main
struct SubApp: App {
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ContentView(pip: SubtitlePiP.shared)
                .onOpenURL { url in
                    SubtitlePiP.shared.handleOpenURL(url)
                }
                .onAppear {
                    SubtitlePiP.shared.refreshPreviewIfConnected()
                }
        }
        .onChange(of: phase) { _, now in
            if now == .active {
                SubtitlePiP.shared.refreshPreviewIfConnected()
                if SubtitlePiP.shared.hasPendingImmediateStart {
                    SubtitlePiP.shared.tryImmediateStartIfReady()
                }
            }
        }
    }
}
