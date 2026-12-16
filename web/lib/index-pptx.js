/* Index 离线 PPTX 生成与解析（最小但合法的 PresentationML 结构）
 * 依赖 index-zip.js（IDX.zip）
 */
(function (global) {
  "use strict";
  const IDX = global.IDX = global.IDX || {};
  const esc = function (s) {
    return String(s == null ? "" : s)
      .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;").replace(/'/g, "&apos;");
  };

  const NS = 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" ' +
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" ' +
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';

  function themeXml() {
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Index Theme">' +
      '<a:themeElements>' +
      '<a:clrScheme name="Index">' +
      '<a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1>' +
      '<a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>' +
      '<a:dk2><a:srgbClr val="1F2937"/></a:dk2>' +
      '<a:lt2><a:srgbClr val="E5E7EB"/></a:lt2>' +
      '<a:accent1><a:srgbClr val="4F7CFF"/></a:accent1>' +
      '<a:accent2><a:srgbClr val="8A5CFF"/></a:accent2>' +
      '<a:accent3><a:srgbClr val="34D399"/></a:accent3>' +
      '<a:accent4><a:srgbClr val="FBBF24"/></a:accent4>' +
      '<a:accent5><a:srgbClr val="60A5FA"/></a:accent5>' +
      '<a:accent6><a:srgbClr val="F472B6"/></a:accent6>' +
      '<a:hlink><a:srgbClr val="0563C1"/></a:hlink>' +
      '<a:folHlink><a:srgbClr val="954F72"/></a:folHlink>' +
      '</a:clrScheme>' +
      '<a:fontScheme name="Index">' +
      '<a:majorFont><a:latin typeface="Arial"/><a:ea typeface="微软雅黑"/><a:cs typeface=""/></a:majorFont>' +
      '<a:minorFont><a:latin typeface="Arial"/><a:ea typeface="微软雅黑"/><a:cs typeface=""/></a:minorFont>' +
      '</a:fontScheme>' +
      '<a:fmtScheme name="Index">' +
      '<a:fillStyleLst>' +
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>' +
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>' +
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>' +
      '</a:fillStyleLst>' +
      '<a:lnStyleLst>' +
      '<a:ln w="6350" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/></a:ln>' +
      '<a:ln w="12700" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/></a:ln>' +
      '<a:ln w="19050" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/></a:ln>' +
      '</a:lnStyleLst>' +
      '<a:effectStyleLst>' +
      '<a:effectStyle><a:effectLst/></a:effectStyle>' +
      '<a:effectStyle><a:effectLst/></a:effectStyle>' +
      '<a:effectStyle><a:effectLst/></a:effectStyle>' +
      '</a:effectStyleLst>' +
      '<a:bgFillStyleLst>' +
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>' +
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>' +
      '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>' +
      '</a:bgFillStyleLst>' +
      '</a:fmtScheme>' +
      '</a:themeElements>' +
      '<a:objectDefaults/><a:extraClrSchemeLst/>' +
      '</a:theme>';
  }

  const EMPTY_TREE = '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>' +
    '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>';

  function slideMasterXml() {
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<p:sldMaster ' + NS + '>' +
      '<p:cSld>' +
      '<p:bg><p:bgPr><a:solidFill><a:schemeClr val="bg1"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>' +
      '<p:spTree>' + EMPTY_TREE + '</p:spTree>' +
      '</p:cSld>' +
      '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" ' +
      'accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>' +
      '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>' +
      '<p:txStyles>' +
      '<p:titleStyle><a:lvl1pPr><a:defRPr sz="4000"/></a:lvl1pPr></p:titleStyle>' +
      '<p:bodyStyle><a:lvl1pPr><a:defRPr sz="2000"/></a:lvl1pPr></p:bodyStyle>' +
      '<p:otherStyle><a:lvl1pPr><a:defRPr sz="1800"/></a:lvl1pPr></p:otherStyle>' +
      '</p:txStyles>' +
      '</p:sldMaster>';
  }

  function slideLayoutXml() {
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<p:sldLayout ' + NS + ' type="titleOnly" preserve="1">' +
      '<p:cSld name="Title Only"><p:spTree>' + EMPTY_TREE + '</p:spTree></p:cSld>' +
      '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>' +
      '</p:sldLayout>';
  }

  function textShape(id, name, x, y, cx, cy, lines, opt) {
    opt = opt || {};
    const size = opt.size || 2000;
    const bold = opt.bold ? ' b="1"' : '';
    const paras = (lines && lines.length ? lines : [""]).map(function (line) {
      return '<a:p><a:pPr><a:defRPr sz="' + size + '"' + bold + '><a:solidFill><a:srgbClr val="' + (opt.color || "1F2937") + '"/></a:solidFill>' +
        '<a:latin typeface="Arial"/><a:ea typeface="微软雅黑"/></a:defRPr></a:pPr>' +
        '<a:r><a:rPr lang="zh-CN" sz="' + size + '"' + bold + '><a:solidFill><a:srgbClr val="' + (opt.color || "1F2937") + '"/></a:solidFill>' +
        '<a:latin typeface="Arial"/><a:ea typeface="微软雅黑"/></a:rPr>' +
        '<a:t>' + esc(line) + '</a:t></a:r></a:p>';
    }).join("");

    return '<p:sp>' +
      '<p:nvSpPr><p:cNvPr id="' + id + '" name="' + esc(name) + '"/><p:cNvSpPr>' +
      (opt.title ? '<a:spLocks noGrp="1"/>' : '') + '</p:cNvSpPr><p:nvPr/></p:nvSpPr>' +
      '<p:spPr><a:xfrm><a:off x="' + x + '" y="' + y + '"/><a:ext cx="' + cx + '" cy="' + cy + '"/></a:xfrm>' +
      '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>' +
      '<p:txBody><a:bodyPr wrap="square" lIns="91440" tIns="45720" rIns="91440" bIns="45720"><a:normAutofit/></a:bodyPr>' +
      '<a:lstStyle/>' + paras + '</p:txBody></p:sp>';
  }

  function slideXml(slide, index) {
    const title = slide.title || ("第 " + (index + 1) + " 页");
    const lines = slide.lines || [];
    const shapes = textShape(2, "Title 1", 838200, 700000, 10515600, 1300000, [title], { size: 3200, bold: true, title: true, color: "16213E" }) +
      (lines.length ? textShape(3, "Content 1", 838200, 2200000, 10515600, 3300000, lines, { size: 1800 }) : "");
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
      '<p:sld ' + NS + '><p:cSld><p:spTree>' + EMPTY_TREE + shapes + '</p:spTree></p:cSld>' +
      '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>';
  }

  function buildPptx(title, slides) {
    const list = (slides && slides.length ? slides : [{ title: title || "Index 演示文稿", lines: [] }]);
    const files = [];
    const overrides = [];

    files.push({
      name: "[Content_Types].xml",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
        '<Default Extension="xml" ContentType="application/xml"/>' +
        '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>' +
        '<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>' +
        '<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>' +
        '<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>' +
        list.map(function (_, i) {
          return '<Override PartName="/ppt/slides/slide' + (i + 1) + '.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>';
        }).join("") +
        '<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>' +
        '<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>' +
        '</Types>'
    });

    files.push({
      name: "_rels/.rels",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>' +
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>' +
        '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>' +
        '</Relationships>'
    });

    const iso = new Date().toISOString().replace(/\.\d+Z$/, "Z");
    files.push({
      name: "docProps/core.xml",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" ' +
        'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" ' +
        'xmlns:dcmitype="http://purl.org/dc/dcmitype/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">' +
        '<dc:title>' + esc(title || "Index 演示文稿") + '</dc:title><dc:creator>Index</dc:creator>' +
        '<cp:lastModifiedBy>Index</cp:lastModifiedBy>' +
        '<dcterms:created xsi:type="dcterms:W3CDTF">' + iso + '</dcterms:created>' +
        '<dcterms:modified xsi:type="dcterms:W3CDTF">' + iso + '</dcterms:modified>' +
        '</cp:coreProperties>'
    });

    files.push({
      name: "docProps/app.xml",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" ' +
        'xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">' +
        '<Application>Index</Application><Slides>' + list.length + '</Slides><AppVersion>16.0000</AppVersion></Properties>'
    });

    files.push({
      name: "ppt/presentation.xml",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<p:presentation ' + NS + '>' +
        '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>' +
        '<p:sldIdLst>' + list.map(function (_, i) {
          return '<p:sldId id="' + (256 + i) + '" r:id="rId' + (i + 2) + '"/>';
        }).join("") + '</p:sldIdLst>' +
        '<p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/>' +
        '</p:presentation>'
    });

    files.push({
      name: "ppt/_rels/presentation.xml.rels",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>' +
        list.map(function (_, i) {
          return '<Relationship Id="rId' + (i + 2) + '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide' + (i + 1) + '.xml"/>';
        }).join("") +
        '<Relationship Id="rId' + (list.length + 2) + '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/presProps" Target="presProps.xml"/>' +
        '<Relationship Id="rId' + (list.length + 3) + '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/viewProps" Target="viewProps.xml"/>' +
        '<Relationship Id="rId' + (list.length + 4) + '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>' +
        '</Relationships>'
    });

    files.push({
      name: "ppt/presProps.xml",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<p:presentationPr ' + NS + '/>'
    });
    files.push({
      name: "ppt/viewProps.xml",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<p:viewPr ' + NS + '><p:normalViewPr><p:restoredLeft sz="15620"/><p:restoredTop sz="94660"/></p:normalViewPr><p:gridSpacing cx="76200" cy="76200"/></p:viewPr>'
    });

    files.push({ name: "ppt/slideMasters/slideMaster1.xml", data: slideMasterXml() });
    files.push({
      name: "ppt/slideMasters/_rels/slideMaster1.xml.rels",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>' +
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>' +
        '</Relationships>'
    });
    files.push({ name: "ppt/slideLayouts/slideLayout1.xml", data: slideLayoutXml() });
    files.push({
      name: "ppt/slideLayouts/_rels/slideLayout1.xml.rels",
      data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>' +
        '</Relationships>'
    });
    files.push({ name: "ppt/theme/theme1.xml", data: themeXml() });

    list.forEach(function (s, i) {
      files.push({ name: "ppt/slides/slide" + (i + 1) + ".xml", data: slideXml(s, i) });
      files.push({
        name: "ppt/slides/_rels/slide" + (i + 1) + ".xml.rels",
        data: '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n' +
          '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
          '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>' +
          '</Relationships>'
      });
    });

    return IDX.zip.make(files);
  }

  /* 解析 pptx → [{ title, lines: [] }] */
  function parsePptx(zip) {
    const slides = [];
    const names = zip.names
      .filter(function (n) { return /^ppt\/slides\/slide\d+\.xml$/.test(n); })
      .sort(function (a, b) {
        return Number(a.match(/(\d+)\.xml$/)[1]) - Number(b.match(/(\d+)\.xml$/)[1]);
      });

    names.forEach(function (n) {
      const xml = zip.text(n);
      const shapes = xml.match(/<p:sp>[\s\S]*?<\/p:sp>/g) || [];
      let title = "";
      const lines = [];
      shapes.forEach(function (sp, idx) {
        const name = (sp.match(/name="([^"]*)"/) || [])[1] || "";
        const paras = sp.match(/<a:p>[\s\S]*?<\/a:p>/g) || [];
        const texts = paras.map(function (p) {
          const ts = p.match(/<a:t>[\s\S]*?<\/a:t>/g) || [];
          return ts.map(function (t) { return t.replace(/<[^>]+>/g, ""); }).join("");
        }).map(function (t) {
          return t.replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"');
        }).filter(function (t) { return t.trim() !== ""; });

        if (!texts.length) return;
        if (!title && (/title/i.test(name) || idx === 0)) title = texts[0], lines.push.apply(lines, texts.slice(1));
        else lines.push.apply(lines, texts);
      });
      slides.push({ title: title || ("第 " + (slides.length + 1) + " 页"), lines: lines });
    });
    return slides;
  }

  IDX.pptx = { build: buildPptx, parse: parsePptx };
})(window);
