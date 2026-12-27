### 8.4.0 (27-12-2026)
**Features**:
- (Pro) 骑行你自己的地形：将 BikeControl 设为训练应用后，可在骑行标签页设置 -10 到 +20 % 的坡度以及顶风或顺风。
- (Pro) “像我的自行车”档位：可设置车轮周长、最多三片牙盘以及最多 99 齿，也支持小数。
- (Base) Garmin Tacx Alpine（测试版）：用它转向，并让它跟随训练应用的坡度。
- (Base) Wattbike Atom（测试版）：将 Atom 的变速拨杆用作控制器。
- (Base) 现已支持 Panoroad。Zwift 拨片或手柄摇杆可以向左和向右看，设为刹车的拨片或扳机按得越深刹得越重。
- (Pro) 档位悬浮窗现已支持 Linux。
- (Base) BikeControl 现已提供捷克语版本。

**Improvements**:
- (Base) KICKR CLIMB 单独连接到 BikeControl 时会跟随坡度。
- (Pro) 悬浮窗重新显示档位编号。牙盘 × 飞轮（例如 50×17）可在悬浮窗设置中开启。
- (Base) 仅用右侧 Zwift Click V2 即可浏览 MyWhoosh 的菜单。
- (Base) 在电脑上，MyWhoosh 的屏幕按钮不再漏掉点击。控制器还可以关闭奖励页面，并更改功率或心率目标。

**Fixes**:
- (Pro) 骑行中停止发送数据但未断开连接的骑行台，现在会自动重新连接。
- (Pro) 在 iOS 26 及更高版本上，Apple Watch 心率再次能传到 BikeControl。
- (Base) SRAM AXS：同时按下两个拨杆可可靠地切换前拨。
- (Base) Zwift Click V2：MyWhoosh 不再每分钟丢失骑行台，ROUVY 连接 Click 更可靠，左侧 Click 从已忽略设备中移除后会重新连接。
- (Base) Elite Rizer、Sterzo 和 Tacx Alpine 在车把回正后立即停止转向。
- (Base) iOS：媒体遥控器的音量键恢复正常。
- (Base) 单位跟随 iPhone、iPad、Mac 和 Windows 上设置的度量系统，而不是设备语言所属的国家。
- (Base) 在 Android 和电脑上，“重启以更新”会重新打开 BikeControl，而不只是关闭它。

### 8.3.0 (20-12-2026)
**Features**:
- (Base) 在电脑上，可用控制器按下 MyWhoosh 屏幕上的按钮：在路口选择方向、调整训练强度、开关 ERG、掉头、跳过、暂停以及浏览菜单。
- (Base) 在 Android 11 及以上设备上，两个应用在同一台设备上运行时，也可以按下 MyWhoosh 的按钮。
- (Base) 在电脑上，新的按键操作“切换应用”可从训练应用切换到上一个应用（例如 YouTube），再按一次返回。在那里，控制器会发送方向键和回车键，换挡仍作用于骑行。
- (Pro) 调整悬浮窗大小：在设置中使用滑块，在电脑上拖动边角，或在 Android 上双指缩放。
- (Base) 为控制器自定义名称。两个右侧 Zwift Click V2 可以分别设置。
- (Pro) 功率计、心率带或踏频传感器电量低时，BikeControl 会提醒你。
- (Pro) 在支持的骑行台上，通过 BikeControl 的骑行台桥接在 Tacx Training 中感受路面。
- (Base) HEADWIND 按键步长可选 5%、10% 或 25%。
- (Base) 在 Android 上用控制器发送 MyWhoosh 表情动作。

**Improvements**:
- (Pro) 使用“像我的车”挡位时，悬浮窗按车上的方式显示挡位，例如 50×17。
- (Base) 距离、速度和重量跟随设备的地区设置。美国设备显示英里。
- (Pro) Elite 骑行台现在使用你为骑行台设置的链条位置，虚拟挡位不再过轻或过重。

**Fixes**:
- (Base) Zwift Click V2 短暂断开时，Zwift 保持连接。
- (Pro) 其他应用（例如 Zwift）使用骑行台并关闭后，虚拟变速继续工作。
- (Pro) ROUVY 从固定目标功率回到道路坡度后，虚拟变速恢复工作。
- (Base) 在 Android 上，“关闭”会完全结束应用，下次打开时控制器会重新连接。

