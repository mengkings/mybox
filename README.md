# mybox

孟伟（GitHub: mengkings）维护的 Android TV 视频播放器空壳。

- 包名：`com.mengwei.mybox`，版本 1.0.0
- 默认不内置任何影视内容、直播频道或接口；点播源与直播源由用户自行添加
  （首页「接口」/ 设置 → 点播接口、直播接口，支持扫码配对填写）
- 目标设备：Android TV / 电视盒子（安卓 9.0 可装，minSdk 24）

## 构建

```bash
./gradlew :app:assembleRelease -PMYBOX_TV_BUILD=true -PMYBOX_ABI=arm64-v8a
./gradlew :app:assembleRelease -PMYBOX_TV_BUILD=true -PMYBOX_ABI=armeabi-v7a
```

产物为未签名 APK，签名在本地完成，密钥不进仓库。

## 上游与许可证

本项目基于开源项目 CatTV（cx342662/CatTV）的 TV 版源码二次开发，
其上游为 AVBox（XiaochangXu/AVBox）与 TVBoxOS（q215613905/TVBoxOS）。
遵循 AGPL-3.0 许可证，详见 LICENSE 与 NOTICE.md。
