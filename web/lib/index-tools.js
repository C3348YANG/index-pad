/* Index 创作工作台：图像生成/编辑 + 常用文件格式生成/编辑
 * 独立于聊天模块，只依赖：
 *   window.AndroidChat.postJson / saveFile / openFile / shareFile
 *   IDX.zip / IDX.office / IDX.pptx / IDX.pdf / IDX.image
 */
(function (global) {
  "use strict";
  const IDX = global.IDX = global.IDX || {};
  const $ = function (id) { return document.getElementById(id); };

  const LS_IMG = "comate.tools.image.v1";

  /* ---------------- 小工具 ---------------- */
  let toastTimer = null;
  function toast(msg) {
    const el = $("toast");
    if (!el) return;
    el.textContent = msg;
    el.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.classList.remove("show"); }, 2000);
  }

  function status(el, txt, kind) {
    if (!el) return;
    el.textContent = txt || "";
    el.className = "status-line" + (kind ? " " + kind : "");
  }

  function setBusy(btn, busy, text) {
    if (!btn) return;
    if (busy) {
      btn.dataset.label = btn.dataset.label || btn.innerHTML;
      btn.disabled = true;
      if (text) btn.textContent = text;
    } else {
      btn.disabled = false;
      if (btn.dataset.label) { btn.innerHTML = btn.dataset.label; delete btn.dataset.label; }
    }
  }

  function bridge() { return global.AndroidChat || null; }

  function postJson(url, apiKey, bodyObj) {
    return new Promise(function (resolve, reject) {
      const b = bridge();
      if (!b || !b.postJson) { reject(new Error("当前环境不支持网络请求，请在 App 内使用")); return; }
      const id = "j" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
      const timer = setTimeout(function () {
        delete (global.__jsonWait || {})[id];
        reject(new Error("请求超时（180 秒）"));
      }, 180000);
      global.__jsonWait = global.__jsonWait || {};
      global.__jsonWait[id] = function (ok, text, err) {
        clearTimeout(timer);
        delete global.__jsonWait[id];
        if (ok) resolve(text);
        else reject(new Error(err || "请求失败"));
      };
      try {
        b.postJson(id, url, apiKey || "", JSON.stringify(bodyObj));
      } catch (e) {
        clearTimeout(timer);
        delete global.__jsonWait[id];
        reject(e);
      }
    });
  }

  global.__nativeJson = function (id, ok, text, err) {
    const fn = (global.__jsonWait || {})[id];
    if (fn) fn(!!ok, text || "", err || "");
  };

  /* iOS：WKWebView 消息通道，同步拿不到返回值，只能投递后由 Swift 弹分享面板 */
  function iosBridge() {
    try {
      return (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.index) || null;
    } catch (e) { return null; }
  }

  function saveFile(name, mime, base64) {
    const b = bridge();
    if (b && b.saveFile) {
      try {
        const raw = b.saveFile(name, mime, base64);
        return typeof raw === "string" ? JSON.parse(raw) : (raw || { ok: false, error: "保存失败" });
      } catch (e) {
        return { ok: false, error: (e && e.message) || "保存失败" };
      }
    }
    const h = iosBridge();
    if (h) {
      try {
        h.postMessage({ cmd: "saveFile", args: [String(name || ""), String(mime || ""), String(base64 || "")] });
        return { ok: true, path: "「文件」App / 我的 iPad / Index" };
      } catch (e) {
        return { ok: false, error: (e && e.message) || "保存失败" };
      }
    }
    return { ok: false, error: "当前环境不支持保存文件" };
  }

  function bytesToBase64(bytes) {
    let bin = "";
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
      bin += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
    }
    return btoa(bin);
  }

  function dataUrlToBase64(dataUrl) { return String(dataUrl).split(",")[1] || ""; }

  function stamp() {
    const d = new Date();
    const p = function (n) { return String(n).padStart(2, "0"); };
    return d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + "_" + p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds());
  }

  function safeName(s) {
    return String(s || "Index").replace(/[\\\/:*?"<>|\n\r\t]/g, "_").replace(/\s+/g, " ").trim().slice(0, 60) || "Index";
  }

  /* ---------------- 图像接口配置 ---------------- */
  const IMG_PRESETS = [
    { name: "OpenAI 官方", base: "https://api.openai.com/v1", model: "gpt-image-1", edits: "/images/edits", gen: "/images/generations" },
    { name: "中转/兼容", base: "", model: "gemini-2.5-flash-image", edits: "/images/edits", gen: "/images/generations" },
  ];

  function defaultImgCfg() {
    return {
      base_url: "",
      api_key: "",
      model: "",
      gen_path: "/images/generations",
      edit_path: "/images/edits",
      edit_field: "image",
      use_b64: true,
      size: "1024x1024",
      count: 1
    };
  }

  function loadImgCfg() {
    let c = null;
    try { c = JSON.parse(localStorage.getItem(LS_IMG) || "null"); } catch (e) { c = null; }
    const d = defaultImgCfg();
    if (!c) {
      // 首次：复用聊天里已配置的接口地址与 Key，少填一次
      try {
        const provs = JSON.parse(localStorage.getItem("comate.providers.v1") || "[]");
        const activeId = localStorage.getItem("comate.active.v1");
        const p = (provs || []).find(function (x) { return x.id === activeId; }) || (provs || [])[0];
        if (p) { d.base_url = p.base_url || ""; d.api_key = p.api_key || ""; }
      } catch (e) {}
      return d;
    }
    return Object.assign(d, c);
  }

  function saveImgCfg(c) {
    try { localStorage.setItem(LS_IMG, JSON.stringify(c)); } catch (e) {}
  }

  function joinUrl(base, path) {
    let b = String(base || "").trim();
    let p = String(path || "").trim();
    if (!b) return p;
    b = b.replace(/\/+$/, "");
    if (/\/chat\/completions$/.test(b)) b = b.replace(/\/chat\/completions$/, "");
    if (p && p[0] !== "/") p = "/" + p;
    if (!p) p = "";
    return b + p;
  }

  /* 从各种返回结构里提取图片 */
  function pickImages(json) {
    const out = [];
    function push(u, b64) { if (b64 || u) out.push({ b64: b64 || "", url: u || "" }); }
    const ext = function (o) {
      if (!o || typeof o !== "object") return;
      if (Array.isArray(o)) { o.forEach(ext); return; }
      if (o.b64_json) push("", o.b64_json);
      if (o.url && /^https?:/i.test(o.url)) push(o.url, "");
      if (o.image_url && typeof o.image_url === "object" && o.image_url.url) {
        const u = o.image_url.url;
        if (/^data:/.test(u)) push("", dataUrlToBase64(u));
        else push(u, "");
      }
      if (o.inlineData && o.inlineData.data) push("", o.inlineData.data);
      if (o.image && typeof o.image === "string" && /^data:/.test(o.image)) push("", dataUrlToBase64(o.image));
      ["data", "images", "output", "choices", "candidates", "result", "results"].forEach(function (k) {
        if (o[k]) ext(o[k]);
      });
      if (o.message) ext(o.message);
      if (o.content) ext(o.content);
    };
    ext(json);
    // 去重
    const seen = new Set();
    return out.filter(function (x) {
      const k = x.b64 ? x.b64.slice(0, 64) : x.url;
      if (seen.has(k)) return false;
      seen.add(k);
      return true;
    });
  }

  function imageSrc(item) {
    if (item.b64) return /^data:/.test(item.b64) ? item.b64 : "data:image/png;base64," + item.b64;
    return item.url;
  }

  async function generateImages(prompt, opts) {
    const cfg = loadImgCfg();
    if (!cfg.base_url) throw new Error("请先在图像设置里填写接口地址");
    const isEdit = !!(opts && opts.image);
    const url = joinUrl(cfg.base_url, isEdit ? (cfg.edit_path || "/images/edits") : (cfg.gen_path || "/images/generations"));

    const body = {
      model: cfg.model || undefined,
      prompt: prompt,
      n: (opts && opts.count) || 1,
      size: (opts && opts.size) || cfg.size || "1024x1024"
    };
    if (!body.model) delete body.model;
    if (cfg.use_b64) body.response_format = "b64_json";

    if (isEdit) {
      const field = cfg.edit_field || "image";
      body[field] = opts.image;
      if (field !== "image") body.image = opts.image;
      delete body.n;
      if (opts.count > 1) body.n = opts.count;
    }

    const text = await postJson(url, cfg.api_key, body);
    let json;
    try { json = JSON.parse(text); } catch (e) { throw new Error("接口返回的不是 JSON：" + text.slice(0, 120)); }
    if (json.error) throw new Error(json.error.message || JSON.stringify(json.error).slice(0, 160));
    const items = pickImages(json);
    if (!items.length) throw new Error("接口没有返回图片，检查模型是否支持图像输出");
    return items;
  }

  /* 远程图片 → base64（用于保存与继续编辑） */
  function fetchByNative(url) {
    return new Promise(function (resolve) {
      const b = bridge();
      if (!b || !b.fetchBase64) { resolve(""); return; }
      const id = "f" + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
      const timer = setTimeout(function () { delete waiters[id]; resolve(""); }, 120000);
      const waiters = global.__fetchWait || (global.__fetchWait ={});
      waiters[id] = function (ok, b64) {
        clearTimeout(timer);
        delete waiters[id];
        resolve(ok ? b64 : "");
      };
      try { b.fetchBase64(id, url); } catch (e) { clearTimeout(timer); delete waiters[id]; resolve(""); }
    });
  }

  global.__nativeFetch = function (id, ok, b64) {
    const fn = (global.__fetchWait || {})[id];
    if (fn) fn(!!ok, b64 || "");
  };

  async function toBase64(item) {
    if (item.b64) return item.b64;
    try {
      const resp = await fetch(item.url, { mode: "cors" });
      const blob = await resp.blob();
      const b64 = await new Promise(function (resolve, reject) {
        const fr = new FileReader();
        fr.onload = function () { resolve(String(fr.result).split(",")[1] || ""); };
        fr.onerror = reject;
        fr.readAsDataURL(blob);
      });
      if (b64) return b64;
    } catch (e) {}
    return fetchByNative(item.url);
  }

  /* ================================================================
   *  UI
   * ================================================================ */
  const UI = {
    imgSeg: "gen",
    fileSeg: "new",
    fileType: "docx",
    results: [],
    editSource: "",
    editSourceB64: "",
    editingImg: null,
    editingImgState: null,
    loadedFile: null
  };

  const FILE_TYPES = [
    { id: "docx", label: "Word" },
    { id: "xlsx", label: "Excel" },
    { id: "pptx", label: "PPT" },
    { id: "pdf", label: "PDF" },
    { id: "md", label: "Markdown" },
    { id: "txt", label: "TXT" },
    { id: "csv", label: "CSV" },
    { id: "html", label: "HTML" }
  ];

  const IMG_SIZES = ["1024x1024", "1024x1536", "1536x1024", "512x512", "auto"];
  const IMG_COUNTS = [1, 2, 3, 4];

  function openTools() {
    const t = $("tools");
    if (!t) return;
    t.classList.add("show");
    renderImgCfg();
  }
  function closeTools() { const t = $("tools"); if (t) t.classList.remove("show"); }

  function renderSeg() {
    document.querySelectorAll("#imgSeg [data-seg]").forEach(function (b) {
      b.classList.toggle("on", b.dataset.seg === UI.imgSeg);
    });
    $("imgEditSource").hidden = UI.imgSeg !== "edit";
    document.querySelectorAll("#fileSeg [data-seg]").forEach(function (b) {
      b.classList.toggle("on", b.dataset.seg === UI.fileSeg);
    });
    $("fileNewPane").hidden = UI.fileSeg !== "new";
    $("fileOpenPane").hidden = UI.fileSeg !== "open";
    $("imgGo").textContent = UI.imgSeg === "edit" ? "按参考图生成" : "生成图片";
  }

  function renderSizePills() {
    const cfg = loadImgCfg();
    const box = $("imgSizes");
    if (!box) return;
    box.innerHTML = "";
    IMG_SIZES.forEach(function (s) {
      const b = document.createElement("button");
      b.type = "button";
      b.textContent = s === "auto" ? "自动" : s;
      if (s === cfg.size) b.classList.add("on");
      b.addEventListener("click", function () {
        cfg.size = s; saveImgCfg(cfg); renderSizePills();
      });
      box.appendChild(b);
    });
    const cbox = $("imgCount");
    cbox.innerHTML = "";
    IMG_COUNTS.forEach(function (n) {
      const b = document.createElement("button");
      b.type = "button";
      b.textContent = n + " 张";
      if (n === (cfg.count || 1)) b.classList.add("on");
      b.addEventListener("click", function () {
        cfg.count = n; saveImgCfg(cfg); renderSizePills();
      });
      cbox.appendChild(b);
    });
  }

  function renderImgCfg() {
    const cfg = loadImgCfg();
    ["cfgBase", "cfgKey", "cfgModel", "cfgGen", "cfgEdit", "cfgField"].forEach(function (id) {
      const el = $(id);
      if (!el) return;
      const key = id.replace("cfg", "").toLowerCase();
      const map = { base: "base_url", key: "api_key", model: "model", gen: "gen_path", edit: "edit_path", field: "edit_field" };
      el.value = cfg[map[key]] || "";
    });
    const b64 = $("cfgB64");
    if (b64) b64.checked = cfg.use_b64 !== false;
    renderSizePills();
    const st = $("imgCfgStatus");
    if (st) status(st, cfg.base_url ? ("已配置 · " + (cfg.model || "未填模型")) : "未配置图像接口", cfg.base_url ? "" : "err");
  }

  function readImgCfgForm() {
    const cfg = loadImgCfg();
    cfg.base_url = ($("cfgBase").value || "").trim();
    cfg.api_key = ($("cfgKey").value || "").trim();
    cfg.model = ($("cfgModel").value || "").trim();
    cfg.gen_path = ($("cfgGen").value || "/images/generations").trim();
    cfg.edit_path = ($("cfgEdit").value || "/images/edits").trim();
    cfg.edit_field = ($("cfgField").value || "image").trim();
    cfg.use_b64 = !!$("cfgB64").checked;
    saveImgCfg(cfg);
    renderImgCfg();
    toast("图像接口已保存");
  }

  function renderResults() {
    const box = $("imgResults");
    if (!box) return;
    box.innerHTML = "";
    UI.results.forEach(function (item, i) {
      const card = document.createElement("div");
      card.className = "img-card";
      const img = document.createElement("img");
      img.src = imageSrc(item);
      img.alt = "生成结果 " + (i + 1);
      img.addEventListener("click", function () {
        const zi = $("zoomImg");
        const z = $("zoom");
        if (zi && z) { zi.src = img.src; z.classList.add("show"); }
      });
      const bar = document.createElement("div");
      bar.className = "img-card-bar";
      const bSave = document.createElement("button");
      bSave.type = "button"; bSave.textContent = "保存";
      bSave.addEventListener("click", function () { saveResult(i); });
      const bEdit = document.createElement("button");
      bEdit.type = "button"; bEdit.textContent = "继续编辑";
      bEdit.addEventListener("click", function () { useAsEditSource(i); });
      bar.appendChild(bSave); bar.appendChild(bEdit);
      card.appendChild(img); card.appendChild(bar);
      box.appendChild(card);
    });
  }

  async function saveResult(i) {
    const item = UI.results[i];
    if (!item) return;
    toast("正在保存…");
    const b64 = await toBase64(item);
    if (!b64) { toast("图片下载失败，可长按预览图另存"); return; }
    const r = saveFile("Index_" + stamp() + "_" + (i + 1) + ".png", "image/png", b64);
    if (r && r.ok) toast("已保存到 " + (r.path || "下载/Index"));
    else toast("保存失败：" + ((r && r.error) || "未知错误"));
  }

  async function useAsEditSource(i) {
    const item = UI.results[i];
    if (!item) return;
    const b64 = await toBase64(item);
    if (!b64) { toast("这张图无法载入编辑，试试保存后手动选择"); return; }
    setEditSource("data:image/png;base64," + b64);
    UI.imgSeg = "edit";
    renderSeg();
    toast("已作为参考图，填写提示词后生成");
  }

  function fileToDataUrl(file, maxDim) {
    return IDX.image.load(file).then(function (img) {
      const w = img.naturalWidth || img.width;
      const h = img.naturalHeight || img.height;
      const lim = maxDim || 1536;
      const scale = Math.min(1, lim / Math.max(w, h));
      const cv = document.createElement("canvas");
      cv.width = Math.max(1, Math.round(w * scale));
      cv.height = Math.max(1, Math.round(h * scale));
      const ctx = cv.getContext("2d");
      ctx.fillStyle = "#ffffff";
      ctx.fillRect(0, 0, cv.width, cv.height);
      ctx.drawImage(img, 0, 0, cv.width, cv.height);
      return cv.toDataURL("image/jpeg", 0.9);
    });
  }

  function setEditSource(dataUrl) {
    UI.editSource = dataUrl;
    const box = $("editThumb");
    if (box) {
      box.innerHTML = "";
      const img = document.createElement("img");
      img.src = dataUrl;
      box.appendChild(img);
    }
    const btn = $("editPick");
    if (btn) btn.textContent = "更换参考图";
  }

  async function doGenerate() {
    const prompt = ($("imgPrompt").value || "").trim();
    const cfg = loadImgCfg();
    const btn = $("imgGo");
    const st = $("imgStatus");
    if (!prompt) { toast("先写提示词"); return; }
    if (UI.imgSeg === "edit" && !UI.editSource) { toast("先选择参考图"); return; }

    setBusy(btn, true, "生成中…");
    status(st, "正在请求图像接口，可能需要 10–60 秒…");
    try {
      const items = await generateImages(prompt, {
        image: UI.imgSeg === "edit" ? UI.editSource : "",
        size: cfg.size,
        count: cfg.count || 1
      });
      UI.results = items;
      renderResults();
      status(st, "完成，共 " + items.length + " 张", "ok");
    } catch (e) {
      status(st, (e && e.message) || "生成失败", "err");
    } finally {
      setBusy(btn, false);
    }
  }

  /* ---------------- 文件：生成 ---------------- */
  function renderFileTypes() {
    const box = $("fileTypes");
    if (!box) return;
    box.innerHTML = "";
    FILE_TYPES.forEach(function (t) {
      const b = document.createElement("button");
      b.type = "button";
      b.textContent = t.label;
      if (t.id === UI.fileType) b.classList.add("on");
      b.addEventListener("click", function () {
        UI.fileType = t.id;
        renderFileTypes();
        updateContentTip();
      });
      box.appendChild(b);
    });
    updateContentTip();
  }

  function updateContentTip() {
    const tip = $("fileContentTip");
    if (!tip) return;
    const map = {
      docx: "支持 # 标题、- 列表，自动分页",
      xlsx: "每行一条记录，列用 | 或 Tab 分隔",
      pptx: "用 --- 分页，每页第一行为标题",
      pdf: "支持 # 标题、- 列表，中文正常显示",
      csv: "每行一条记录，列用逗号分隔",
      md: "标准 Markdown",
      txt: "纯文本",
      html: "可直接写 HTML，或写纯文本（自动套用样式）"
    };
    tip.textContent = map[UI.fileType] || "";
  }

  function parseTable(text) {
    const rows = [];
    String(text || "").replace(/\r\n?/g, "\n").split("\n").forEach(function (line) {
      if (!line.trim()) return;
      let cells;
      if (line.indexOf("\t") >= 0) cells = line.split("\t");
      else if (line.indexOf("|") >= 0) cells = line.split("|").map(function (c) { return c.trim(); }).filter(function (c, i, a) {
        return !(c === "" && (i === 0 || i === a.length - 1));
      });
      else cells = line.split(",");
      rows.push(cells.map(function (c) {
        const t = String(c).trim();
        if (/^-?\d+(\.\d+)?$/.test(t)) return Number(t);
        return t;
      }));
    });
    return rows;
  }

  function parseSlides(text) {
    const blocks = String(text || "").replace(/\r\n?/g, "\n").split(/^---+\s*$/m);
    return blocks.filter(function (b) { return b.trim(); }).map(function (b) {
      const lines = b.split("\n").map(function (l) { return l.trim(); }).filter(function (l) { return l !== ""; });
      if (!lines.length) return { title: "新的一页", lines: [] };
      return { title: lines[0].replace(/^#+\s*/, ""), lines: lines.slice(1).map(function (l) { return l.replace(/^[-*+]\s+/, "• "); }) };
    });
  }

  function htmlDoc(title, body) {
    const esc = IDX.office.esc;
    if (/<[a-z][\s\S]*>/i.test(body)) {
      return "<!DOCTYPE html>\n<html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
        "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" +
        "<title>" + esc(title) + "</title><style>body{font-family:-apple-system,'PingFang SC','Microsoft YaHei',sans-serif;max-width:820px;margin:32px auto;padding:0 18px;line-height:1.75;color:#1f2937}h1,h2,h3{line-height:1.35}img{max-width:100%}</style></head>" +
        "<body>" + body + "</body></html>";
    }
    const lines = body.split("\n").map(function (l) { return "<p>" + esc(l) + "</p>"; }).join("\n");
    return "<!DOCTYPE html>\n<html lang=\"zh-CN\"><head><meta charset=\"utf-8\">" +
      "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">" +
      "<title>" + esc(title) + "</title><style>body{font-family:-apple-system,'PingFang SC','Microsoft YaHei',sans-serif;max-width:820px;margin:32px auto;padding:0 18px;line-height:1.75;color:#1f2937}</style></head>" +
      "<body><h1>" + esc(title) + "</h1>" + lines + "</body></html>";
  }

  /* 生成文件 → { name, mime, bytes|text } */
  async function buildFile(type, baseName, title, content) {
    const nameBase = safeName(baseName || title || "Index");
    if (type === "docx") {
      return { name: nameBase + ".docx", mime: "application/vnd.openxmlformats-officedocument.wordprocessingml.document", bytes: IDX.office.docx.build(title, content) };
    }
    if (type === "xlsx") {
      const rows = parseTable(content);
      return { name: nameBase + ".xlsx", mime: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", bytes: IDX.office.xlsx.build(title || "Sheet1", rows) };
    }
    if (type === "pptx") {
      const slides = parseSlides(content);
      if (title) slides.unshift({ title: title, lines: [] });
      return { name: nameBase + ".pptx", mime: "application/vnd.openxmlformats-officedocument.presentationml.presentation", bytes: IDX.pptx.build(title || "Index 演示文稿", slides) };
    }
    if (type === "pdf") {
      return { name: nameBase + ".pdf", mime: "application/pdf", bytes: await IDX.pdf.fromMarkdown(title, content) };
    }
    if (type === "html") {
      return { name: nameBase + ".html", mime: "text/html", text: htmlDoc(title || nameBase, content) };
    }
    if (type === "csv") {
      return { name: nameBase + ".csv", mime: "text/csv", text: content };
    }
    if (type === "md") {
      return { name: nameBase + ".md", mime: "text/markdown", text: content };
    }
    return { name: nameBase + ".txt", mime: "text/plain", text: content };
  }

  async function saveBuilt(f) {
    if (f.text != null) {
      const b64 = bytesToBase64(new TextEncoder().encode(f.text));
      return saveFile(f.name, f.mime + "; charset=utf-8", b64);
    }
    return saveFile(f.name, f.mime, bytesToBase64(f.bytes));
  }

  async function doMakeFile() {
    const btn = $("fileMake");
    const st = $("fileStatus");
    const title = ($("fileTitle").value || "").trim();
    const content = $("fileContent").value || "";
    const base = ($("fileName").value || "").trim() || title;
    if (!content.trim()) { toast("内容不能为空"); return; }
    setBusy(btn, true, "生成中…");
    status(st, "正在打包文件…");
    try {
      const f = await buildFile(UI.fileType, base, title, content);
      const r = await saveBuilt(f);
      if (r && r.ok) {
        status(st, "已保存：" + f.name, "ok");
        showSaved(r, f.name);
      } else {
        status(st, "保存失败：" + ((r && r.error) || "未知错误"), "err");
      }
    } catch (e) {
      status(st, (e && e.message) || "生成失败", "err");
    } finally {
      setBusy(btn, false);
    }
  }

  function showSaved(r, name, boxId) {
    const box = $(boxId || "fileSaved");
    if (!box) return;
    box.innerHTML = "";
    const line = document.createElement("div");
    line.textContent = "文件：" + name + (r.path ? "（" + r.path + "）" : "");
    box.appendChild(line);
    if (r.uri) {
      const row = document.createElement("div");
      row.className = "preset-row";
      const bOpen = document.createElement("button");
      bOpen.type = "button"; bOpen.textContent = "打开";
      bOpen.addEventListener("click", function () {
        try {
          const b = bridge();
          if (b && b.openFile) b.openFile(r.uri);
          else { const h = iosBridge(); if (h) h.postMessage({ cmd: "openFile", args: [String(r.path || "")] }); }
        } catch (e) { toast("打开失败"); }
      });
      const bShare = document.createElement("button");
      bShare.type = "button"; bShare.textContent = "分享";
      bShare.addEventListener("click", function () {
        try {
          const b = bridge();
          if (b && b.shareFile) b.shareFile(r.uri);
          else { const h = iosBridge(); if (h) h.postMessage({ cmd: "shareFile", args: [String(r.path || "")] }); }
        } catch (e) { toast("分享失败"); }
      });
      row.appendChild(bOpen); row.appendChild(bShare);
      box.appendChild(row);
    }
  }

  /* ---------------- 文件：编辑已有 ---------------- */
  function extOf(name) {
    const m = String(name || "").toLowerCase().match(/\.([a-z0-9]+)$/);
    return m ? m[1] : "";
  }

  function readAsText(file) {
    if (file.text) return file.text();
    return new Promise(function (resolve, reject) {
      const fr = new FileReader();
      fr.onload = function () { resolve(String(fr.result || "")); };
      fr.onerror = reject;
      fr.readAsText(file, "utf-8");
    });
  }

  async function handlePickedFile(file) {
    const st = $("fileOpenStatus");
    const name = file.name || "file";
    const ext = extOf(name);

    if (/^(png|jpe?g|webp|gif|bmp|heic|heif|avif)$/.test(ext)) {
      const url = URL.createObjectURL(file);
      try {
        const img = await IDX.image.load(url);
        UI.editingImg = img;
        UI.editingImgState = IDX.image.defaultState();
        UI.loadedFile = null;
        $("fileEditor").hidden = true;
        $("imgEditPane").hidden = false;
        $("fileEditName").value = name.replace(/\.[^.]+$/, "") + "_编辑";
        renderImgEditor();
        status(st, "已载入图片：" + name, "ok");
      } catch (e) {
        status(st, "图片载入失败", "err");
      }
      return;
    }

    if (ext === "pdf") {
      status(st, "PDF 暂不支持内容编辑，可用「新建」重新生成", "err");
      return;
    }

    if (ext === "docx" || ext === "xlsx" || ext === "pptx") {
      status(st, "正在解析 " + ext.toUpperCase() + "…");
      try {
        const buf = await file.arrayBuffer();
        const zip = await IDX.zip.read(buf);
        let text = "";
        if (ext === "docx") text = IDX.office.docx.parseText(zip);
        else if (ext === "xlsx") {
          const rows = IDX.office.xlsx.parseRows(zip);
          text = rows.map(function (r) { return r.join(" | "); }).join("\n");
        } else {
          const slides = IDX.pptx.parse(zip);
          text = slides.map(function (s) {
            return s.title + (s.lines.length ? "\n" + s.lines.join("\n") : "");
          }).join("\n---\n");
        }
        UI.loadedFile = { type: ext, name: name };
        UI.fileType = ext;
        $("imgEditPane").hidden = true;
        $("fileEditor").hidden = false;
        $("fileEditName").value = name.replace(/\.[^.]+$/, "");
        $("fileEditContent").value = text;
        $("fileEditTip").textContent = "保存时会重排为简洁版式，原文件不受影响";
        renderFileTypes();
        status(st, "已载入 " + name + "，可直接修改后另存", "ok");
      } catch (e) {
        status(st, "解析失败：" + ((e && e.message) || "文件可能是加密或旧格式"), "err");
      }
      return;
    }

    if (/^(txt|md|markdown|csv|tsv|json|html?|xml|ya?ml|js|css|py|java|kt|c|cpp|h|log|ini|conf|toml)$/.test(ext)) {
      try {
        const text = await readAsText(file);
        UI.loadedFile = { type: ext === "markdown" ? "md" : ext, name: name };
        UI.fileType = UI.loadedFile.type;
        $("imgEditPane").hidden = true;
        $("fileEditor").hidden = false;
        $("fileEditName").value = name.replace(/\.[^.]+$/, "");
        $("fileEditContent").value = text;
        $("fileEditTip").textContent = "纯文本文件，内容原样保存";
        status(st, "已载入 " + name, "ok");
      } catch (e) {
        status(st, "读取失败", "err");
      }
      return;
    }

    status(st, "暂不支持该格式：" + (ext || "未知"), "err");
  }

  async function doSaveEdited() {
    const btn = $("fileSaveAs");
    const st = $("fileStatus");
    const name = ($("fileEditName").value || "").trim() || "Index";
    const content = $("fileEditContent").value || "";
    const type = (UI.loadedFile && UI.loadedFile.type) || UI.fileType || "txt";
    setBusy(btn, true, "保存中…");
    try {
      const map = { markdown: "md", json: "txt", yml: "txt", yaml: "txt", toml: "txt", ini: "txt", conf: "txt", log: "txt" };
      const t = map[type] || type;
      const supported = ["docx", "xlsx", "pptx", "pdf", "md", "txt", "csv", "html"];
      if (supported.indexOf(t) < 0) {
        const f = { name: safeName(name) + "." + t, mime: "text/plain", text: content };
        const r = await saveBuilt(f);
        if (r && r.ok) { status(st, "已保存：" + f.name, "ok"); showSaved(r, f.name); }
        else status(st, "保存失败：" + ((r && r.error) || ""), "err");
        return;
      }
      const f = await buildFile(t, name, ($("fileTitle") && $("fileTitle").value || "").trim(), content);
      const r = await saveBuilt(f);
      if (r && r.ok) { status(st, "已保存：" + f.name, "ok"); showSaved(r, f.name); }
      else status(st, "保存失败：" + ((r && r.error) || "未知错误"), "err");
    } catch (e) {
      status(st, (e && e.message) || "保存失败", "err");
    } finally {
      setBusy(btn, false);
    }
  }

  /* ---------------- 图片编辑器 ---------------- */
  function renderImgEditor() {
    if (!UI.editingImg) return;
    const canvas = IDX.image.render(UI.editingImg, UI.editingImgState);
    const host = $("imgEditCanvas");
    if (!host) return;
    // 用最大 900px 的预览尺寸，避免大图卡顿
    const maxW = Math.min(900, Math.max(320, window.innerWidth - 56));
    const scale = Math.min(1, maxW / canvas.width);
    host.width = Math.round(canvas.width * scale);
    host.height = Math.round(canvas.height * scale);
    const ctx = host.getContext("2d");
    ctx.clearRect(0, 0, host.width, host.height);
    ctx.drawImage(canvas, 0, 0, host.width, host.height);
    UI._preview = canvas;
  }

  function bindImgEditor() {
    const upd = function () { renderImgEditor(); };
    const stt = function () { return UI.editingImgState; };

    document.querySelectorAll("#imgRatioRow [data-ratio]").forEach(function (b) {
      b.addEventListener("click", function () {
        const st = stt();
        if (!st) return;
        st.ratio = b.dataset.ratio;
        document.querySelectorAll("#imgRatioRow [data-ratio]").forEach(function (x) { x.classList.toggle("on", x === b); });
        upd();
      });
    });

    const ops = {
      rotL: function (st) { st.rotate = (st.rotate + 270) % 360; },
      rotR: function (st) { st.rotate = (st.rotate + 90) % 360; },
      flipH: function (st) { st.flipH = !st.flipH; },
      flipV: function (st) { st.flipV = !st.flipV; },
      reset: function (st) {
        const q = st.quality;
        Object.assign(st, IDX.image.defaultState());
        st.quality = q;
        document.querySelectorAll("#imgRatioRow [data-ratio]").forEach(function (x) { x.classList.toggle("on", x.dataset.ratio === "free"); });
      }
    };
    Object.keys(ops).forEach(function (k) {
      const el = $("imgOp_" + k);
      if (el) el.addEventListener("click", function () { const st = stt(); if (!st) return; ops[k](st); upd(); });
    });

    ["brightness", "contrast", "saturate"].forEach(function (k) {
      const el = $("img_" + k);
      if (!el) return;
      el.addEventListener("input", function () {
        const st = stt();
        if (!st) return;
        st[k] = Number(el.value);
        const label = $("img_" + k + "_v");
        if (label) label.textContent = (el.value > 0 ? "+" : "") + el.value;
        upd();
      });
    });

    ["imgText", "imgTextPos", "imgTextColor", "imgTextSize"].forEach(function (id) {
      const el = $(id);
      if (!el) return;
      const apply = function () {
        const st = stt();
        if (!st) return;
        if (id === "imgText") st.text = el.value;
        if (id === "imgTextPos") st.textPos = el.value;
        if (id === "imgTextColor") st.textColor = el.value;
        if (id === "imgTextSize") {
          st.textSize = Number(el.value) / 100;
          const lb = $("imgTextSize_v");
          if (lb) lb.textContent = el.value + "%";
        }
        upd();
      };
      el.addEventListener("input", apply);
      el.addEventListener("change", apply);
    });

    const bSave = $("imgSave");
    if (bSave) bSave.addEventListener("click", async function () {
      if (!UI.editingImg || !UI.editingImgState) return;
      const fmt = ($("imgSaveFmt") && $("imgSaveFmt").value) || "png";
      const mime = fmt === "jpg" ? "image/jpeg" : "image/png";
      const cv = IDX.image.render(UI.editingImg, UI.editingImgState);
      const dataUrl = cv.toDataURL(mime, 0.92);
      const name = safeName(($("imgEditName") && $("imgEditName").value) || "Index_编辑") + "." + fmt;
      const r = saveFile(name, mime, dataUrlToBase64(dataUrl));
      const el = $("imgEditStatus");
      if (r && r.ok) { status(el, "已保存：" + name, "ok"); showSaved(r, name, "imgSavedBox"); }
      else status(el, "保存失败：" + ((r && r.error) || ""), "err");
    });
  }

  /* ---------------- 事件绑定 ---------------- */
  function init() {
    const btnTools = $("btnTools");
    if (btnTools) btnTools.addEventListener("click", openTools);

    document.querySelectorAll(".tools-tabs [data-ttab]").forEach(function (b) {
      b.addEventListener("click", function () {
        document.querySelectorAll(".tools-tabs [data-ttab]").forEach(function (x) { x.classList.toggle("on", x === b); });
        $("tpaneImage").hidden = b.dataset.ttab !== "image";
        $("tpaneFile").hidden = b.dataset.ttab !== "file";
      });
    });
    const btnClose = $("toolsClose");
    if (btnClose) btnClose.addEventListener("click", closeTools);

    document.querySelectorAll("#imgSeg [data-seg]").forEach(function (b) {
      b.addEventListener("click", function () { UI.imgSeg = b.dataset.seg; renderSeg(); });
    });
    document.querySelectorAll("#fileSeg [data-seg]").forEach(function (b) {
      b.addEventListener("click", function () { UI.fileSeg = b.dataset.seg; renderSeg(); });
    });

    const imgGo = $("imgGo");
    if (imgGo) imgGo.addEventListener("click", doGenerate);

    const editPick = $("editPick");
    const toolPicker = $("toolFilePicker");
    let pickMode = "";
    if (editPick) editPick.addEventListener("click", function () {
      pickMode = "image";
      toolPicker.accept = "image/*";
      toolPicker.value = "";
      toolPicker.click();
    });
    const filePick = $("filePick");
    if (filePick) filePick.addEventListener("click", function () {
      pickMode = "file";
      toolPicker.accept = ".docx,.xlsx,.pptx,.pdf,.txt,.md,.markdown,.csv,.tsv,.json,.html,.htm,.xml,.yml,.yaml,.js,.css,.py,.java,.log,.ini,.conf,.toml,image/*";
      toolPicker.value = "";
      toolPicker.click();
    });
    if (toolPicker) toolPicker.addEventListener("change", function (e) {
      const f = e.target.files && e.target.files[0];
      e.target.value = "";
      if (!f) return;
      if (pickMode === "image") {
        fileToDataUrl(f, 1536).then(function (dataUrl) {
          setEditSource(dataUrl);
          toast("已选择参考图");
        }).catch(function () { toast("图片载入失败"); });
      } else {
        handlePickedFile(f);
      }
    });

    const fileMake = $("fileMake");
    if (fileMake) fileMake.addEventListener("click", doMakeFile);
    const saveAs = $("fileSaveAs");
    if (saveAs) saveAs.addEventListener("click", doSaveEdited);

    const cfgToggle = $("imgCfgToggle");
    if (cfgToggle) cfgToggle.addEventListener("click", function () {
      const box = $("imgCfgBox");
      box.hidden = !box.hidden;
    });
    const cfgSave = $("imgCfgSave");
    if (cfgSave) cfgSave.addEventListener("click", readImgCfgForm);

    document.querySelectorAll("#imgCfgPresets [data-preset]").forEach(function (b) {
      b.addEventListener("click", function () {
        const i = Number(b.dataset.preset);
        const p = IMG_PRESETS[i];
        if (!p) return;
        $("cfgBase").value = p.base || $("cfgBase").value;
        $("cfgModel").value = p.model || "";
        $("cfgGen").value = p.gen;
        $("cfgEdit").value = p.edits;
      });
    });

    const back = $("toolsBack");
    if (back) back.addEventListener("click", function () {
      $("imgEditPane").hidden = true;
      UI.editingImg = null;
      UI.editingImgState = null;
      if (UI.loadedFile) $("fileEditor").hidden = false;
    });

    renderSeg();
    renderFileTypes();
    renderImgCfg();
    bindImgEditor();
  }

  IDX.tools = {
    init: init,
    open: openTools,
    close: closeTools,
    saveFile: saveFile,
    postJson: postJson,
    buildFile: buildFile,
    generateImages: generateImages
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})(window);
