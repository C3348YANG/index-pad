/* Index 离线 PDF 生成：canvas 排版（含中文）→ JPEG → PDF
 * 好处：不依赖字体嵌入，中文不会乱码；代价：文字不可选中
 */
(function (global) {
  "use strict";
  const IDX = global.IDX = global.IDX || {};

  const PAGE_W_PT = 595.28;   // A4 宽（pt）
  const PAGE_H_PT = 841.89;
  const DPI_SCALE = 2;        // 1240 x 1754 像素
  const CW = Math.round(PAGE_W_PT * DPI_SCALE);
  const CH = Math.round(PAGE_H_PT * DPI_SCALE);
  const MARGIN = 96;          // 页边距（像素）

  const FONT_BODY = 'NORMAL 30px "PingFang SC","Microsoft YaHei","Noto Sans CJK SC",sans-serif';
  const FONT_H1 = 'BOLD 46px "PingFang SC","Microsoft YaHei","Noto Sans CJK SC",sans-serif';
  const FONT_H2 = 'BOLD 38px "PingFang SC","Microsoft YaHei","Noto Sans CJK SC",sans-serif';
  const FONT_H3 = 'BOLD 33px "PingFang SC","Microsoft YaHei","Noto Sans CJK SC",sans-serif';
  const LINE = 52;

  function wrapText(ctx, text, maxWidth) {
    const out = [];
    let line = "";
    const chars = Array.from(text);
    for (let i = 0; i < chars.length; i++) {
      const ch = chars[i];
      const test = line + ch;
      if (ctx.measureText(test).width > maxWidth && line) {
        out.push(line);
        line = ch;
      } else {
        line = test;
      }
    }
    out.push(line);
    return out;
  }

  /* 把 Markdown 风格文本排版到多页 canvas，返回 JPEG base64 数组 */
  function renderPages(markdown, opt) {
    opt = opt || {};
    const title = opt.title || "";
    const src = String(markdown == null ? "" : markdown).replace(/\r\n?/g, "\n");

    const canvas = document.createElement("canvas");
    canvas.width = CW; canvas.height = CH;
    const ctx = canvas.getContext("2d");
    const pages = [];

    let y = MARGIN;
    let pageNo = 0;

    function newPage(keepY) {
      if (pageNo > 0) pages.push(canvas.toDataURL("image/jpeg", 0.9));
      pageNo++;
      ctx.fillStyle = "#ffffff";
      ctx.fillRect(0, 0, CW, CH);
      ctx.textBaseline = "top";
      ctx.fillStyle = "#111827";
      y = keepY ? MARGIN : MARGIN;
      // 页脚页码
      ctx.font = '24px "PingFang SC",sans-serif';
      ctx.fillStyle = "#9ca3af";
      ctx.textAlign = "center";
      ctx.fillText("第 " + pageNo + " 页", CW / 2, CH - MARGIN / 2);
      ctx.textAlign = "left";
      ctx.fillStyle = "#111827";
    }

    function ensure(h) {
      if (y + h > CH - MARGIN) newPage();
    }

    newPage();

    if (title) {
      ctx.font = 'BOLD ' + 52 + 'px "PingFang SC","Microsoft YaHei",sans-serif';
      ctx.textAlign = "center";
      wrapText(ctx, title, CW - MARGIN * 2).forEach(function (line) {
        ensure(72);
        ctx.fillText(line, CW / 2, y);
        y += 72;
      });
      ctx.textAlign = "left";
      y += 24;
    }

    const lines = src.split("\n");
    for (let i = 0; i < lines.length; i++) {
      const raw = lines[i].replace(/\s+$/, "");
      if (!raw.trim()) { y += LINE * 0.6; continue; }

      let font = FONT_BODY;
      let indent = 0;
      let color = "#111827";
      let text = raw;

      const h = raw.match(/^(#{1,4})\s+(.*)$/);
      if (h) {
        const lv = h[1].length;
        font = lv === 1 ? FONT_H1 : lv === 2 ? FONT_H2 : FONT_H3;
        text = h[2];
        y += LINE * 0.5;
      } else {
        const b = raw.match(/^[-*+]\s+(.*)$/);
        if (b) { text = "•  " + b[1]; indent = 8; }
        const n = raw.match(/^(\d+)[.)]\s+(.*)$/);
        if (n) { text = n[1] + ".  " + n[2]; indent = 8; }
      }

      ctx.font = font;
      ctx.fillStyle = color;
      const wrapped = wrapText(ctx, text, CW - MARGIN * 2 - indent);
      for (let j = 0; j < wrapped.length; j++) {
        ensure(LINE);
        ctx.fillText(wrapped[j], MARGIN + indent, y);
        y += LINE;
      }
    }

    pages.push(canvas.toDataURL("image/jpeg", 0.9));
    return pages;
  }

  function b64ToBytes(b64) {
    const bin = atob(b64);
    const u = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
    return u;
  }

  function strBytes(s) {
    const u = new Uint8Array(s.length);
    for (let i = 0; i < s.length; i++) u[i] = s.charCodeAt(i) & 0xFF;
    return u;
  }

  function concat(list) {
    let len = 0;
    list.forEach(function (a) { len += a.length; });
    const out = new Uint8Array(len);
    let p = 0;
    list.forEach(function (a) { out.set(a, p); p += a.length; });
    return out;
  }

  /* pages: [{ base64, width, height }] → Uint8Array */
  function buildPdf(pages) {
    const chunks = [];
    let offset = 0;
    const offsets = [];

    function push(bytes) {
      chunks.push(bytes);
      offset += bytes.length;
    }
    function obj(num, header, streamBytes) {
      offsets[num] = offset;
      push(strBytes(num + " 0 obj\n" + header + "\n"));
      if (streamBytes) {
        push(streamBytes);
        push(strBytes("\nendstream"));
      }
      push(strBytes("\nendobj\n"));
    }

    push(strBytes("%PDF-1.4\n%\xE2\xE3\xCF\xD3\n"));

    const count = pages.length;
    const kids = [];
    for (let i = 0; i < count; i++) kids.push((3 + i * 3) + " 0 R");

    obj(1, "<< /Type /Catalog /Pages 2 0 R >>");
    obj(2, "<< /Type /Pages /Kids [" + kids.join(" ") + "] /Count " + count + " >>");

    pages.forEach(function (pg, i) {
      const pageNum = 3 + i * 3;
      const contentNum = pageNum + 1;
      const imgNum = pageNum + 2;

      obj(pageNum, "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 " + PAGE_W_PT + " " + PAGE_H_PT + "] " +
        "/Resources << /XObject << /Im0 " + imgNum + " 0 R >> >> /Contents " + contentNum + " 0 R >>");

      const content = "q " + PAGE_W_PT + " 0 0 " + PAGE_H_PT + " 0 0 cm /Im0 Do Q";
      obj(contentNum, "<< /Length " + content.length + " >>\nstream", strBytes(content));

      const jpg = b64ToBytes(pg.base64);
      obj(imgNum, "<< /Type /XObject /Subtype /Image /Width " + pg.width + " /Height " + pg.height +
        " /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length " + jpg.length + " >>\nstream", jpg);
    });

    const xrefStart = offset;
    let xref = "xref\n0 " + (offsets.length) + "\n0000000000 65535 f \n";
    for (let i = 1; i < offsets.length; i++) {
      const o = offsets[i] || 0;
      xref += String(o).padStart(10, "0") + " 00000 n \n";
    }
    push(strBytes(xref));
    push(strBytes("trailer\n<< /Size " + offsets.length + " /Root 1 0 R >>\nstartxref\n" + xrefStart + "\n%%EOF\n"));

    return concat(chunks);
  }

  /* 主入口：Markdown 文本 → PDF 字节 */
  async function fromMarkdown(title, markdown) {
    const pagesData = renderPages(markdown, { title: title });
    const pages = pagesData.map(function (dataUrl) {
      return { base64: dataUrl.split(",")[1], width: CW, height: CH };
    });
    return buildPdf(pages);
  }

  IDX.pdf = { fromMarkdown: fromMarkdown, renderPages: renderPages, build: buildPdf };
})(window);
