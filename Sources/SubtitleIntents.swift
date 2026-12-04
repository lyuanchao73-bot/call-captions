import AppIntents
import Foundation

/// 供 iOS 快捷指令调用（不打开 App）：返回字幕小窗当前是否正在显示或已就绪待弹出。
/// App 进程未运行时，系统冷启动执行此 Intent，SubtitlePiP.shared 初始状态自然返回 false。
struct CheckSubtitlePiPIntent: AppIntent {
    static var title: LocalizedStringResource = "字幕小窗开着吗"
    static var description = IntentDescription("查看字幕悬浮小窗当前是否正在显示或准备弹出。")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = true

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let running = await MainActor.run {
            SubtitlePiP.shared.isRunning
        }
        return .result(value: running)
    }
}

struct SubAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckSubtitlePiPIntent(),
            phrases: [
                "\(.applicationName)小窗开着吗",
                "检查\(.applicationName)小窗状态",
            ],
            shortTitle: "字幕小窗开着吗",
            systemImageName: "captions.bubble"
        )
    }
}
