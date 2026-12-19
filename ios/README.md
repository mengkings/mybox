# mybox iOS

孟伟的 mybox iOS 版，SwiftUI，iPhone/iPad 侧载测试。

## 功能（MVP）

- 填点播源地址（TVBox JSON 单仓多站），解析 sites / lives
- 首页（孟伟截图风格）：沉浸 Hero 轮播（片名大标题、评分徽章有数据才显示、简介两行、元数据行、白胶囊播放/详情 + 圆形收藏、轮播圆点）+「全部分类」横滑卡（热门电影/热播剧集/热播综艺等，点卡切分类）+「推荐」海报横滑行 + 海报网格，下拉刷新、滚动加载；悬浮毛玻璃底栏
- 换站：采集站列表切换
- 搜索：多采集站聚合搜索
- 详情：简介、线路切换、选集、收藏
- 播放：KSPlayer（FFmpeg 内核，解 MP2 等）+ AVPlayer，线路流式换行、失败自动切线路/跨站兜底
- 直播：txt/m3u 频道列表、分组、多源换源播放
- 收藏 / 历史本地保存

## 限制（明说）

- **只支持采集站 type 0/1**（自用源里 19 个）。爬虫站 type 3（豆瓣荐片、肥猫 csp 等 26 个）iOS 无 JAR/JS/Python 爬虫运行时，不支持，电视版可用。
- 首页推荐取当前采集站最新列表，不是豆瓣荐片那种榜单。
- 部分采集站播放地址非 m3u8 或需解析，AVPlayer 可能播不了，换站/换线路试。

## 构建

GitHub Actions macos：XcodeGen 生成工程，未签名 IPA，侧载（AltStore/Sideloadly/Zeus）用自己的 Apple ID 签名。

本地：`brew install xcodegen && xcodegen generate && open MyBox.xcodeproj`
