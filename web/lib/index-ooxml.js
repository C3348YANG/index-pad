/* Index 离线 OOXML：Word(.docx) / Excel(.xlsx) 生成与解析
 * 依赖 index-zip.js（IDX.zip）
 */
(function (global) {
  "use strict";
  const IDX = global.IDX = global.IDX || {};
  const X = {};

  function esc(s) {
    return String(s == null ? "" : s)
      .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;").replace(/'/g, "&apos;");
  }
  X.esc = esc;

  function nowIso() { return new Date().toISOString().replace(/\.\d+Z$/, "Z"); }

  const CORE = function (title) {
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" ' +
      'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" ' +
      'xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">' +
      '<dc:title>' + esc(title || "Index 文档") + '</dc:title>' +
      '<dc:creator>Index</dc:creator>' +
      '<cp:lastModifiedBy>Index</cp:lastModifiedBy>' +
      '<dcterms:created xsi:type="dcterms:W3CDTF">' + nowIso() + '</dcterms:created>' +
      '<dcterms:modified xsi:type="dcterms:W3CDTF">' + nowIso() + '</dcterms:modified>' +
      '</cp:coreProperties>';
  };

  const APP = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
    '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" ' +
    'xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">' +
    '<Application>Index</Application><DocSecurity>0</DocSecurity><ScaleCrop>false</ScaleCrop>' +
    '<Company></Company><LinksUpToDate>false</LinksUpToDate><SharedDoc>false</SharedDoc>' +
    '<HyperlinksChanged>false</HyperlinksChanged><AppVersion>16.0000</AppVersion></Properties>';

  /* ================================================================
   *  Word
   * ================================================================ */

  function wRun(text, opt) {
    opt = opt || {};
    const rpr = '<w:rPr>' +
      '<w:rFonts w:ascii="' + (opt.font || "Times New Roman") + '" w:hAnsi="' + (opt.font || "Times New Roman") + '" w:eastAsia="' + (opt.ea || "宋体") + '"/>' +
      (opt.bold ? '<w:b/>' : '') +
      (opt.size ? '<w:sz w:val="' + opt.size + '"/><w:szCs w:val="' + opt.size + '"/>' : '') +
      (opt.color ? '<w:color w:val="' + opt.color + '"/>' : '') +
      '</w:rPr>';
    const lines = String(text).split("\n");
    let out = '';
    for (let i = 0; i < lines.length; i++) {
      if (i) out += '<w:r>' + rpr + '<w:br/></w:r>';
      out += '<w:r>' + rpr + '<w:t xml:space="preserve">' + esc(lines[i]) + '</w:t></w:r>';
    }
    return out;
  }

  function wPara(text, opt) {
    opt = opt || {};
    const ppr = '<w:pPr>' +
      (opt.style ? '<w:pStyle w:val="' + opt.style + '"/>' : '') +
      '<w:spacing w:before="' + (opt.before == null ? 0 : opt.before) + '" w:after="' + (opt.after == null ? 120 : opt.after) + '"' +
      (opt.line ? ' w:line="' + opt.line + '" w:lineRule="auto"' : '') + '/>' +
      (opt.align ? '<w:jc w:val="' + opt.align + '"/>' : '') +
      (opt.indent ? '<w:ind w:firstLine="' + opt.indent + '"/>' : '') +
      '</w:pPr>';
    return '<w:p>' + ppr + (text ? wRun(text, opt) : '') + '</w:p>';
  }

  /* 把纯文本 / 轻量 Markdown 转 Word 段落 */
  function docxBody(markdown) {
    const lines = String(markdown == null ? "" : markdown).replace(/\r\n?/g, "\n").split("\n");
    let out = '';
    lines.forEach(function (line) {
      const t = line.replace(/\s+$/, "");
      if (!t.trim()) { out += wPara("", { after: 60 }); return; }
      const h = t.match(/^(#{1,4})\s+(.*)$/);
      if (h) {
        const level = h[1].length;
        const size = level === 1 ? 36 : level === 2 ? 30 : level === 3 ? 26 : 24;
        out += wPara(h[2], { bold: true, size: size, before: level === 1 ? 120 : 200, after: 120, align: level === 1 ? "center" : "" });
        return;
      }
      const bullet = t.match(/^[-*+]\s+(.*)$/);
      if (bullet) { out += wPara("• " + bullet[1], { indent: 0, line: 360 }); return; }
      const num = t.match(/^(\d+)[.)]\s+(.*)$/);
      if (num) { out += wPara(num[1] + ". " + num[2], { line: 360 }); return; }
      if (/^---+$/.test(t.trim())) { out += wPara("", { after: 40 }); return; }
      out += wPara(t, { size: 21, line: 360 });
    });
    return out;
  }

  const W_NS = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" ' +
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';

  function buildDocx(title, markdown) {
    const documentXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<w:document ' + W_NS + '><w:body>' + docxBody(markdown) +
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>' +
      '<w:pgMar w:top="1440" w:right="1418" w:bottom="1440" w:left="1418" w:header="851" w:footer="992" w:gutter="0"/>' +
      '</w:sectPr></w:body></w:document>';

    const stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<w:styles ' + W_NS + '>' +
      '<w:docDefaults><w:rPrDefault><w:rPr>' +
      '<w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="宋体" w:cs="Times New Roman"/>' +
      '<w:sz w:val="21"/><w:szCs w:val="21"/></w:rPr></w:rPrDefault>' +
      '<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="360" w:lineRule="auto"/></w:pPr></w:pPrDefault>' +
      '</w:docDefaults>' +
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>' +
      '</w:styles>';

    const ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
      '<Default Extension="xml" ContentType="application/xml"/>' +
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>' +
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>' +
      '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>' +
      '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>' +
      '</Types>';

    const rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>' +
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>' +
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>' +
      '</Relationships>';

    const docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>' +
      '</Relationships>';

    return IDX.zip.make([
      { name: "[Content_Types].xml", data: ct },
      { name: "_rels/.rels", data: rootRels },
      { name: "docProps/core.xml", data: CORE(title) },
      { name: "docProps/app.xml", data: APP },
      { name: "word/document.xml", data: documentXml },
      { name: "word/styles.xml", data: stylesXml },
      { name: "word/_rels/document.xml.rels", data: docRels }
    ]);
  }

  /* 解析 docx → 轻量 Markdown（标题 / 列表 / 段落） */
  function parseDocxText(zip) {
    const xml = zip.text("word/document.xml");
    if (!xml) return "";
    const paras = xml.match(/<w:p\b[\s\S]*?<\/w:p>/g) || [];
    const out = [];
    paras.forEach(function (p) {
      const texts = (p.match(/<w:t\b[^>]*>[\s\S]*?<\/w:t>/g) || []).map(function (t) {
        return t.replace(/<[^>]+>/g, "");
      });
      let txt = texts.join("").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&apos;/g, "'");
      if (!txt.trim()) { out.push(""); return; }
      let prefix = "";
      const style = (p.match(/<w:pStyle w:val="([^"]+)"/) || [])[1] || "";
      if (/Heading\s*1|标题\s*1/i.test(style)) prefix = "# ";
      else if (/Heading\s*2|标题\s*2/i.test(style)) prefix = "## ";
      else if (/Heading\s*3|标题\s*3/i.test(style)) prefix = "### ";
      const size = Number((p.match(/<w:sz w:val="(\d+)"/) || [])[1] || 0);
      if (!prefix && size >= 32) prefix = "# ";
      else if (!prefix && size >= 28) prefix = "## ";
      out.push(prefix + txt);
    });
    return out.join("\n").replace(/\n{3,}/g, "\n\n").trim();
  }

  /* ================================================================
   *  Excel
   * ================================================================ */

  function colName(n) { // 1 -> A
    let s = "";
    while (n > 0) {
      const m = (n - 1) % 26;
      s = String.fromCharCode(65 + m) + s;
      n = Math.floor((n - 1) / 26);
    }
    return s;
  }
  X.colName = colName;

  function buildSheetXml(rows) {
    let xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" ' +
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">' +
      '<sheetViews><sheetView workbookViewId="0"/></sheetViews>' +
      '<sheetFormatPr defaultRowHeight="18"/>' +
      '<sheetData>';
    rows.forEach(function (row, ri) {
      const r = ri + 1;
      let cells = '';
      (row || []).forEach(function (val, ci) {
        if (val == null || val === "") return;
        const ref = colName(ci + 1) + r;
        const styleAttr = ri === 0 ? ' s="1"' : '';
        if (typeof val === "number" && isFinite(val)) {
          cells += '<c r="' + ref + '"' + styleAttr + '><v>' + val + '</v></c>';
        } else {
          cells += '<c r="' + ref + '" t="inlineStr"' + styleAttr + '><is><t xml:space="preserve">' + esc(val) + '</t></is></c>';
        }
      });
      xml += '<row r="' + r + '">' + cells + '</row>';
    });
    xml += '</sheetData><pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" header="0.3" footer="0.3"/></worksheet>';
    return xml;
  }

  function buildXlsx(sheetName, rows) {
    const name = (sheetName || "Sheet1").replace(/[\\\/\?\*\[\]:]/g, " ").slice(0, 31) || "Sheet1";
    const sheetXml = buildSheetXml(rows);

    const stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/><family val="2"/></font>' +
      '<font><b/><sz val="11"/><name val="Calibri"/><family val="2"/></font></fonts>' +
      '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>' +
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>' +
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>' +
      '<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>' +
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>' +
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>' +
      '</styleSheet>';

    const workbookXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" ' +
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">' +
      '<sheets><sheet name="' + esc(name) + '" sheetId="1" r:id="rId1"/></sheets></workbook>';

    const wbRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>' +
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>' +
      '</Relationships>';

    const ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
      '<Default Extension="xml" ContentType="application/xml"/>' +
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>' +
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' +
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>' +
      '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>' +
      '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>' +
      '</Types>';

    const rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>' +
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>' +
      '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>' +
      '</Relationships>';

    return IDX.zip.make([
      { name: "[Content_Types].xml", data: ct },
      { name: "_rels/.rels", data: rootRels },
      { name: "docProps/core.xml", data: CORE(name) },
      { name: "docProps/app.xml", data: APP },
      { name: "xl/workbook.xml", data: workbookXml },
      { name: "xl/_rels/workbook.xml.rels", data: wbRels },
      { name: "xl/worksheets/sheet1.xml", data: sheetXml },
      { name: "xl/styles.xml", data: stylesXml }
    ]);
  }

  /* 解析第一个工作表 → 二维数组 */
  function parseXlsxRows(zip) {
    const shared = [];
    const ssXml = zip.text("xl/sharedStrings.xml");
    if (ssXml) {
      const items = ssXml.match(/<si\b[\s\S]*?<\/si>/g) || [];
      items.forEach(function (si) {
        const ts = si.match(/<t\b[^>]*>[\s\S]*?<\/t>/g) || [];
        shared.push(ts.map(function (t) { return t.replace(/<[^>]+>/g, ""); }).join("").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">"));
      });
    }
    let sheetXml = zip.text("xl/worksheets/sheet1.xml");
    if (!sheetXml) {
      const first = zip.names.filter(function (n) { return /^xl\/worksheets\/sheet\d+\.xml$/.test(n); })[0];
      if (first) sheetXml = zip.text(first);
    }
    if (!sheetXml) return [];

    const rows = [];
    const rowMatches = sheetXml.match(/<row\b[\s\S]*?<\/row>/g) || [];
    rowMatches.forEach(function (rowXml) {
      const rIdx = Number((rowXml.match(/<row[^>]*\br="(\d+)"/) || [])[1] || rows.length + 1);
      const cells = rowXml.match(/<c\b[\s\S]*?(?:\/>|<\/c>)/g) || [];
      const arr = [];
      cells.forEach(function (c) {
        const ref = (c.match(/r="([A-Z]+)\d+"/) || [])[1];
        const type = (c.match(/\bt="([^"]+)"/) || [])[1] || "";
        let val = "";
        if (type === "inlineStr") {
          const ts = c.match(/<t\b[^>]*>[\s\S]*?<\/t>/g) || [];
          val = ts.map(function (t) { return t.replace(/<[^>]+>/g, ""); }).join("");
        } else {
          const v = (c.match(/<v>([\s\S]*?)<\/v>/) || [])[1];
          val = v == null ? "" : v;
          if (type === "s") val = shared[Number(val)] || "";
          else if (type === "b") val = val === "1" ? "TRUE" : "FALSE";
        }
        val = String(val).replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"');
        let ci = arr.length;
        if (ref) {
          let n = 0;
          for (let i = 0; i < ref.length; i++) n = n * 26 + (ref.charCodeAt(i) - 64);
          ci = n - 1;
        }
        arr[ci] = val;
      });
      rows[rIdx - 1] = arr;
    });

    const out = [];
    for (let i = 0; i < rows.length; i++) out.push(rows[i] || []);
    // 去掉末尾全空行
    while (out.length && out[out.length - 1].every(function (v) { return v == null || v === ""; })) out.pop();
    return out;
  }

  X.docx = { build: buildDocx, parseText: parseDocxText, body: docxBody };
  X.xlsx = { build: buildXlsx, parseRows: parseXlsxRows, colName: colName };
  IDX.office = X;
})(window);
