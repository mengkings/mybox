import SwiftUI
import UIKit

// MARK: - Apple TV (tvOS) 兼容层
//
// mybox 双平台共享同一套源码/排版：iOS 5.6.0 与 tvOS 1.0.0。
// tvOS 不可用或无遥控器等价物的 API 全部收口到这里的 mb* 包装：
// iOS 分支与原调用一字不差（行为不变），tvOS 分支给等价物或明说不支持。
// 猫爪 JS 源在 tvOS 的桩在 CatNodeEngine.swift（官方 NodeMobile 无 tvOS 版）。

enum MBPlatform {
    static var isTV: Bool {
        #if os(tvOS)
        return true
        #else
        return false
        #endif
    }
    /// 猫爪 JS 源是否可用（tvOS 无 Node 运行时，采集站/直播/CMS 不受影响）
    static var catSourceSupported: Bool { !isTV }
}

// MARK: - 焦点（遥控器）

/// tvOS 焦点样式：plain 按钮默认无焦点高亮，统一放大 + 阴影 + 置顶，
/// 海报卡/胶囊/图标键都靠它看清焦点落在哪。iOS 原样透传，零行为变化。
private struct MBFocusModifier: ViewModifier {
    var scale: CGFloat
    @FocusState private var focused: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .focused($focused)
            .scaleEffect(focused ? scale : 1)
            .shadow(color: .black.opacity(focused ? 0.35 : 0),
                    radius: focused ? 18 : 0, y: focused ? 8 : 0)
            .zIndex(focused ? 1 : 0)
            .animation(.easeInOut(duration: 0.18), value: focused)
        #else
        content
        #endif
    }
}

extension View {
    func mbFocus(scale: CGFloat = 1.06) -> some View {
        modifier(MBFocusModifier(scale: scale))
    }
    /// tvOS 焦点分区：栏目行/顶部栏整组进出焦点时落点稳定。iOS 无此概念。
    @ViewBuilder
    func mbFocusSection() -> some View {
        #if os(tvOS)
        self.focusSection()
        #else
        self
        #endif
    }
}

// MARK: - 不可用修饰符包装（iOS 原样，tvOS 等价/无操作）

/// 弹窗高度档位（presentationDetents 的跨平台替身，调用点写法不变）
struct MBDetent: Hashable {
    let raw: String
    static let medium = MBDetent(raw: "medium")
    static let large = MBDetent(raw: "large")
}

extension View {
    /// navigationBarTitleDisplayMode(.inline)：tvOS 无此 API，标题走系统样式
    @ViewBuilder
    func mbInlineTitle() -> some View {
        #if os(tvOS)
        self
        #else
        self.navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// presentationDetents：tvOS 弹窗固定全屏呈现，档位无操作
    @ViewBuilder
    func mbDetents(_ detents: Set<MBDetent>) -> some View {
        #if os(tvOS)
        self
        #else
        self.presentationDetents(Set(detents.map {
            $0.raw == "medium" ? PresentationDetent.medium : .large
        }))
        #endif
    }

    /// keyboardType(.URL)：tvOS 线性键盘无 URL 型，无操作
    @ViewBuilder
    func mbURLKeyboard() -> some View {
        #if os(tvOS)
        self
        #else
        self.keyboardType(.URL)
        #endif
    }

    /// autocapitalization(.none)：旧修饰符 tvOS 不可用，tvOS 线性键盘无自动大写
    @ViewBuilder
    func mbNoAutocapitalization() -> some View {
        #if os(tvOS)
        self
        #else
        self.autocapitalization(.none)
        #endif
    }

    /// scrollDismissesKeyboard：tvOS 键盘靠 Menu 键收起，无操作
    @ViewBuilder
    func mbScrollDismissKeyboard() -> some View {
        #if os(tvOS)
        self
        #else
        self.scrollDismissesKeyboard(.immediately)
        #endif
    }

    /// 设置页列表：iOS 内嵌分组白卡；tvOS 无 insetGrouped/scrollContentBackground，
    /// 用 plain 列表 + 系统焦点高亮，排版顺序不变
    @ViewBuilder
    func mbSettingsList() -> some View {
        #if os(tvOS)
        self.listStyle(.plain)
        #else
        self.listStyle(.insetGrouped).scrollContentBackground(.hidden)
        #endif
    }

    /// scrollContentBackground(.hidden)：tvOS 无此 API
    @ViewBuilder
    func mbScrollContentHidden() -> some View {
        #if os(tvOS)
        self
        #else
        self.scrollContentBackground(.hidden)
        #endif
    }

    /// refreshable（下拉刷新）：tvOS 无下拉手势，靠换站/重进页面刷新
    @ViewBuilder
    func mbRefreshable(action: @escaping () async -> Void) -> some View {
        #if os(tvOS)
        self
        #else
        self.refreshable(action: action)
        #endif
    }

    /// textSelection(.enabled)：tvOS 无文本选择
    @ViewBuilder
    func mbTextSelection() -> some View {
        #if os(tvOS)
        self
        #else
        self.textSelection(.enabled)
        #endif
    }

    /// buttonStyle(.borderedProminent)：tvOS 用 plain + 焦点放大
    @ViewBuilder
    func mbBorderedProminent() -> some View {
        #if os(tvOS)
        self.buttonStyle(.plain).mbFocus()
        #else
        self.buttonStyle(.borderedProminent)
        #endif
    }

    /// controlSize(.large)：tvOS 控件本就大号，无操作
    @ViewBuilder
    func mbControlLarge() -> some View {
        #if os(tvOS)
        self
        #else
        self.controlSize(.large)
        #endif
    }

    /// textFieldStyle(.roundedBorder)：tvOS 无此样式，走系统焦点输入框
    @ViewBuilder
    func mbRoundedBorderField() -> some View {
        #if os(tvOS)
        self
        #else
        self.textFieldStyle(.roundedBorder)
        #endif
    }

    /// swipeActions 删除：tvOS 无滑动，改长按（contextMenu）删除
    @ViewBuilder
    func mbSwipeDelete(action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        self.contextMenu {
            Button(role: .destructive, action: action) {
                Label("删除", systemImage: "trash")
            }
        }
        #else
        self.swipeActions(edge: .trailing) {
            Button(role: .destructive, action: action) {
                Label("删除", systemImage: "trash")
            }
        }
        #endif
    }
}

/// 工具栏位置：iOS 17 的 topBarLeading/Trailing 在 tvOS 不可用，
/// tvOS 回落 navigationBarLeading/Trailing（同位置）。
extension ToolbarItemPlacement {
    static var mbTopLeading: ToolbarItemPlacement {
        #if os(tvOS)
        return .navigationBarLeading
        #else
        return .topBarLeading
        #endif
    }
    static var mbTopTrailing: ToolbarItemPlacement {
        #if os(tvOS)
        return .navigationBarTrailing
        #else
        return .topBarTrailing
        #endif
    }
}

// MARK: - Slider / Stepper（tvOS 无此控件，改遥控器可聚焦的 - / +）

struct MBStepper: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    @ViewBuilder
    var body: some View {
        #if os(tvOS)
        HStack(spacing: 14) {
            Button {
                value = max(range.lowerBound, value - step)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(value <= range.lowerBound ? .gray : .miraBlue)
            }
            .buttonStyle(.plain).mbFocus()
            .disabled(value <= range.lowerBound)
            Button {
                value = min(range.upperBound, value + step)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(value >= range.upperBound ? .gray : .miraBlue)
            }
            .buttonStyle(.plain).mbFocus()
            .disabled(value >= range.upperBound)
        }
        #else
        Stepper("", value: $value, in: range, step: step).labelsHidden()
        #endif
    }
}

