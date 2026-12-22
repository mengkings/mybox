# mybox iOS

孟伟的 mybox iOS 版，SwiftUI，iPhone/iPad 侧载测试。

## 功能

- 填点播源地址：TVBox JSON 单仓多站（采集站 type 0/1），或猫爪 CatVod 源
  （`index.js.md5` / `index.js`，如王二小）——内嵌 Node.js 运行时
  （NodeMobile v18.20.4）跑源脚本，本地 127.0.0.1:9988 出站，
  按 CatVod 协议调 home/category/search/detail/play
- 源地址无限保存：设置视频源页填地址+名称提交，历史记录点选切换、左滑删除
- 首页 MiraPlay 风（保留大图）：浅色底、沉浸 Hero 轮播、顶部站点胶囊+搜索、
  热门电影/热播剧集/热播综艺/电影筛选横滑行（橙色评分徽章）、分类胶囊、推荐网格
- 搜索：左侧站点栏（计数）+ 右侧海报网格，多站聚合
- 详情：海报取色底、白播放长胶囊、线路/选集、演职人员行、收藏
- 播放：KSPlayer FFmpeg 内核（解 MP2 等），控制层、失败自动切线路/跨站兜底；
  猫爪站集 token 先经 play 接口解析真实地址+headers
- 直播：txt/m3u 频道列表、分组、多源换源播放
- 底栏：发现/直播/追剧/设置，悬浮毛玻璃胶囊

## 限制（明说）

- 猫爪引擎一个进程只能起一次：切换到另一个猫爪源需退出重开 App。
- JAR 爬虫站（csp_，type 3 非猫爪）iOS 仍不支持，电视版可用。
- 猫爪源脚本由用户自填地址下载运行，来源自负；引擎未真机验证前不保证每个源都能起。

## 构建

GitHub Actions macos：XcodeGen 生成工程，未签名 IPA，侧载（AltStore/Sideloadly/Zeus）用自己的 Apple ID 签名。
NodeMobile 二进制经本地 SPM 包 `NodeMobilePkg` 按 checksum 下载官方 release。

本地：`brew install xcodegen && xcodegen generate && open MyBox.xcodeproj`

## Apple TV 版（tvOS 1.0.0，分支 mybox-tvos）

与 iOS 共享同一套源码/排版（`MyBox/`），`project.yml` 里 `MyBoxTV`
target（platform tvOS 17，版本号 1.0.0），遥控器焦点适配在
`MyBox/TVCompat.swift`（plain 按钮统一焦点放大、播放页播放/暂停键与
Menu 键、进度条聚焦左右键快进/退 10 秒、控制层不自动隐藏防丢焦点）。
首页栏目行/详情/搜索/设置同排版，尺寸按 TV 放大（一行更多海报）。

限制（明说）：

- **猫爪 JS 源暂不支持**：官方 NodeMobile 无 tvOS slice，社区 fork
  未验证不用。`CatNodeEngine` 在 tvOS 是桩，填猫爪源会明确报错；
  采集站（config.json type 0/1）、CMS、直播可用，猫爪站不进站点
  列表/搜索。
- 配置中心网页打不开（tvOS 无 WKWebView），网盘登录等请在 iPhone 版操作。
- 无分享面板/剪贴板/文件导入字幕/下载剧集，界面内均有明说。
- 播放控制层在 TV 上不自动隐藏（隐藏会丢遥控器焦点），Menu 键退出播放。

构建：Codemagic `mybox-tvos-unsigned` workflow（手动触发，分支选
mybox-tvos），Xcode 16.4、appletvos SDK、未签名 IPA
`mybox-tv-1.0.0-tvos-unsigned.ipa`；本地同理
`python3 scripts/generate_icon.py --tv && xcodegen generate` 后选
MyBoxTV scheme。安装走 Xcode/devicectl 或 tvOS 侧载工具。
