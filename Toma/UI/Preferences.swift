import SwiftUI

private struct CloudSettings: View {
    @Binding var model: Model
    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.cloud) {
                    Label(tr("同步到 iCloud", "Sync with iCloud"), systemImage: "icloud.fill")
                }
            } footer: {
                Text(tr("使用个人 iCloud，在 Mac、iPhone 和 iPad 上接着做同一件事。", "Use your personal iCloud account to continue a session on Mac, iPhone or iPad."))
            }
            Section {
                Label(model.syncTitle, systemImage: model.syncIcon)
            } header: {
                Text(tr("当前状态", "Status"))
            } footer: {
                Text(model.syncDetail)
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
    @Binding var model: Model
    var body: some View {
        Form {
            Section {
                Button {
                    model.showCloud = true
                } label: {
                    LabeledContent {
                        HStack {
                            Text(model.syncTitle).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").imageScale(.small)
                        }
                    } label: {
                        Label(tr("iCloud 同步", "iCloud Sync"), systemImage: model.syncIcon)
                    }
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
                        Text(tr("专注时长", "Focus duration"))
                        Spacer()
                        Text(tr("\(model.minutes) 分钟", "\(model.minutes) min")).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("minutesPreference")
                LabeledContent(tr("短休息", "Short break"), value: tr("5 分钟", "5 min"))
                LabeledContent(tr("长休息", "Long break"), value: tr("15 分钟", "15 min"))
                LabeledContent(tr("长休息间隔", "Long break after"), value: tr("每 4 个完整番茄", "4 Pomodoros"))
            } header: {
                Text(tr("专注与休息", "Focus and breaks"))
            } footer: {
                Text(tr("每轮按开始时设定的时长计算番茄。中途加减时间只调整提醒。", "Each Pomodoro uses the duration set at the start of its round. Adjusting a running timer only moves the alert."))
            }
            Section {
                Toggle(isOn: $model.remind) { Label(tr("到点提醒", "Timer alerts"), systemImage: "bell.fill") }
            } header: {
                Text(tr("提醒", "Reminders"))
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    if let note = model.notificationNote {
                        Text(note).foregroundStyle(.primary)
                    }
                    Text(tr("专注和休息到点后继续计时。休息时，点「继续专注」才会开始下一轮。", "The timer keeps running after an alert. Tap Resume Focus to start the next round after a break."))
                }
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
            }
            Section {
                Link(destination: URL(string: "https://toma.veilbrowsers.com/")!) {
                    Label(tr("使用帮助", "Help"), systemImage: "questionmark.circle")
                }
                Link(destination: URL(string: "https://toma.veilbrowsers.com/privacy")!) {
                    Label(tr("隐私政策", "Privacy Policy"), systemImage: "hand.raised")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(tr("设置", "Settings"))
        .navigationDestination(isPresented: $model.showCloud) { CloudSettings(model: $model) }
    }
}
