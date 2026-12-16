/* Index 离线图片编辑：旋转 / 翻转 / 裁剪 / 亮度对比度饱和度 / 文字水印 */
(function (global) {
  "use strict";
  const IDX = global.IDX = global.IDX || {};

  function load(src) {
    return new Promise(function (resolve, reject) {
      const img = new Image();
      img.onload = function () { resolve(img); };
      img.onerror = function () { reject(new Error("图片解码失败")); };
      if (typeof src === "string") {
        img.src = src;
      } else {
        const url = URL.createObjectURL(src);
        img.onload = function () { URL.revokeObjectURL(url); resolve(img); };
        img.src = url;
      }
    });
  }

  function defaultState() {
    return {
      rotate: 0,
      flipH: false,
      flipV: false,
      ratio: "free",
      brightness: 0,
      contrast: 0,
      saturate: 0,
      text: "",
      textPos: "bottom",
      textColor: "#ffffff",
      textSize: 0.05,
      quality: 0.92
    };
  }

  const RATIOS = {
    "free": 0,
    "1:1": 1,
    "4:3": 4 / 3,
    "3:4": 3 / 4,
    "16:9": 16 / 9,
    "9:16": 9 / 16
  };

  function drawText(ctx, w, h, st) {
    const text = String(st.text || "").trim();
    if (!text) return;
    const size = Math.max(12, Math.round(Math.min(w, h) * (st.textSize || 0.05)));
    ctx.save();
    ctx.font = '600 ' + size + 'px "PingFang SC","Microsoft YaHei",sans-serif';
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    const lines = text.split("\n");
    const lh = size * 1.32;
    let cy;
    if (st.textPos === "top") cy = size * 1.2;
    else if (st.textPos === "center") cy = h / 2 - (lines.length - 1) * lh / 2;
    else cy = h - (lines.length * lh) + lh / 2 - size * 0.35;
    ctx.fillStyle = st.textColor || "#fff";
    ctx.shadowColor = "rgba(0,0,0,.55)";
    ctx.shadowBlur = Math.max(2, size * 0.16);
    lines.forEach(function (line, i) {
      ctx.fillText(line, w / 2, cy + i * lh);
    });
    ctx.restore();
  }

  /* 渲染到 canvas。state 见 defaultState() */
  function render(img, st) {
    st = st || defaultState();
    const rot = ((st.rotate % 360) + 360) % 360;
    const sw = img.naturalWidth || img.width;
    const sh = img.naturalHeight || img.height;

    // 1. 旋转 + 翻转
    const rotCanvas = document.createElement("canvas");
    const swap = rot === 90 || rot === 270;
    rotCanvas.width = swap ? sh : sw;
    rotCanvas.height = swap ? sw : sh;
    const rctx = rotCanvas.getContext("2d");
    rctx.save();
    rctx.translate(rotCanvas.width / 2, rotCanvas.height / 2);
    rctx.rotate(rot * Math.PI / 180);
    rctx.scale(st.flipH ? -1 : 1, st.flipV ? -1 : 1);
    rctx.drawImage(img, -sw / 2, -sh / 2, sw, sh);
    rctx.restore();

    // 2. 裁剪（比例固定时居中裁剪）
    let cw = rotCanvas.width;
    let chh = rotCanvas.height;
    let sx = 0;
    let sy = 0;
    const ratio = RATIOS[st.ratio] || 0;
    if (ratio > 0) {
      if (cw / chh > ratio) {
        const nw = Math.round(chh * ratio);
        sx = Math.round((cw - nw) / 2);
        cw = nw;
      } else {
        const nh = Math.round(cw / ratio);
        sy = Math.round((chh - nh) / 2);
        chh = nh;
      }
    }

    const filterParts = [];
    if (st.brightness) filterParts.push("brightness(" + (1 + st.brightness / 100) + ")");
    if (st.contrast) filterParts.push("contrast(" + (1 + st.contrast / 100) + ")");
    if (st.saturate) filterParts.push("saturate(" + (1 + st.saturate / 100) + ")");

    const out = document.createElement("canvas");
    out.width = cw;
    out.height = chh;
    const ctx = out.getContext("2d");
    ctx.fillStyle = "#ffffff";
    ctx.fillRect(0, 0, cw, chh);
    if (filterParts.length) ctx.filter = filterParts.join(" ");
    ctx.drawImage(rotCanvas, sx, sy, cw, chh, 0, 0, cw, chh);
    ctx.filter = "none";

    drawText(ctx, cw, chh, st);
    return out;
  }

  function toDataUrl(canvas, mime, quality) {
    return canvas.toDataURL(mime || "image/jpeg", quality || 0.92);
  }

  IDX.image = {
    load: load,
    render: render,
    defaultState: defaultState,
    toDataUrl: toDataUrl,
    RATIOS: RATIOS
  };
})(window);