### 8.2.0 (13-12-2026)
**Features**:
- (Base) 在 3D 视图中查看控制器。轻点按键即可查看或更改单击、双击或长按对应的操作。使用 Pro 可为同一按键的三种按压方式分别分配不同操作。
- (Base) 按左右侧筛选，或查找未分配的按键。轻点加号即可分配操作。
- (Base) 使用 Zwift Ride 时，轻点左侧或右侧手变头即可查看拨片和换挡按键。
- (Base) 每个按键的不同按压方式均可单独设置每次切换 1 至 4 个挡位。
- (Pro) 在 ERG 模式下，每次按下的换挡数决定功率调整的步数。
- (Pro) 使用 Tacx NEO 骑行台时，可在 Zwift 和 TrainingPeaks Virtual 中感受路面变化。
- (Pro) 同时记录两个来源的功率、心率或踏频，其中一个可以是骑行台。骑行后可通过图表或 FIT 文件对比数据。将第二个来源设为主来源即可互换两者。

**Improvements**:
- (Base) 在“骑行”标签页中，将鼠标悬停在列表中的按键上即可放大查看。较宽的卡片会按左右侧分组显示按键。
- (Base) 控制器设置现已移至按键列表下方。
- (Base) Zwift Ride 和 Play 会在换挡或达到挡位极限时振动。即使之前连接过的骑行台已关机，也可分配其操作。

**Fixes**:
- (Base) 恢复默认设置时会先请求确认，然后重置当前按键映射。
- (Base) Zwift Click V2 和 Ride V2 与 ROUVY 的重新连接更稳定。左侧 Click 仅用本地连接即可工作。即使 Zwift 较晚连接，也能解锁 Click。
- (Pro) 使用手机热点或从 Wi-Fi 切换到仅支持蓝牙的应用时，更容易发现骑行台。
- (Base) 启动时没有网络，恢复网络后 ROUVY 也能连接。
- (Pro) Zwift 能收到独立功率计的数据。BikeControl 可识别 Magene P515，且仅在有心率来源时提供心率服务。
- (Base) 换挡时 KICKR CLIMB 会保持路面坡度。心率带直接与风扇配对时，HEADWIND 心率按键也能使用。
- (Pro) 重启后 TrainingPeaks Virtual 会显示正确挡位。骑行台重新连接后，挡位浮窗会继续更新。
- (Base) 重启后媒体键的操作仍然有效。
- (Base) 在 Android 上设置 SRAM 时，如果蓝牙繁忙，应用会自动重试。
- (Pro) 不再需要心率时，Apple 健康会在后台暂停。
- (Pro) 小卡片上的区间标签不再遮挡读数。

### 8.1.0 (06-12-2026)
**Features**:
- (Pro) ERG 按 FTP 百分比：在虚拟换挡 › ERG 中，可按 FTP 百分比而非瓦数设定和调整 ERG 目标，每次按 1、2、5 或 10 %。"骑行台：设定 ERG 目标"按钮也可保存百分比。
- (Pro) 骑行数据视图：在骑行页点按数据，即可查看大号数字：上方大字显示 ERG 目标或档位、功率和心率，下方小字显示踏频、骑行时间、距离和速度，并带有 − 和 +。设置 FTP 和最大心率后，功率和心率会以颜色显示所处的训练区间。磁贴可自行排列，也可添加平均功率。
- (Pro) 手动 ERG 现在最高可达 2000 W。此前锁定功率或按 + 最高只到 500 W。
- (Base) Windows、Mac 和 Linux：与 BikeControl 在同一台电脑上运行的浏览器训练应用（如 Grimpa），现在可以通过全新的 BikeControl 浏览器扩展（Chrome、Edge、Brave 和 Opera，Mac 上还支持 Safari）找到 BikeControl 控制器。使用 Pro 时，它们还能找到 BikeControl 的虚拟骑行台，用于虚拟变速。
- (Pro) 新按键动作“骑行台：设定 ERG 目标”：按一下，ERG 直接设为你为该按键保存的功率，例如用于冲刺。每个按键保存各自的功率。
- (Base) 帮助助手：在帮助中心提问，即可根据你当前的设置，立即获得关于设置 BikeControl、控制器、骑行台和训练应用的解答。如果它帮不上忙，客服会接手，你的问题已自动填好。

