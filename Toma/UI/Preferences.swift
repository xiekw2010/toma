import SwiftUI

private struct CloudSettings: View {
    @Binding var model: Model
    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.cloud) {
                    Label("同步到 iCloud", systemImage: "icloud.fill")
                }
            } footer: {
                Text("使用个人 iCloud，在 Mac、iPhone 和 iPad 上接续同一个 Session。")
            }
            Section {
                Label(model.syncTitle, systemImage: model.syncIcon)
            } header: {
                Text("当前状态")
            } footer: {
                Text(model.syncDetail)
            }
            Section("同步内容") {
                Label("当前 Session", systemImage: "timer")
                Label("专注记录与反馈", systemImage: "calendar")
                Label("计时设置", systemImage: "slider.horizontal.3")
            }
        }
        .formStyle(.grouped).navigationTitle("iCloud 同步")
    }
}

struct Preferences: View {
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
                        Label("iCloud 同步", systemImage: model.syncIcon)
                    }
                    .contentShape(.rect)
                }.buttonStyle(.plain)
            }
            Section("外观") {
                Picker("外观", selection: $model.appearance) {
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
                        Text("专注时长")
                        Spacer()
                        Text("\(model.minutes) 分钟").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("minutesPreference")
                LabeledContent("短休息", value: "5 分钟")
                LabeledContent("长休息", value: "15 分钟")
                LabeledContent("长休息间隔", value: "每 4 个完整番茄")
            } header: {
                Text("专注与休息")
            } footer: {
                Text("新时长从下一轮生效。每轮按开始时设定的时长计算番茄，中途加减时间只调整提醒。")
            }
            Section {
                Toggle(isOn: $model.remind) { Label("到点提醒", systemImage: "bell.fill") }
            } header: {
                Text("提醒")
            } footer: {
                VStack(alignment: .leading, spacing: 5) {
                    if let note = model.notificationNote {
                        Text(note).foregroundStyle(.primary)
                    }
                    Text("专注和休息到点后继续计时。休息时，点「继续 Session」才会开始下一轮。")
                }
            }
            Section {
                Toggle(isOn: $model.soundEnabled) { Label("提示音", systemImage: "speaker.wave.2.fill") }
                    .disabled(!model.remind)
                    .accessibilityIdentifier("soundEnabled")
                Toggle(isOn: $model.showFeedback) {
                    Label("结束后显示反馈", systemImage: "text.bubble")
                }
                .accessibilityIdentifier("showFeedback")
            } header: {
                Text("仅在此设备")
            } footer: {
                Text("关闭反馈窗口后，仍可在时间轴中补充反馈。")
            }
            Section {
                Link(destination: URL(string: "https://toma.veilbrowsers.com/")!) {
                    Label("使用帮助", systemImage: "questionmark.circle")
                }
                Link(destination: URL(string: "https://toma.veilbrowsers.com/privacy")!) {
                    Label("隐私政策", systemImage: "hand.raised")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("设置")
        .navigationDestination(isPresented: $model.showCloud) { CloudSettings(model: $model) }
    }
}
