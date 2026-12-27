import SwiftUI

/// macOS captions and subheadlines are normally 10 and 11 pt. Keep a
/// readable floor there, and retain Apple's Dynamic Type styles on mobile.
struct TomaTypography {
    #if os(macOS)
    static let sizes = 14...18
    static let preferenceKey = "minimumTextSize"
    let minimum: CGFloat

    init(_ size: Int = sizes.lowerBound) {
        minimum = CGFloat(Self.sizes.contains(size) ? size : Self.sizes.lowerBound)
    }

    var caption: Font { .system(size: minimum) }
    var subheadline: Font { caption }
    var row: Font { body }
    var callout: Font { body }
    var body: Font { .system(size: minimum + 2) }
    var headline: Font { body.weight(.semibold) }
    var title3: Font { .system(size: minimum + 4) }
    var title2: Font { .system(size: minimum + 6) }
    var largeTitle: Font { .system(size: minimum + 12) }
    var secondary: Color { .primary.opacity(0.72) }
    #else
    let caption = Font.caption
    let subheadline = Font.subheadline
    let row = Font.subheadline
    let callout = Font.callout
    let body = Font.body
    let headline = Font.headline
    let title3 = Font.title3
    let title2 = Font.title2
    let largeTitle = Font.largeTitle
    let secondary = Color.secondary
    let minimum: CGFloat = 0
    #endif
}

extension EnvironmentValues {
    @Entry var tomaType = TomaTypography()
}

#if os(macOS)
struct MacTextSizing: ViewModifier {
    @AppStorage(TomaTypography.preferenceKey) private var size = TomaTypography.sizes.lowerBound

    func body(content: Content) -> some View {
        let type = TomaTypography(size)
        content.environment(\.tomaType, type).font(type.body)
    }
}
#endif

private struct CloudSettings: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @Binding var model: Model
    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.cloud) {
                    Label(tr("同步到 iCloud", "Sync with iCloud"), systemImage: "icloud.fill")
                }
            } footer: {
                Text(tr("使用个人 iCloud，在 Mac、iPhone 和 iPad 上接着做同一件事。", "Use your personal iCloud account to continue a session on Mac, iPhone or iPad."))
                    .font(type.subheadline)
            }
            Section {
                Label(model.syncTitle, systemImage: model.syncIcon)
                    .contentTransition(motion.reduced ? .identity : .opacity)
                    .animation(motion.quick, value: model.syncState)
            } header: {
                Text(tr("当前状态", "Status"))
            } footer: {
                Text(model.syncDetail).font(type.subheadline)
            }
            Section(tr("同步内容", "What syncs")) {
                Label(tr("当前事项", "Current session"), systemImage: "timer")
                Label(tr("专注记录与回顾", "Focus history and reflections"), systemImage: "calendar")
                Label(tr("计时设置", "Timer settings"), systemImage: "slider.horizontal.3")
            }
        }
        .formStyle(.grouped).navigationTitle(tr("iCloud 同步", "iCloud Sync"))
    }
}

