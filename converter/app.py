#!/usr/bin/env python3
"""mybox 云端转换服务：把肥猫/王二小爬虫站中可复刻的站点转成采集站式 CMS API，
供 iOS mybox（只支持 type 0/1）填入使用。纯标准库，WSGI 兼容 PythonAnywhere，
也可直接 `python3 app.py` 本地运行。

覆盖范围（实测为准，见 README）：
- 荐片/贱片（肥猫 csp_Jianpian / 王二小 csp_WexAiJianPianGuard 同源 api.ztcgi.com）
  首页/分类/详情/播放直链全通；搜索为聚合首页数据过滤（上游无公开搜索接口）。
- 其余 JAR/Guard 站（王二小 97 站全为 Guard 原生 .so 加固、肥猫其余 csp_ JAR）
  云端无安卓运行时，跑不了，不伪装可用。
- 配置接口同时合并自用源 19 个采集站 + 自有直播，iOS 填一个地址全有。
"""
import json, os, re, time, urllib.parse, urllib.request
from wsgiref.simple_server import make_server

UA = "Mozilla/5.0 (Linux; Android 11; MI 9) AppleWebKit/537.36 Chrome/137 Mobile Safari/537.36"
JP = "https://api.ztcgi.com"
SELF_CONFIG = "https://cdn.jsdelivr.net/gh/mengkings/mybox-source@main/config.json"
_cache = {}

def fetch(url, ttl=300):
    now = time.time()
    if url in _cache and now - _cache[url][0] < ttl:
        return _cache[url][1]
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        data = r.read().decode("utf-8", "ignore")
    _cache[url] = (now, data)
    return data

def fetch_json(url, ttl=300):
    return json.loads(fetch(url, ttl))

def img_domain():
    try:
        d = fetch_json(f"{JP}/api/resourceDomainConfig", 3600)["data"]["imgDomain"]
        return "https://" + d.split(",")[0].strip()
    except Exception:
        return "https://img.cqkgy.com"

def vod(item, detail=False):
    pic = item.get("tvimg") or item.get("path") or item.get("thumbnail") or ""
    if pic and not pic.startswith("http"):
        pic = img_domain() + pic
    v = {
        "vod_id": item.get("id"), "vod_name": item.get("title", ""),
        "vod_pic": pic, "vod_remarks": item.get("mask") or (f"评分{item['score']}" if item.get("score") else ""),
        "vod_year": str(item.get("year") or ""), "vod_area": "",
        "type_name": "", "vod_content": item.get("description", "") or "",
        "vod_actor": "", "vod_director": "",
        "vod_play_from": "", "vod_play_url": "",
    }
    if detail:
        froms, groups = [], []
        for src in item.get("source_list_source") or []:
            eps = []
            for i, s in enumerate(src.get("source_list") or []):
                u = (s.get("url") or "").strip()
                if u.startswith("http"):
                    eps.append(f"{s.get('name') or ('第'+str(i+1)+'集')}${u}")
            if eps:
                froms.append(src.get("name") or "线路")
                groups.append("#".join(eps))
        # m3u8 线路排前，AVPlayer 直播
        order = sorted(range(len(groups)), key=lambda i: ".m3u8" not in groups[i])
        v["vod_play_from"] = "$$$".join(froms[i] for i in order)
        v["vod_play_url"] = "$$$".join(groups[i] for i in order)
        actors = item.get("actors") or item.get("actor") or []
        if isinstance(actors, list):
            v["vod_actor"] = " ".join(a.get("name", "") if isinstance(a, dict) else str(a) for a in actors)
    return v

# 荐片分类：category_id 1电影 2剧集 3综艺 4动漫（dyTag/list 实测结构兼容）
CATS = [("1", "电影"), ("2", "电视剧"), ("3", "综艺"), ("4", "动漫")]