struct MBSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double? = nil
    private var effectiveStep: Double {
        step ?? max((range.upperBound - range.lowerBound) / 20, 0.01)
    }
    @ViewBuilder
    var body: some View {
        #if os(tvOS)
        HStack(spacing: 14) {
            Button {
                value = max(range.lowerBound, value - effectiveStep)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 28)).foregroundColor(.miraBlue)
            }
            .buttonStyle(.plain).mbFocus()
            GeometryReader { geo in
                let frac = (value - range.lowerBound)
                    / max(range.upperBound - range.lowerBound, 0.0001)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.black.opacity(0.12)).frame(height: 8)
                    Capsule().fill(Color.miraBlue)
                        .frame(width: geo.size.width * min(max(frac, 0), 1), height: 8)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(minWidth: 160, maxWidth: .infinity)
            Button {
                value = min(range.upperBound, value + effectiveStep)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 28)).foregroundColor(.miraBlue)
            }
            .buttonStyle(.plain).mbFocus()
        }
        #else
        if let step {
            Slider(value: $value, in: range, step: step)
        } else {
            Slider(value: $value, in: range)
        }
        #endif
    }
}

// MARK: - 播放页遥控器

extension View {
    /// 播放页遥控器命令：播放/暂停键、Menu 键。方向键不在这里接
    /// （会吞掉焦点移动），快进/退只在进度条聚焦时接（mbSeekFocus）。
    @ViewBuilder
    func mbPlayerRemote(onPlayPause: @escaping () -> Void,
                        onExit: @escaping () -> Void) -> some View {
        #if os(tvOS)
        self
            .onPlayPauseCommand { onPlayPause() }
            .onExitCommand { onExit() }
        #else
        self
        #endif
    }
}

/// 进度条遥控器焦点：聚焦时左右键快退/快进（秒数由调用方定），
/// 上下键仍可移出到图标行/底行。iOS 保持原拖动手势。
private struct MBSeekFocusModifier: ViewModifier {
    var onSeek: (Double) -> Void
    @FocusState private var focused: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .focusable(true)
            .focused($focused)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(focused ? 0.9 : 0), lineWidth: 2)
                    .padding(.vertical, 2)
            )
            .scaleEffect(focused ? 1.01 : 1)
            .animation(.easeInOut(duration: 0.18), value: focused)
            .onMoveCommand { direction in
                if direction == .left { onSeek(-10) }
                if direction == .right { onSeek(10) }
            }
        #else
        content
        #endif
    }
}

extension View {
    func mbSeekFocus(onSeek: @escaping (Double) -> Void) -> some View {
        modifier(MBSeekFocusModifier(onSeek: onSeek))
    }
}

#if os(tvOS)
/// tvOS 无 UIInterfaceOrientationMask：给 setOrientation 桩一个同名成员类型，
/// 调用点 setOrientation(.portrait/.landscape) 双平台写法不变。
struct MBOrientationMask {
    static let portrait = MBOrientationMask()
    static let landscape = MBOrientationMask()
}
#endif