struct Preferences: View {
    @EnvironmentObject private var store: Store
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    #if os(macOS)
    @AppStorage(TomaTypography.preferenceKey) private var textSize = TomaTypography.sizes.lowerBound
    #endif
    @Binding var model: Model
    var body: some View {
        Form {
            Section {
                Button {
                    model.showCloud = true
                } label: {
                    LabeledContent {
                        HStack {
                            Text(model.syncTitle).foregroundStyle(type.secondary)
                            Image(systemName: "chevron.right").imageScale(.small)
                        }
                    } label: {
                        Label(tr("iCloud 同步", "iCloud Sync"), systemImage: model.syncIcon)
                    }
                    .contentTransition(motion.reduced ? .identity : .opacity)
                    .animation(motion.quick, value: model.syncState)
                    .contentShape(.rect)
                }.buttonStyle(.plain)
            }
            Section {
                Picker(selection: Binding(get: { AppLanguage.preference }, set: { store.setLanguage($0) })) {
                    ForEach(AppLanguage.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                } label: {
                    Label(tr("语言", "Language"), systemImage: "globe")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("languagePreference")
            }
            Section(tr("外观", "Appearance")) {
                Picker(tr("外观", "Appearance"), selection: $model.appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .accessibilityIdentifier("appearancePreference")
                #if os(macOS)
                Picker(selection: $textSize) {
                    ForEach(TomaTypography.sizes, id: \.self) { size in
                        Text(verbatim: size == TomaTypography.sizes.lowerBound
                             ? tr("\(size) pt（默认）", "\(size) pt (Default)") : "\(size) pt")
                            .tag(size)
                    }
                } label: {
                    Label(tr("最小字号", "Minimum text size"), systemImage: "textformat.size")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("minimumTextSize")
                #endif
            }
            Section {
                Stepper(
                    value: Binding(
                        get: { model.minutes },
                        set: { value in
                            if model.live.idle {
                                model.adjust(value - model.minutes)
                            } else {
                                model.minutes = value
                            }
                        }), in: 1...180
                ) {
                    HStack {
                        Text(tr("新事项默认时长", "Default for new sessions"))
                        Spacer()
                        Text(tr("\(model.minutes) 分钟", "\(model.minutes) min")).monospacedDigit().foregroundStyle(type.secondary)
                            .contentTransition(motion.reduced ? .identity : .numericText(value: Double(model.minutes)))
                            .animation(motion.quick, value: model.minutes)
                    }
                }
                .accessibilityIdentifier("minutesPreference")
                LabeledContent(tr("短休息", "Short break"), value: tr("5 分钟", "5 min"))
                LabeledContent(tr("长休息", "Long break"), value: tr("15 分钟", "15 min"))
                LabeledContent(tr("长休息间隔", "Long break after"), value: tr("每 4 个完整番茄", "4 Pomodoros"))
            } header: {
                Text(tr("专注与休息", "Focus and breaks"))
            } footer: {
                Text(tr("每个事项的专注时长就是 1 个番茄。已有事项可在「…」里单独修改。计时中加减时间只调整本轮提醒。",
                        "Each session’s focus duration is one Pomodoro. Use its … menu to change it. Adding or subtracting time only moves the current round’s alert."))
                    .font(type.subheadline)
            }
            Section {
                Toggle(isOn: $model.remind) { Label(tr("到点提醒", "Timer alerts"), systemImage: "bell.fill") }
            } header: {
                Text(tr("提醒", "Reminders"))
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    if let note = model.notificationNote {
                        Text(note).foregroundStyle(.primary)
                            .transition(motion.reveal)
                    }
                    Text(tr("专注和休息到点后继续计时。休息时，点「继续专注」才会开始下一轮。", "The timer keeps running after an alert. Tap Resume Focus to start the next round after a break."))
                }
                .font(type.subheadline)
                .animation(motion.quick, value: model.notificationNote)
            }
            Section {
                Toggle(isOn: $model.soundEnabled) { Label(tr("提示音", "Chimes"), systemImage: "speaker.wave.2.fill") }
                    .disabled(!model.remind)
                    .accessibilityIdentifier("soundEnabled")
                Toggle(isOn: $model.showFeedback) {
                    Label(tr("结束后显示回顾", "Reflect after focus"), systemImage: "text.bubble")
                }
                .accessibilityIdentifier("showFeedback")
            } header: {
                Text(tr("仅在此设备", "On this device"))
            } footer: {
                Text(tr("关闭回顾窗口后，仍可在时间轴中补写总结。", "You can always add a reflection later in Timeline."))
                    .font(type.subheadline)
            }
            Section {
                Link(destination: URL(string: "https://toma.veilbrowsers.com/")!) {
                    Label(tr("使用帮助", "Help"), systemImage: "questionmark.circle")
                }
                Link(destination: URL(string: "https://toma.veilbrowsers.com/privacy")!) {
                    Label(tr("隐私政策", "Privacy Policy"), systemImage: "hand.raised")
                }
            }
            #if os(macOS) && TOMA_DIRECT
            SoftwareUpdateSettings()
            #endif
        }
        .formStyle(.grouped)
        .navigationTitle(tr("设置", "Settings"))
        .navigationDestination(isPresented: $model.showCloud) { CloudSettings(model: $model) }
    }
}

#if os(macOS) && TOMA_DIRECT
struct CheckForUpdatesButton: View {
    @ObservedObject private var updates = DirectUpdates.shared

    var body: some View {
        Button(tr("检查更新…", "Check for Updates…"), systemImage: "arrow.triangle.2.circlepath") {
            updates.checkForUpdates()
        }
        .disabled(!updates.canCheckForUpdates)
        .accessibilityIdentifier("checkForUpdates")
    }
}

private struct SoftwareUpdateSettings: View {
    @Environment(\.tomaType) private var type
    @Environment(\.tomaMotion) private var motion
    @ObservedObject private var updates = DirectUpdates.shared

    private var version: String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return tr("\(version)（\(build)）", "\(version) (\(build))")
    }

    private var lastCheck: String {
        guard let date = updates.lastUpdateCheckDate else { return tr("尚未检查", "Never") }
        return date.formatted(.dateTime.year().month().day().hour().minute().locale(AppLanguage.current.locale))
    }

    var body: some View {
        Section {
            LabeledContent(tr("当前版本", "Current version"), value: version)
                .accessibilityIdentifier("currentVersion")
            Toggle(tr("自动检查更新", "Automatically check for updates"),
                   isOn: $updates.automaticallyChecksForUpdates)
                .accessibilityIdentifier("automaticUpdateChecks")
            Toggle(tr("自动下载并安装更新", "Automatically download and install updates"),
                   isOn: $updates.automaticallyDownloadsUpdates)
                .disabled(!updates.automaticallyChecksForUpdates)
                .accessibilityIdentifier("automaticUpdateDownloads")
            LabeledContent(tr("上次检查", "Last checked"), value: lastCheck)
                .accessibilityIdentifier("lastUpdateCheck")
            HStack {
                if updates.updateReady {
                    Label(tr("更新已就绪", "Update ready"), systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("updateReady")
                        .transition(motion.reveal)
                }
                Spacer()
                CheckForUpdatesButton().labelStyle(.titleOnly)
            }
            .animation(motion.quick, value: updates.updateReady)
        } header: {
            Text(tr("软件更新", "Software Update"))
        } footer: {
            if updates.automaticallyChecksForUpdates && updates.automaticallyDownloadsUpdates {
                Text(tr("每天检查一次。下载完成后，退出 Toma 时安装。关闭窗口不会退出应用。",
                        "Checks daily and installs downloaded updates when you quit Toma. Closing the window keeps Toma running."))
                    .font(type.subheadline)
            }
        }
    }
}
#endif