def jp_home(type_id, page):
    cid = type_id if type_id in dict(CATS) else "1"
    data = fetch_json(f"{JP}/api/dyTag/hand_data?category_id={cid}").get("data") or {}
    items, seen = [], set()
    for lst in data.values():
        for it in lst or []:
            if it.get("id") not in seen:
                seen.add(it.get("id")); items.append(it)
    per = 30
    chunk = items[(page - 1) * per: page * per]
    return {"code": 1, "msg": "ok", "page": page, "pagecount": max(1, (len(items) + per - 1) // per),
            "limit": per, "total": len(items),
            "class": [{"type_id": int(k), "type_name": v} for k, v in CATS],
            "list": [vod(i) for i in chunk]}

def jp_detail(vid):
    d = fetch_json(f"{JP}/api/video/detailv2?id={urllib.parse.quote(str(vid))}", 600).get("data") or {}
    return {"code": 1, "msg": "ok", "list": [vod(d, detail=True)] if d else []}

def jp_search(kw):
    out, seen = [], set()
    for cid, _ in CATS:
        try:
            data = fetch_json(f"{JP}/api/dyTag/hand_data?category_id={cid}").get("data") or {}
        except Exception:
            continue
        for lst in data.values():
            for it in lst or []:
                if kw in (it.get("title") or "") and it.get("id") not in seen:
                    seen.add(it.get("id")); out.append(vod(it))
    return {"code": 1, "msg": "ok", "list": out}

def config(base):
    sites = [
        {"key": "jp_feimao", "name": "肥猫┃荐片┃云转换", "type": 1, "api": f"{base}/cms/jianpian", "searchable": 1, "quickSearch": 1},
        {"key": "jp_wex", "name": "王二小┃贱片┃云转换", "type": 1, "api": f"{base}/cms/jianpian", "searchable": 1, "quickSearch": 1},
    ]
    lives = []
    try:
        self_cfg = fetch_json(SELF_CONFIG, 1800)
        sites += [s for s in self_cfg.get("sites", []) if s.get("type") in (0, 1)]
        lives = self_cfg.get("lives", [])
    except Exception:
        pass
    return {"sites": sites, "lives": lives}

def application(environ, start_response):
    path = environ.get("PATH_INFO", "/")
    q = dict(urllib.parse.parse_qsl(environ.get("QUERY_STRING", "")))
    base = f"{environ.get('wsgi.url_scheme','https')}://{environ.get('HTTP_HOST','localhost')}"
    try:
        if path in ("/", "/health"):
            body = {"ok": True, "service": "mybox-converter",
                    "config": f"{base}/config.json",
                    "sites": ["肥猫荐片", "王二小贱片(同源)"],
                    "note": "JAR/Guard 爬虫站云端无安卓运行时跑不了，覆盖范围见 README"}
        elif path == "/config.json":
            body = config(base)
        elif path == "/cms/jianpian":
            if q.get("ids"):
                body = jp_detail(q["ids"].split(",")[0])
            elif q.get("wd"):
                body = jp_search(q["wd"])
            else:
                body = jp_home(q.get("t", "1"), int(q.get("pg", "1") or 1))
        else:
            start_response("404 Not Found", [("Content-Type", "application/json")])
            return [b'{"code":0,"msg":"not found"}']
        payload = json.dumps(body, ensure_ascii=False).encode()
        start_response("200 OK", [("Content-Type", "application/json; charset=utf-8"),
                                   ("Access-Control-Allow-Origin", "*")])
        return [payload]
    except Exception as e:
        payload = json.dumps({"code": 0, "msg": str(e), "list": []}, ensure_ascii=False).encode()
        start_response("200 OK", [("Content-Type", "application/json; charset=utf-8")])
        return [payload]

if __name__ == "__main__":
    port = int(os.environ.get("PORT", "5758"))
    print(f"mybox-converter on :{port}  config=http://127.0.0.1:{port}/config.json")
    make_server("0.0.0.0", port, application).serve_forever()
