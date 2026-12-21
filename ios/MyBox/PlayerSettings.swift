import SwiftUI
import KSPlayer

/// 播放器设置（MiraPlay 风格子页），全部持久化在 UserDefaults，
/// PlayerScreen 启动时读快照生效。接不了的（AI字幕/翻译、多声道）
/// 不放假开关。原生杜比 5.4.0 起走系统内核通道（见 nativeDolby）。
enum PlayerSettings {
    static func bool(_ key: String, _ def: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? def
    }
    static func double(_ key: String, _ def: Double) -> Double {
        UserDefaults.standard.object(forKey: key) as? Double ?? def
    }
    static func string(_ key: String, _ def: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? def
    }

    static var autoPiP: Bool { bool("ps_autoPiP", true) }
    /// 原生杜比通道（5.4.0 第一步）：MP4/MOV/HLS 的杜比视界/全景声
    /// 片源自动走系统内核（AVPlayer 原生处理），失败自动回 KSPlayer。
    /// MKV 原画需实时转封装喂 AVPlayer，第二步再做，现仍走 KSPlayer。
    static var nativeDolby: Bool { bool("ps_nativeDolby", true) }
    static var asyncDecode: Bool { bool("ps_asyncDecode", false) }
    static var precache: Bool { bool("ps_precache", false) }
    static var subtitleFontSize: Double { double("ps_subFontSize", 16) }
    static var subtitleBottom: Double { double("ps_subBottom", 10) }
    static var subtitleColorHex: String { string("ps_subColor", "FFFFFF") }
    static var showEpisodeTitle: Bool { bool("ps_showTitle", true) }
    static var gestureHint: Bool { bool("ps_gestureHint", false) }
    /// video=跟随视频(横屏) / portrait / landscape
    static var orientation: String { string("ps_orientation", "video") }
    /// left / right / hidden
    static var logoPosition: String { string("ps_logoPos", "left") }
    static var defaultRate: Double { double("ps_defaultRate", 1.0) }
    static var longPressRate: Double { double("ps_longPressRate", 2.0) }
    static var seekStep: Double { double("ps_seekStep", 15) }
    static var controlCenter: Bool { bool("ps_controlCenter", true) }
    static var skipIntro: Double { double("ps_skipIntro", 0) }
    static var skipOutro: Double { double("ps_skipOutro", 0) }
    /// showHide / playPause / none
    static var tapCenter: String { string("ps_tapCenter", "showHide") }
    static var tapSide: String { string("ps_tapSide", "showHide") }
    /// playPause / seek / none
    static var doubleTapCenter: String { string("ps_doubleCenter", "playPause") }
    static var doubleTapSide: String { string("ps_doubleSide", "seek") }
    static var slideVolume: Bool { bool("ps_slideVolume", true) }
    static var slideBrightness: Bool { bool("ps_slideBrightness", true) }
    static var slideProgress: Bool { bool("ps_slideProgress", true) }

    /// 把字幕样式写进 KSPlayer 静态参数（其自带字幕渲染层读取）
    static func applySubtitleStyle() {
        SubtitleModel.textFontSize = CGFloat(subtitleFontSize)
        SubtitleModel.textColor = Color(hex: subtitleColorHex)
        SubtitleModel.textPosition.verticalMargin = CGFloat(subtitleBottom)
        SubtitleModel.textPosition.verticalAlign = .bottom
    }
}

extension Color {
    init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}

// MARK: - 播放器设置主页