[在博客上了解 BikeControl 8.1](https://bikecontrol.app/blog/bikecontrol-8-1-browser-extension-help-assistant/)

### 8.0.0 (30-11-2026)
**Features**:
- (Pro) Zwift 和 Rouvy 现在会在自己的挡位显示中显示 BikeControl 的挡位；开启虚拟前拨时还会显示牙盘和飞轮。
- (Pro) TrainingPeaks Virtual 的挡位显示现在会跟随 BikeControl 的挡位。为此请关闭 TrainingPeaks Virtual 的兼容模式。
- (Pro) 新挡位预设“像我的车”：输入你的牙盘和飞轮，虚拟挡位就与你自己的车一致。使用双盘时，虚拟前拨会在两个牙盘之间切换。
- (Pro) 区间模式：在 SIM 中骑行，并设置功率下限、上限或两者。超出区间太久时，骑行台会用 ERG 短暂保持边界，然后回到 SIM。在 设置 › 区间模式 中以瓦特、FTP 百分比或功率区间设置范围，并在 骑行 中选择“区间”。这是 Trent 的点子，也是为他打造的：边看剧边骑 SIM，不再掉功率。
- (Base) 已连接的账户：连接 Strava 或 intervals.icu 后，你的骑行会自动上传。对于 Garmin Connect，BikeControl 会保存骑行文件并打开 Garmin 的导入页面。连接需要一个 BikeControl 账户。
- (Base) Android：蓝牙媒体遥控器和键盘现在可以用作控制器，训练应用在另一台设备上运行时也可以。

**Fixes**:
- (Base) Windows：与 Windows 配对的心率带或手表现在可以连接到 BikeControl。
- (Base) 只使用右侧 Zwift Click V2 控制器时：B 键又能降挡了。之前当 BikeControl 通过键盘连接训练应用时，每次按下都会提示“未连接”。

[在博客上了解 BikeControl 8.0](https://bikecontrol.app/blog/bikecontrol-8-0-gear-display-presets-strava/)

### 7.7.0 (24-11-2026)
**Features**:
- (Pro) 现在可以选择 Wahoo App 作为骑行软件：在安卓设备或 Windows 电脑上运行 BikeControl，它会在 Wahoo App 中作为蓝牙智能骑行台出现，并负责虚拟变速。
- (Pro) Android 搭配仅支持蓝牙的训练应用（如 Grimpa）：骑行页和设置流程现在会提供档位悬浮窗。该应用运行在另一台设备上，你可以用手机做其他事，同时仍能看到档位。
- (Base) PedalCraft、suffer.online、Kardiacs、Sueur、TrainerKit、Pedal Mania、Warp、hupser 和 SaddleOut 现已通过 OpenBikeControl 获得官方支持。
- (Base) iPhone / Android：骑行台控制（屏幕上的大按钮）现在可以锁定为横屏，即使系统的旋转锁定已开启。适合手机只能横放在支架上的情况，例如插着充电线时。

**Fixes**:
- (Base) Android：点击 BikeControl 通知中的“关闭”现在也会移除档位悬浮窗。此前 BikeControl 退出后悬浮窗仍留在屏幕上。
- (Base) iPhone / iPad：BikeControl 现在在后台等待训练应用时会保持运行（最长 15 分钟），并在应用断开后继续保持 5 分钟。以前 iOS 可能在 MyWhoosh 等应用找到 BikeControl 之前就让它休眠，导致应用找不到或无法连接。
- (Base) iPhone / iPad：如果 iOS 仍然让 BikeControl 休眠，回到 BikeControl 后它会自动重新出现在网络上。以前需要重启网络方式。
- (Base) iPhone / iPad：切换 Wi-Fi 或热点后，BikeControl 会立即跟随，而不是继续广播旧地址。
- (Base) iPhone、iPad 和 Mac：当网络上找不到 BikeControl 时，主屏幕会提示你，并可一键打开网络检查。
- (Base) Mac：Mac 从睡眠中唤醒后，无需重启网络方式即可再次找到 BikeControl。
- (Base) 网络检查：当 BikeControl 自己正在搜索网络时，或你只使用骑行台桥接并关闭了控制器连接时，不再报告失败。
- (Base) Windows：用控制器按键截取的截图颜色正确了。此前红色和蓝色互换。
- (Base) Windows：控制器重新连接时（例如处于大约每分钟重启一次模式的左侧 Zwift Click V2），BikeControl 不再卡死。此前窗口可能在一段时间后失去响应，只能在任务管理器中关闭。
- (Base) 与其他控制器按键同名的按键（例如 KICKR BIKE 的转向键），其自定义设置在重启后会保留。此前每次重启都会恢复为默认设置。
- (Pro) 虚拟前拨：打开虚拟变速设置时会保持在大盘上。此前会掉到小盘。

### 7.6.2 (23-11-2026)
**Features**:
- (Base) Zwift Play / Zwift Ride 拨片：向内拨和向外拨现在是两个独立的按键，可分别设置各自的操作。原有的拨片设置会同时应用到两者。
- (Base) Elite Rizer 和 Sterzo：现在可以在设备页面设置转向死区。
- (Base) 配件操作（例如 Rizer 的坡度增加 / 减少）现在可以直接在配件页面分配到已连接控制器的按键上：在控制器图片上点按按键，再选择单击、双击或长按。
- (Base) Everycol 现已通过 OpenBikeControl 获得官方支持。

**Fixes**:
- (Base) Windows：用控制器按键截取的截图现在会包含整个屏幕（显示缩放大于 100% 时也是如此）。此前右侧和底部可能被裁掉。
- (Base) Elite Rizer：当 Rizer 被锁定（红色 LED）而无法调整坡度时，其页面和骑行页现在会显示这一点，而不再显示正在跟随坡度。
- (Base) Elite Rizer：被锁定的 Rizer 现在一连接就会显示为已锁定，而不必等到收到坡度。
- (Pro) 通过蓝牙使用 MyWhoosh、Grimpa 及其他 OpenBikeControl 应用：应用现在能同时找到 BikeControl 的控制器和桥接的骑行台。此前 Android 上只显示控制器。
- (Base) Zwift Click V2 配合 Rouvy：Rouvy 的解锁现在会通过 BikeControl 传到 Click V2。
- (Base) Zwift Click V2：控制器自行重启时，不再每分钟弹出「无法连接」提示。
- (Base) Windows、Mac 和 Linux：模拟按键现在会按住 50 毫秒。此前每帧只读取一次键盘的应用会漏掉许多单次按键。

### 7.6.1 (20-11-2026)
**Features**:
- (Base) 通过蓝牙连接 MyWhoosh：在 MyWhoosh 中将 BikeControl 配对为转向设备，即可换挡，并在路口选择路线（长按）。如果网络连接不上，BikeControl 会改为提供蓝牙连接。
- (Pro) 传感器：一个列表显示功率、心率、踏频和速度的来源（包括骑行台），并可用你自己的传感器替换其中任意一项。只有在未连接骑行台时才显示「发送到训练应用」，因为骑行台已经在传输这些数值。
- (Pro) 控制协议：选择自动时，骑行台页面会显示自动选用的协议（例如「自动：FTMS」）。

**Fixes**:
- (Base) Shimano Di2：D-Fly 通道设置现在能识别哪个变速手柄在左、哪个在右，它更改的按键也不会再让自行车换挡。
- (Pro) 档位悬浮窗：骑行台重新连接后，仍会显示你骑行台的档位。
- (Base) Elite Square：Y、A、B、Z 键的自定义设置在重启后会保留。
- (Base) 第二台已记住的骑行台不再在你正在骑的骑行台旁自动连接。此前它可能在你看不到的情况下连接，导致数值和指令混乱。
- (Base) 骑行台桥接：同时连接两台骑行台时，正在骑的那台的功率不再忽然跳到 0。

### 7.6.0 (17-11-2026)
**Features**:
- (Base) Incyclist、Tour du Pain 和 Rampida 现已通过 OpenBikeControl 获得官方支持。
- (Base) CYCPLUS T7 变速拨杆可作为控制器使用：全部八个按键，默认用后方箭头键转向。
- (Pro) OpenBikeControl 应用现在可以实时看到你的虚拟挡位。
- (Base) 更清晰的按键编辑器：操作按用途分组（挡位、骑行台、训练、骑行……），在手机上以底部面板打开。
- (Base) Shimano Di2：第三种设置方式——按照分步指南，自己在 E-TUBE 中设置 D-Fly 通道。
- (Base) Zwift Click V2：你可以选择不解锁就使用右侧控制器。
- 更多试用空间：试用期内每天 120 次按键（之前 80 次），试用期后每天 40 次（之前 15 次）；没有 Pro 时，BikeControl 自带的虚拟变速每天可用 30 分钟（之前 20 分钟）。
- 更清晰的试用：今天还剩 10 次按键时，BikeControl 会提醒你（也会发送通知），试用卡片会显示试用结束后的额度。如果你的训练 App 自己负责换挡，“骑行”页不再推荐 BikeControl 的虚拟变速；在 OpenBikeControl 连接旁，键盘控制会标为可选。
- (Base) KICKR Headwind：风扇可以跟随你的心率（来自连接到 BikeControl 的心率带）或功率，并由你设置启动点和全速点。页面会显示实时读数及对应的风扇速度。
- (Base) Elite Rizer：坡度模拟现在适用于任何智能骑行台。
- (Pro) 骑行台控制（Companion 模式）现在以骑行模式打开：大号 − 和 +，中间是档位、功率、踏频和传动比，其他按钮在下方。点“编辑”可移动图块、调整大小，并添加按钮、数据和音乐控制；也可全屏显示。它的 − 和 + 现在使用 BikeControl 自己的虚拟变速，换挡时会振动。

**Fixes**:
- Zwift：短按也能发出 Ride On 炸弹（Zwift 需要按住按键片刻）。
- Elite 骑行台不再重复显示（WiFi 和蓝牙）。
- Windows：BikeControl 关闭时不再崩溃，也不会因网络、通知或蓝牙错误而崩溃。
- Android：Android 重启后台服务时不再崩溃，“关闭并退出”总能退出应用。
- Shimano Di2：当拨杆不接受设置时，通道设置会正常结束。
- Windows 和 macOS：“截屏”现在可以自行选择文件夹（默认从“图片”开始），不再保存在应用旁边；截图无法保存时也会提示。

[在博客上了解 BikeControl 7.6](https://bikecontrol.app/blog/bikecontrol-7-6-button-editor-more-controllers/)

### 7.5.0 (09-11-2026)
**Features**:
- BikeControl 现已支持 Linux（.deb 和 AppImage）。
- 更多骑行训练应用现已通过 OpenBikeControl 获得官方支持：Grimpa、icTrainer、Auuki、VoxVelo、VeloWorkout、Pedalparty、VeloPopuli、Vieta、DirtWatts、WattLog.pro、REZVIVO、OpenRadlr 和 zwoTrainer。
- 在 Zwift 中支持更多操作。
- Power Lock：按一下即可锁定你此刻的功率，无论路况如何变化。停止踩踏时会自动松开，让你不必顶着一堵阻力墙重新起步。
- Shimano Di2：可在 E-TUBE 通道（推荐：即使 BikeControl 断开，Di2 也不会因拨杆而变速）和按键模式之间选择。有线拨杆现在也能使用。
- 现在可以控制早于 FTMS 的旧款骑行台，例如旧固件的 Saris Hammer 和旧款 Wahoo KICKR。

**Fixes**:
- Windows：连接手机的蓝牙桥接重新能发送数据，也不再崩溃。如果训练应用卡在旧的蓝牙连接上，BikeControl 会提示你重新配对。
- Android：长时间骑行后掉线的控制器能再次被找到。
- 你移除的手柄在重启后保持移除状态。
- TrainingPeaks Virtual：控制器连接后不再一直转圈，两部 iPhone 也不再互相冲突。
- 在踏频读数较慢的骑行台上（如 Decathlon D500）减速时，Target Power 不再突然变得很重。
- 虚拟速度会计入你的前牙盘。
- Windows 浮窗会以你保存的透明度和位置打开。
- Shimano 曲柄功率计被正确识别为功率计。

[在博客上了解 BikeControl 7.5](https://bikecontrol.app/blog/bikecontrol-7-5-power-lock-linux-apps/)

### 7.4.0 (29-10-2026)
**Features**:
- 骑行台上的链条：设置你真实链条所在的牙盘和飞轮，每个虚拟挡位都会像对应的真实挡位一样。
- 随心 ERG：从上次的目标或当前功率开始，步长可选 1、5、10 或 25 W。
- Ride Cave 和 Velotoss 现已通过 OpenBikeControl 获得官方支持。
- 换挡时手柄会震动。
- MUOV 智能单车按键（测试版），以及在新款骑行台上更好的虚拟变速。

**Fixes**:
- Shimano Di2：在按键模式下，握把按键和卫星按键可以使用。
- “仅本次”断开的控制器会保持断开。
- 可识别 Magene PES-P 功率计。

[在博客上了解 BikeControl 7.4](https://bikecontrol.app/blog/bikecontrol-7-4-customizability-fun-apps/)

### 7.3.0 (19-10-2026)
**Features**:
- Shimano Di2：集成大幅改进。拨杆可立即作为 BikeControl 按键使用，无需先在 E-Tube 应用中分配 D-Fly 通道。BikeControl 断开后 Di2 恢复正常变速，且不会更改任何 Di2 设置。
- Biketerra 现已获得官方支持：通过 OpenBikeControl 经蓝牙连接 BikeControl，支持按键和转向。
- Stages SB20：单车的变速按键可作为控制器使用（测试版）。

**Fixes**:
- 训练应用处于前台时手柄仍可正常使用（Android、macOS、Windows）。
- 在不确认挡位就直接应用的骑行台上（KICKR 系列、Tacx Neo）改进了虚拟变速。
- 现在可以检测到 Van Rysel 骑行台。

[在博客上了解 BikeControl 7.3](https://bikecontrol.app/blog/bikecontrol-7-3-di2-biketerra-steering/)
