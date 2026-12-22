# Toma 🍅

Toma 是一个 macOS、iPhone 和 iPad 共用的番茄钟，配有 Apple Watch 应用。用 SwiftUI、系统玻璃控件和 Swift Charts 实现，无第三方运行时依赖。

## 使用

1. 写下这次要做的事，点「开始专注」。每轮默认 25 分钟，开始前可调整到 1–180 分钟。
2. 「暂停」停在本轮。「休息」结算本轮，休息默认 5 分钟。同一个 Session 内，每累计 4 个完整番茄，下一次休息为 15 分钟。即使一轮从第 3 个番茄累计到第 5 个，也会提供长休息。
3. 到点仅提醒。专注超时继续累计有效时间。休息超时始终属于休息，手动点「继续 Session」才开始下一轮。
4. 「放弃本轮」清掉这一轮的有效时间，之前的番茄和当前 Session 仍保留。点「结束」把有有效专注时间的 Session 保存为一条记录。
5. 结束后，只有点按结束的设备和窗口显示反馈。Mac 的主窗口、菜单栏和时间轴共用一个反馈小窗。默认选中「一般」，直接关闭也会保留。点按其他番茄更改评价，再点已选中的番茄可清空评价。每个 Session 只有一份个人总结，重新编辑会自动保存修改。时间轴最多预览两行，点开记录可查看全文。可在设置里关闭「结束后显示反馈」，关闭后新记录不预填评价。
6. 「今日专注」和统计页按 Session 开始日期汇总，实时计入正在进行的 Session。每轮按开始时设定的时长计算完整番茄。例如设为 50 分钟，连续专注 110 分钟就获得 2 个番茄，余下 10 分钟计入有效专注时长，不带到下一轮。暂停和休息不计入专注。放弃本轮会扣回本轮全部专注时长和番茄。结束后时间轴新增一条记录，合计不重复增加。点进详情可补充、修改或清空反馈。
7. 在时间轴左滑一条记录（Mac 上右键点按），或打开详情点垃圾桶。确认后会删除整个已结束的 Session 和反馈，统计随之更新。删除无法撤销，不影响正在计时的 Session。
8. 在「设置 → 外观」选择浅色、深色或跟随系统。默认跟随系统，每台设备独立保存选择，切换时计时不受影响。

Mac 菜单栏空闲时显示番茄时钟。专注时，任务名和倒计时右侧的番茄随进度顺时针填满。暂停时番茄内显示双竖线，休息时咖啡杯的水位随进度上升。关闭主窗口后仍可从菜单栏暂停或继续、增减本轮 5 分钟、休息、放弃本轮、结束或重复上次专注。中途增减时间只调整本轮的倒计时和提醒，番茄仍按本轮开始时的时长计算。

iPhone 和 iPad 开始专注后可在锁屏查看实时活动，支持灵动岛的机型也会显示计时。首次出现系统询问时选择「允许」。实时活动独立于「到点提醒」，只显示状态、轮次、目标和计时，不显示任务名称。暂停冻结时间，放弃本轮后等待重新开始，结束 Session 时移除卡片。锁屏上的秒数刷新频率由系统决定。

## Apple Watch

手表与配对的 iPhone 共用一个 Session。在手表上输入专注名称即可开始，时长沿用手机设置。也可以接着手机上的专注计时，在手表上暂停、恢复、休息、进入下一轮，或确认结束。休息超时后，点「继续」才进入下一轮。手表结束后由 iPhone 保存记录，不弹出反馈窗口，可在手机时间轴补写总结。

