// mybox 云端转换服务 Cloudflare Worker 版（免费免绑卡、出站不限，首选部署）
// 部署：dash.cloudflare.com → Workers → Create → 粘贴本文件 → Deploy
// iOS mybox 点播源填：https://<worker名>.<账号>.workers.dev/config.json
const JP = "https://api.ztcgi.com";
const SELF = "https://cdn.jsdelivr.net/gh/mengkings/mybox-source@main/config.json";
const UA = "Mozilla/5.0 (Linux; Android 11; MI 9) AppleWebKit/537.36 Chrome/137 Mobile Safari/537.36";
const CATS = [["1","电影"],["2","电视剧"],["3","综艺"],["4","动漫"]];
const cache = new Map();

async function fj(url, ttl = 300) {
  const hit = cache.get(url);
  if (hit && Date.now() - hit.t < ttl * 1000) return hit.d;
  const r = await fetch(url, { headers: { "User-Agent": UA, Accept: "application/json" } });
  const d = await r.json();
  cache.set(url, { t: Date.now(), d });
  return d;
}
async function imgDomain() {
  try { return "https://" + (await fj(`${JP}/api/resourceDomainConfig`, 3600)).data.imgDomain.split(",")[0].trim(); }
  catch { return "https://img.cqkgy.com"; }
}
async function vod(it, detail = false, base = "") {
  let pic = it.tvimg || it.path || it.thumbnail || "";
  if (pic && !pic.startsWith("http")) pic = (await imgDomain()) + pic;
  const v = { vod_id: it.id, vod_name: it.title || "", vod_pic: pic,
    vod_remarks: it.mask || (it.score ? `评分${it.score}` : ""), vod_year: String(it.year || ""),
    vod_area: "", type_name: "", vod_content: it.description || "", vod_actor: "", vod_director: "",
    vod_play_from: "", vod_play_url: "" };
  if (detail) {
    const froms = [], groups = [];
    for (const src of it.source_list_source || []) {
      const eps = (src.source_list || []).map((s, i) => {
        let u = s.url || "";
        if (!u.startsWith("http")) return null;
        // 分享页 AVPlayer 播不了（403），改走本服务 /parse 提取 m3u8
        if (u.includes("/share/") && base) u = `${base}/parse?url=${encodeURIComponent(u)}`;
        return `${s.name || "第" + (i + 1) + "集"}$${u}`;
      }).filter(Boolean);
      if (eps.length) { froms.push(src.name || "线路"); groups.push(eps.join("#")); }
    }
    const order = groups.map((g, i) => i).sort((a, b) => groups[a].includes(".m3u8") ? -1 : 1);
    v.vod_play_from = order.map(i => froms[i]).join("$$$");
    v.vod_play_url = order.map(i => groups[i]).join("$$$");
  }
  return v;
}
async function home(t, pg) {
  const cid = CATS.some(c => c[0] === t) ? t : "1";
  const data = (await fj(`${JP}/api/dyTag/hand_data?category_id=${cid}`)).data || {};
  const seen = new Set(), items = [];
  for (const lst of Object.values(data)) for (const it of lst || [])
    if (!seen.has(it.id)) { seen.add(it.id); items.push(it); }
  const per = 30, chunk = items.slice((pg - 1) * per, pg * per);
  return { code: 1, msg: "ok", page: pg, pagecount: Math.max(1, Math.ceil(items.length / per)),
    limit: per, total: items.length,
    class: CATS.map(([k, v]) => ({ type_id: Number(k), type_name: v })),
    list: await Promise.all(chunk.map(i => vod(i))) };
}
async function search(kw) {
  const seen = new Set(), out = [];
  for (const [cid] of CATS) {
    try {
      const data = (await fj(`${JP}/api/dyTag/hand_data?category_id=${cid}`)).data || {};
      for (const lst of Object.values(data)) for (const it of lst || [])
        if ((it.title || "").includes(kw) && !seen.has(it.id)) { seen.add(it.id); out.push(await vod(it)); }
    } catch {}
  }
  return { code: 1, msg: "ok", list: out };
}
export default {
  async fetch(req) {
    const url = new URL(req.url), q = url.searchParams, base = url.origin;
    const json = o => new Response(JSON.stringify(o),
      { headers: { "Content-Type": "application/json; charset=utf-8", "Access-Control-Allow-Origin": "*" } });
    try {
      if (url.pathname === "/" || url.pathname === "/health")
        return json({ ok: true, service: "mybox-converter", config: `${base}/config.json` });
      if (url.pathname === "/config.json") {
        const jp = [
          { key: "jp_feimao", name: "肥猫┃荐片┃云转换", type: 1, api: `${base}/cms/jianpian`, searchable: 1, quickSearch: 1 },
          { key: "jp_wex", name: "王二小┃贱片┃云转换", type: 1, api: `${base}/cms/jianpian`, searchable: 1, quickSearch: 1 }];
        let sites = [], lives = [];
        try {
          const self = await fj(SELF, 1800);
          const pref = ["百度", "红牛", "360", "茅台", "量子"];
          const coll = (self.sites || []).filter(s => s.type === 0 || s.type === 1)
            .sort((a, b) => {
              const ia = pref.findIndex(p => (a.name || "").includes(p));
              const ib = pref.findIndex(p => (b.name || "").includes(p));
              return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib);
            });
          // 验通采集站排前作默认，云转换荐片随后
          sites = [...coll, ...jp];
          lives = self.lives || [];
        } catch { sites = jp; }
        return json({ sites, lives });
      }
      if (url.pathname === "/cms/jianpian") {
        if (q.get("ids")) {
          const d = (await fj(`${JP}/api/video/detailv2?id=${encodeURIComponent(q.get("ids").split(",")[0])}`, 600)).data;
          return json({ code: 1, msg: "ok", list: d ? [await vod(d, true, base)] : [] });
        }
        if (q.get("wd")) return json(await search(q.get("wd")));
        return json(await home(q.get("t") || "1", Number(q.get("pg") || 1)));
      }
      if (url.pathname === "/parse") {
        const target = q.get("url") || "";
        if (!/^https?:\/\//.test(target)) return json({ code: 0, msg: "bad url" });
        const r = await fetch(target, { headers: { "User-Agent": UA,
          Referer: new URL(target).origin + "/", Accept: "text/html,*/*" }, redirect: "follow" });
        const text = (await r.text()).replace(/\\\//g, "/");
        const m = text.match(/https?:\/\/[^"'\s<>]+?\.m3u8[^"'\s<>]*/i)
          || text.match(/["']([^"']+?\.m3u8[^"']*)["']/i);
        if (!m) return new Response("parse failed: " + r.status,
          { status: 502, headers: { "Access-Control-Allow-Origin": "*" } });
        let m3u8 = (m[1] || m[0]).replace(/^["']|["']$/g, "");
        if (!m3u8.startsWith("http")) m3u8 = new URL(m3u8, target).href;
        return Response.redirect(m3u8, 302);
      }
      return json({ code: 0, msg: "not found" });
    } catch (e) { return json({ code: 0, msg: String(e), list: [] }); }
  }
};