struct PlayerSettingsHomeView: View {
    var body: some View {
        List {
            Section {
                HStack {
                    Text("默认播放器").foregroundColor(.black)
                    Spacer()
                    Text("KSPlayer").foregroundColor(.miraBlue)
                }
                NavigationLink("KSPlayer") { KSPlayerSettingsView() }
                NavigationLink("播放界面") { PlayerUISettingsView() }
                NavigationLink("播放控制") { PlayerControlSettingsView() }
            } footer: {
                Text("默认 KSPlayer FFmpeg 内核；杜比片源（MP4/MOV/HLS）自动走系统内核原生杜比，失败自动切回。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.miraBackground)
        .navigationTitle("播放器")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - KSPlayer 子页

struct KSPlayerSettingsView: View {
    @AppStorage("ps_autoPiP") private var autoPiP = true
    @AppStorage("ps_nativeDolby") private var nativeDolby = true
    @AppStorage("ps_asyncDecode") private var asyncDecode = false
    @AppStorage("ps_precache") private var precache = false
    @AppStorage("ps_subFontSize") private var subFontSize = 16.0
    @AppStorage("ps_subBottom") private var subBottom = 10.0
    @AppStorage("ps_subColor") private var subColor = "FFFFFF"

    private let colors: [(name: String, hex: String)] = [
        ("白色", "FFFFFF"), ("黄色", "FFD60A"), ("青色", "64D2FF"),
        ("绿色", "30D158"), ("粉色", "FF6482"),
    ]

    var body: some View {
        List {
            Section {
                toggleRow("原生杜比通道", "MP4/MOV/HLS 杜比视界/全景声片源自动走系统内核，失败切回 KSPlayer；MKV 原画暂走 KSPlayer", $nativeDolby)
                toggleRow("自动画中画", "播放中将 App 切至后台时自动开启画中画", $autoPiP)
                toggleRow("异步解码", "仅音画不同步时可尝试开启", $asyncDecode)
                toggleRow("视频预缓存", "加大缓冲时长，弱网更稳、起播稍慢", $precache)
            }
            Section("字幕") {
                stepperRow("字体大小", value: $subFontSize, range: 10...28, step: 1)
                stepperRow("底部距离", value: $subBottom, range: 0...80, step: 2)
                HStack {
                    Text("字体颜色").foregroundColor(.black)
                    Spacer()
                    Menu {
                        ForEach(colors, id: \.hex) { c in
                            Button {
                                subColor = c.hex
                                PlayerSettings.applySubtitleStyle()
                            } label: {
                                if subColor == c.hex {
                                    Label(c.name, systemImage: "checkmark")
                                } else { Text(c.name) }
                            }
                        }
                    } label: {
                        Circle()
                            .fill(Color(hex: subColor))
                            .overlay(Circle().stroke(Color.gray.opacity(0.4), lineWidth: 1))
                            .frame(width: 26, height: 26)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.miraBackground)
        .navigationTitle("KSPlayer")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: subFontSize) { _ in PlayerSettings.applySubtitleStyle() }
        .onChange(of: subBottom) { _ in PlayerSettings.applySubtitleStyle() }
    }
}

// MARK: - 播放界面子页

struct PlayerUISettingsView: View {
    @AppStorage("ps_showTitle") private var showTitle = true
    @AppStorage("ps_gestureHint") private var gestureHint = false
    @AppStorage("ps_orientation") private var orientation = "video"
    @AppStorage("ps_logoPos") private var logoPos = "left"

    var body: some View {
        List {
            Section {
                Toggle("全屏显示剧集名", isOn: $showTitle)
                Toggle("滑动手势提示", isOn: $gestureHint)
                pickerRow("默认屏幕方向", selection: $orientation, options: [
                    ("video", "视频方向"), ("landscape", "横屏"), ("portrait", "竖屏"),
                ])
                pickerRow("显示剧名 Logo", selection: $logoPos, options: [
                    ("left", "左侧"), ("right", "右侧"), ("hidden", "不显示"),
                ])
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.miraBackground)
        .navigationTitle("播放界面")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 播放控制子页

struct PlayerControlSettingsView: View {
    @AppStorage("ps_defaultRate") private var defaultRate = 1.0
    @AppStorage("ps_longPressRate") private var longPressRate = 2.0
    @AppStorage("ps_seekStep") private var seekStep = 15.0
    @AppStorage("ps_controlCenter") private var controlCenter = true
    @AppStorage("ps_skipIntro") private var skipIntro = 0.0
    @AppStorage("ps_skipOutro") private var skipOutro = 0.0
    @AppStorage("ps_tapCenter") private var tapCenter = "showHide"
    @AppStorage("ps_tapSide") private var tapSide = "showHide"
    @AppStorage("ps_doubleCenter") private var doubleCenter = "playPause"
    @AppStorage("ps_doubleSide") private var doubleSide = "seek"
    @AppStorage("ps_slideVolume") private var slideVolume = true
    @AppStorage("ps_slideBrightness") private var slideBrightness = true
    @AppStorage("ps_slideProgress") private var slideProgress = true

    private let rates: [(String, String)] = [
        ("0.5", "0.5x"), ("0.75", "0.75x"), ("1", "1x"),
        ("1.25", "1.25x"), ("1.5", "1.5x"), ("2", "2x"), ("3", "3x"),
    ]

    var body: some View {
        List {
            Section {
                rateRow("默认倍速", value: $defaultRate)
                rateRow("长按倍速", value: $longPressRate)
                pickerRow("快进 / 快退步长", selection: Binding(
                    get: { String(Int(seekStep)) },
                    set: { seekStep = Double($0) ?? 15 }
                ), options: [("5", "5 秒"), ("10", "10 秒"), ("15", "15 秒"),
                             ("30", "30 秒"), ("60", "60 秒")])
                Toggle("控制中心显示", isOn: $controlCenter)
            }
            Section {
                stepperRow("跳过片头", value: $skipIntro, range: 0...300, step: 5, unit: "秒")
                stepperRow("跳过片尾", value: $skipOutro, range: 0...300, step: 5, unit: "秒")
            } footer: {
                Text("设为 0 关闭。片尾跳过后自动播下一集（有下一集时）。")
            }
            Section("单击手势") {
                pickerRow("单击屏幕中间", selection: $tapCenter, options: tapOptions)
                pickerRow("单击屏幕两边", selection: $tapSide, options: tapOptions)
            }
            Section("双击手势") {
                pickerRow("双击屏幕中间", selection: $doubleCenter, options: doubleOptions)
                pickerRow("双击屏幕两边", selection: $doubleSide, options: doubleOptions)
            }
            Section("滑动手势") {
                Toggle("滑动调节音量", isOn: $slideVolume)
                Toggle("滑动调节亮度", isOn: $slideBrightness)
                Toggle("滑动调节进度", isOn: $slideProgress)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.miraBackground)
        .navigationTitle("播放控制")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var tapOptions: [(String, String)] {
        [("showHide", "显示 / 隐藏控制栏"), ("playPause", "播放 / 暂停"), ("none", "无")]
    }
    private var doubleOptions: [(String, String)] {
        [("playPause", "播放 / 暂停"), ("seek", "快进 / 快退"), ("none", "无")]
    }

    private func rateRow(_ title: String, value: Binding<Double>) -> some View {
        pickerRow(title, selection: Binding(
            get: { String(format: "%g", value.wrappedValue) },
            set: { value.wrappedValue = Double($0) ?? 1 }
        ), options: rates)
    }
}

// MARK: - 通用行

private func toggleRow(_ title: String, _ subtitle: String,
                       _ isOn: Binding<Bool>) -> some View {
    Toggle(isOn: isOn) {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundColor(.black)
            Text(subtitle).font(.caption).foregroundColor(.gray)
        }
    }
}

private func stepperRow(_ title: String, value: Binding<Double>,
                        range: ClosedRange<Double>, step: Double,
                        unit: String = "") -> some View {
    HStack {
        Text(title).foregroundColor(.black)
        Spacer()
        Text("\(Int(value.wrappedValue))\(unit)").foregroundColor(.black)
            .monospacedDigit()
        Stepper("", value: value, in: range, step: step)
            .labelsHidden()
    }
}

private func pickerRow(_ title: String, selection: Binding<String>,
                       options: [(String, String)]) -> some View {
    HStack {
        Text(title).foregroundColor(.black)
        Spacer()
        Menu {
            ForEach(options, id: \.0) { opt in
                Button {
                    selection.wrappedValue = opt.0
                } label: {
                    if selection.wrappedValue == opt.0 {
                        Label(opt.1, systemImage: "checkmark")
                    } else { Text(opt.1) }
                }
            }
        } label: {
            Text(options.first { $0.0 == selection.wrappedValue }?.1 ?? "")
                .foregroundColor(.miraBlue)
        }
    }
}