手表通过 [WatchConnectivity](https://developer.apple.com/documentation/watchconnectivity/wcsession) 接收当前计时快照，用时间锚点在本地计算读数。只传当前任务的名称、计时状态与显示所需的设置，不发送历史记录或总结。断连后显示上一次同步的计时，重新连接并取得手机确认后再开放控制。手机会拒绝过期或重复的指令。

手表在前台到点时使用触觉提醒。后台沿用 iPhone 的[系统通知镜像](https://support.apple.com/zh-cn/108369)，不在两端各排一条通知。

手表源码在 `Watch/`，与手机共用 `WatchShared/WatchProtocol.swift` 和 `Toma/Core/Session.swift`。iOS 构建会嵌入 `TomaWatch`，标识为 `com.xiekw2010.toma.watchkitapp`。构建前在 Xcode 的 Components 中安装 watchOS 26 支持。配对联调时先用 `Toma` 运行 iPhone 应用，再用 `TomaWatch` 运行配对的手表应用。Mac 构建不嵌入手表应用。

## 开发

需要 Xcode 26 和 macOS 26、iOS 26 或 iPadOS 26。直接打开 `Toma.xcodeproj`，选择共享的 Toma Scheme。工程已提交，日常构建无需安装 XcodeGen。如修改 `project.yml`，在项目根目录运行 `xcodegen generate` 重新生成。

开发签名使用 Xcode 自动管理。应用标识为 `com.xiekw2010.toma`，私有容器为 `iCloud.com.xiekw2010.toma`。Debug 使用 Development 环境。不同团队需更换开发团队、应用标识和容器，并同步更新 entitlements 和 Cloud.swift。签名证书、密钥、描述文件和设备数据不属于仓库。

仅 iOS 和 iPadOS 嵌入 `com.xiekw2010.toma.LiveActivity` 扩展。`Shared/TimerAttributes.swift` 定义最小计时数据。主应用按状态变化更新活动，系统按截止时间绘制计时与进度。未使用推送，其他设备上的操作要等本机同步后才会反映在锁屏上。

## 本地记录与同步

- 所有窗口和菜单栏共用一个 Store。iPad 各窗口独立保留导航位置和未提交的名称，开始计时后各窗口都能控制同一个 Session。每次状态变化时，把计时锚点、片段、记录和偏好原子写入应用沙盒的 Application Support/Toma/sessions.plist。计时不依赖后台每秒执行。
- 在设置中管理本机的 iCloud 开关。开启时使用系统 iCloud 账户的 CloudKit 私有数据库，首次同步绑定当前账户。更换账户后暂停上传，避免向另一个账户写入原记录。界面状态和未提交的名称留在本机。
- 进入前台、状态改变时同步。前台计时时每 10 秒检查一次，空闲时每 30 秒一次。Mac 菜单栏运行期间也会检查。休眠、离线或服务受限会延迟接力，重新打开时核对状态。
- 同一时刻界面只保留一个 Session。多台离线设备同时开始时，合并后取最新启动的一个。已结束记录按 UUID 去重，已结束的 Session 不会被迟到的暂停操作重新打开。真正离线时无法强制其他设备立刻停止。
- 反馈跟随 Session 同步，评价与笔记分别合并。删除记录也会移除反馈，只保留该记录的 ID、版本信息和删除标记，避免其他设备的旧记录再次出现。离线删除会在恢复同步后传到其他设备。
- 本版兼容第 1、2 版存档，写入反馈后使用第 3 版。旧版 Toma 无法读取新版存档，多设备使用时请先更新各端。
- 读取旧记录时，按每轮最早保存的专注目标重算完整番茄，缺少轮次或目标的记录保留原计数。旧版若在首次暂停或结算前调整过目标，最初设定的时长可能无法还原。
- 云端采用单条 `TomaArchive` 私有记录，使用版本检查避免并发覆盖，较大数据使用 CKAsset。系统暂时拒绝请求时保留本机数据并退避重试。
- 开启「到点提醒」后，专注和休息各在到点时提醒一次。Mac 在前台和后台都请求系统横幅，并将提醒保留在通知中心。切换轮次只撤销还没发出的旧提醒。系统横幅权限关闭或安排通知失败时，打开的主窗口会显示应用内提示。iPhone 和 iPad 前台显示应用内提示，后台和锁屏由系统发送本地通知。
- 每台设备的「提示音」和「结束后显示反馈」独立设置，默认开启。专注到点用下行双音，短休息和长休息到点用上行双音。关闭提示音会保留文字提醒。
- Mac 由运行中的 Toma 直接播放 `focus.wav` 或 `rest.wav`。播放前会检查系统的通知和声音权限。关闭主窗口后菜单栏继续运行，按 ⌘Q 完全退出后只保留已安排的文字通知。应用内音频可能在系统专注模式下响起。
- iPhone 和 iPad 在前台收到有声通知时播放对应的提示音，播放器启动失败时交由系统播放。后台或锁屏时使用系统通知，配对手表后提醒可能送到手表。打开「到点提醒」和「提示音」时，在手机或平板上手动结束并成功保存也会播放专注提示音。静音模式下应用内声音静音。
- 各设备按最近同步的计时安排通知。手机或平板挂起时，其他设备暂停或结束计时，已安排的本机通知可能在下次同步前仍然触发。

## 自测

在 Xcode 使用 Product → Test。默认测试使用隔离文件和模拟服务，不写个人 iCloud 记录，也不请求通知权限。界面测试会在临近到点的专注和休息状态中启动，等待真实时间跨过目标，检查应用内提示和手动继续操作。

在配对模拟器中测试手表时，给 iPhone 的 Debug 构建传入启动参数 `-TomaUITest <新的 UUID> -TomaPairWatch`，即可用临时记录联调。附加 `-TomaDeadlineFixture focus` 或 `-TomaDeadlineFixture rest` 可从即将到点的专注或休息开始。手机端的 `WatchCommandsTests` 验证跨轮计时、重复操作、保存以及过期指令。

```sh
xcodebuild -project Toma.xcodeproj -scheme Toma -destination 'platform=macOS' test
xcodebuild -project Toma.xcodeproj -scheme Toma -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
xcodebuild -project Toma.xcodeproj -scheme Toma -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' test
```

真实 CloudKit 集成测试需要开发签名和已登录的 iCloud 账号。一项测试只检查默认私有区域的元数据，另一项用随机命名的独立测试记录验证开始、读取、结束和再次读取，随后清理该条测试记录。不会访问个人计时记录。

```sh
xcodebuild -project Toma.xcodeproj -scheme Toma -configuration Debug \
  -destination 'platform=macOS' 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG TOMA_CLOUD_TESTS' \
  test -only-testing:TomaTests/CloudIntegrationTests
```

发布前需另行验证真实设备间接力、后台通知、CloudKit 生产环境架构和发行签名。
