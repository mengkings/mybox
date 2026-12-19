# mybox 云端转换服务

让 iOS mybox（只支持采集站 type 0/1）用上肥猫/王二小爬虫站中可复刻的站点：
云端把爬虫站转成采集站式 CMS API（home/分类/搜索/详情/播放），iOS 填一个配置地址。

## 实测覆盖（2026-12-19 本地实测通）
- **肥猫┃荐片**（csp_Jianpian，api.ztcgi.com）：首页 118 部/4 分类、搜索、详情多线路、
  播放 m3u8 直链 HTTP 206 可播。搜索为聚合首页数据过滤（上游无公开搜索接口），
  冷门片搜不到时用配置里合并的 19 个采集站搜。
- **王二小┃贱片**（csp_WexAiJianPianGuard）与荐片同源，同一转换接口。
- 配置 `/config.json` 同时合并自用源 19 采集站 + 自有直播，一个地址全有。

## 跑不了的（如实）
- 王二小 97 站全是 Guard 加固（jar 内带 ARM 原生 .so），云端无安卓运行时，无法执行；
  肥猫其余 csp_ JAR 站同理。drpyS/hipy 只能跑 JS/Python 爬虫，跑不了 JAR/Guard。
- 后续可逐个复刻通用协议站（AppQi/AppGet/AppDrama2 等）扩覆盖，或用 JVM+dex2jar
  引擎（如映舟 engine Docker）跑肥猫普通 JAR——需能跑 Docker/Java 的常驻免费云，
  现有舰队没有（见下）。

## 部署（免费不绑卡）
首选 **Cloudflare Workers**（免费、出站不限、常驻）：
1. dash.cloudflare.com 注册/登录（孟伟谷歌账号）→ Workers & Pages → Create Worker
2. 粘贴 `worker.js` 全文 → Deploy，得到 `https://<名>.<账号>.workers.dev`
3. iOS mybox → 我的 → 点播源地址填 `https://<名>.<账号>.workers.dev/config.json`
   → 保存并重新加载 → 首页切「肥猫┃荐片┃云转换」即可看；直播留空（自带）。

备选 `app.py`（纯标准库 WSGI）：本地 `python3 app.py`；
PythonAnywhere 免费版出站只放行白名单、api.ztcgi.com 不在内，**部署了也拉不到上游**；
Render 免费建服务强制绑卡（2026-11-22 实测），按不绑卡规矩不用。
