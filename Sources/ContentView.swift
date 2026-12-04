import SwiftUI

struct ContentView: View {
    @ObservedObject var pip: SubtitlePiP

    @State private var hostInput: String = ""
    @State private var keyInput: String = ""
    @State private var connectError: String?

    private let bgColor = Color(red: 14.0 / 255.0, green: 17.0 / 255.0, blue: 23.0 / 255.0)
    private let cardColor = Color(red: 22.0 / 255.0, green: 26.0 / 255.0, blue: 35.0 / 255.0)
    private let accentColor = Color(red: 56.0 / 255.0, green: 163.0 / 255.0, blue: 173.0 / 255.0)

    private static let sampleLines: [SubtitleLine] = [
        SubtitleLine(id: "sample-1", role: "her", name: "我", display: "声音听得清楚吗？", at: 1),
        SubtitleLine(id: "sample-2", role: "him", name: "对方", display: "很清楚，调整字号、颜色和形状会立即在这里预览。", at: 2),
    ]

    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()

            // 隐藏在视图树里的画中画承载层（非零尺寸 + alpha > 0，保证切走自动弹小窗）
            PiPHostRepresentable(
                shape: pip.displayShape,
                backgroundColor: pip.appearance.effectiveBgUIColor
            )
            .frame(width: pip.displayShape.hostSize.width, height: pip.displayShape.hostSize.height)
            .opacity(0.01)
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 18) {
                        header

                        if !pip.isConnected {
                            connectionCard
                        } else {
                            if let notice = pip.connectionNotice {
                                Text(notice)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0))
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 14)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }
                            actionButton
                        }

                        previewCard
                        appearanceCard
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 16)
                }

                footer
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            Text("字幕")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
            Spacer()
            if pip.isConnected {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0))
                            .frame(width: 8, height: 8)
                        Text(pip.connectedHostDisplay.isEmpty ? "已连接" : "已连接（\(pip.connectedHostDisplay)）")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Button("断开") {
                        connectError = nil
                        pip.disconnect()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.white.opacity(0.3))
                        .frame(width: 8, height: 8)
                    Text("未连接")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
            }
        }
    }

    // MARK: - 未连接时的手动连接区

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("连接服务器")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)

            Text("填写服务器地址和钥匙，或通过连接链接配置。")
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.6))

            VStack(spacing: 10) {
                TextField("服务器地址（如 https://example.com）", text: $hostInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(12)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)

                SecureField("钥匙", text: $keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
            }

            if let err = connectError {
                Text(err)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(red: 252.0 / 255.0, green: 165.0 / 255.0, blue: 165.0 / 255.0))
            }

            Button {
                let err = pip.connectManually(host: hostInput, key: keyInput)
                connectError = err
                if err == nil {
                    hostInput = ""
                    keyInput = ""
                }
            } label: {
                Text("连接")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 悬浮控制按钮

    private var actionButton: some View {
        let running = pip.isPiPActive || pip.armed
        return VStack(spacing: 8) {
            Button {
                if running {
                    pip.stop()
                } else {
                    pip.startFromButton()
                }
            } label: {
                Text(running ? "关闭悬浮字幕" : "开始悬浮字幕")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(running ? Color.white.opacity(0.16) : accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)

            if running {
                Text(pip.isPiPActive ? "悬浮小窗运行中" : "已准备好，切走就会自动浮出小窗")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
    }

    // MARK: - 字幕与外观实时预览

    private var previewCard: some View {
        let appearance = pip.appearance
        let partnerName = pip.partner ?? ""
        let isShowingLive = pip.isConnected && pip.callActive && !pip.lines.isEmpty
        let displayLines = isShowingLive ? pip.lines : Self.sampleLines
        let previewFontSize = max(11, CGFloat(appearance.fontSize) * 0.56)

        let titleText: String = {
            if !pip.isConnected { return "样式预览" }
            if pip.callActive {
                return partnerName.isEmpty ? "通话中" : "\(partnerName) · 通话中"
            }
            return "样式预览 · 未在通话"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(titleText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(pip.callActive
                        ? Color(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0)
                        : Color.white.opacity(0.55))
                Spacer()
                Text("\(appearance.shape.label) · \(appearance.shape.frameWidth)×\(appearance.shape.frameHeight)")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .monospacedDigit()
            }

            HStack {
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 8) {
                    Spacer(minLength: 0)
                    ForEach(displayLines.suffix(3)) { line in
                        previewLineText(line: line, fontSize: previewFontSize, appearance: appearance)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 0)

                    Rectangle()
                        .fill(Color(uiColor: appearance.dividerUIColor))
                        .frame(height: 1)

                    HStack {
                        let leftLabel = pip.callActive
                            ? (partnerName.isEmpty ? "● 通话中" : "● \(partnerName)")
                            : "○ 预览"
                        Text(leftLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(uiColor: pip.callActive
                                ? appearance.activeBadgeUIColor
                                : appearance.chromeUIColor(alpha: 0.55)))
                            .lineLimit(1)
                        Spacer()
                        Text(pip.clockFormatter.string(from: pip.lastUpdatedAt ?? Date()))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(Color(uiColor: appearance.chromeUIColor(alpha: 0.62)))
                    }
                }
                .padding(14)
                .frame(maxWidth: appearance.shape == .wide ? .infinity : 260)
                .aspectRatio(appearance.shape.aspectRatio, contentMode: .fit)
                .frame(maxHeight: 260)
                .background(appearance.effectiveBgSwiftUIColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func previewLineText(line: SubtitleLine, fontSize: CGFloat, appearance: SubtitleAppearance) -> Text {
        if let name = line.name, !name.isEmpty {
            return Text("\(name)：")
                .font(.system(size: fontSize, weight: .bold))
                .foregroundColor(appearance.textColor.speakerSwiftUIColor(role: line.role))
            + Text(line.display)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundColor(appearance.textColor.swiftUIColor)
        }
        return Text(line.display)
            .font(.system(size: fontSize, weight: .medium))
            .foregroundColor(appearance.textColor.swiftUIColor)
    }

    // MARK: - 外观设置区

    private var appearanceCard: some View {
        let appearance = pip.appearance
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("外观设置")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                if appearance != .default {
                    Button("恢复默认") {
                        pip.resetAppearance()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(accentColor)
                    .buttonStyle(.plain)
                }
            }

            // 1. 字体大小
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("字体大小")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.85))
                    Spacer()
                    Text("\(Int(appearance.fontSize.rounded()))")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                Slider(
                    value: Binding(
                        get: { pip.appearance.fontSize },
                        set: { val in pip.updateAppearance { $0.fontSize = val.rounded() } }
                    ),
                    in: SubtitleAppearance.minFontSize...SubtitleAppearance.maxFontSize,
                    step: 1
                )
                .tint(accentColor)
            }

            // 2. 字体颜色
            VStack(alignment: .leading, spacing: 8) {
                Text("字体颜色")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                HStack(spacing: 10) {
                    ForEach(SubtitleTextColor.allCases) { option in
                        let selected = appearance.textColor == option
                        Button {
                            pip.updateAppearance { $0.textColor = option }
                        } label: {
                            VStack(spacing: 5) {
                                Circle()
                                    .fill(option.swiftUIColor)
                                    .frame(width: 28, height: 28)
                                    .overlay(
                                        Circle()
                                            .stroke(selected ? accentColor : Color.white.opacity(0.28), lineWidth: selected ? 2.5 : 1)
                                    )
                                Text(option.label)
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .white : Color.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 3. 背景颜色
            VStack(alignment: .leading, spacing: 8) {
                Text("背景颜色")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                HStack(spacing: 10) {
                    ForEach(SubtitleBgColor.allCases) { option in
                        let selected = appearance.bgColor == option
                        Button {
                            pip.updateAppearance { $0.bgColor = option }
                        } label: {
                            VStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(option.swatchColor)
                                    .frame(height: 28)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(selected ? accentColor : Color.white.opacity(0.28), lineWidth: selected ? 2.5 : 1)
                                    )
                                Text(option.label)
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .white : Color.white.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 4. 背景透明度
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("背景透明度")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.85))
                    Spacer()
                    Text("\(Int((appearance.bgOpacity * 100).rounded()))%")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.65))
                }
                Slider(
                    value: Binding(
                        get: { pip.appearance.bgOpacity },
                        set: { val in pip.updateAppearance { $0.bgOpacity = (val * 20).rounded() / 20 } }
                    ),
                    in: SubtitleAppearance.minBgOpacity...SubtitleAppearance.maxBgOpacity,
                    step: 0.05
                )
                .tint(accentColor)
            }

            // 5. 小窗形状
            VStack(alignment: .leading, spacing: 8) {
                Text("小窗形状")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                HStack(spacing: 10) {
                    ForEach(SubtitleShape.allCases) { option in
                        let selected = appearance.shape == option
                        Button {
                            pip.updateAppearance { $0.shape = option }
                        } label: {
                            Text(option.label)
                                .font(.system(size: 14, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? .white : Color.white.opacity(0.7))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? accentColor : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                if pip.shapeChangePending {
                    Text("小窗运行中，新形状将在下次打开小窗时生效")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(red: 253.0 / 255.0, green: 224.0 / 255.0, blue: 71.0 / 255.0))
                }
            }
        }
        .padding(18)
        .background(cardColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack {
            Text(pip.statusText)
                .lineLimit(1)
            Spacer()
            if let at = pip.lastUpdatedAt {
                Text("最后更新 \(pip.clockFormatter.string(from: at))")
                    .monospacedDigit()
            } else {
                Text("未更新")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.white.opacity(0.5))
    }
}
