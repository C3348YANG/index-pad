/* Index 离线 ZIP 读写（无外部依赖）
 * 写：STORE（不压缩），OOXML 规范允许，Word/Excel/PPT 均可打开
 * 读：支持 STORE 与 DEFLATE（DEFLATE 依赖系统 WebView 的 DecompressionStream）
 */
(function (global) {
  "use strict";
  const IDX = global.IDX = global.IDX || {};

  const CRC_TABLE = (function () {
    const t = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
      let c = n;
      for (let k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      t[n] = c >>> 0;
    }
    return t;
  })();

  function crc32(u8) {
    let c = 0xFFFFFFFF;
    for (let i = 0; i < u8.length; i++) c = CRC_TABLE[(c ^ u8[i]) & 0xFF] ^ (c >>> 8);
    return (c ^ 0xFFFFFFFF) >>> 0;
  }

  function u16(v) { return [v & 0xFF, (v >>> 8) & 0xFF]; }
  function u32(v) { return [v & 0xFF, (v >>> 8) & 0xFF, (v >>> 16) & 0xFF, (v >>> 24) & 0xFF]; }

  function concat(list) {
    let len = 0;
    list.forEach(function (a) { len += a.length; });
    const out = new Uint8Array(len);
    let p = 0;
    list.forEach(function (a) { out.set(a, p); p += a.length; });
    return out;
  }

  /* DOS 时间：取当前时间即可，不参与校验 */
  function dosDateTime(d) {
    const date = d || new Date();
    const year = Math.max(1980, date.getFullYear());
    const time = ((date.getHours() & 31) << 11) | ((date.getMinutes() & 63) << 5) | ((date.getSeconds() / 2) & 31);
    const day = (((year - 1980) & 127) << 9) | (((date.getMonth() + 1) & 15) << 5) | (date.getDate() & 31);
    return { time: time & 0xFFFF, date: day & 0xFFFF };
  }

  function encodeName(name) { return new TextEncoder().encode(name); }

  /* entries: [{ name, data(Uint8Array|string), date }] */
  function make(entries) {
    const chunks = [];
    const central = [];
    let offset = 0;
    const now = dosDateTime();

    entries.forEach(function (e) {
      const nameBytes = encodeName(e.name);
      const raw = typeof e.data === "string" ? new TextEncoder().encode(e.data) : e.data;
      const data = raw instanceof Uint8Array ? raw : new Uint8Array(raw);
      const crc = crc32(data);
      const method = 0; // STORE

      const local = new Uint8Array([].concat(
        u32(0x04034B50), u16(20), u16(0x0800), u16(method),
        u16(now.time), u16(now.date),
        u32(crc), u32(data.length), u32(data.length),
        u16(nameBytes.length), u16(0)
      ));
      chunks.push(local, nameBytes, data);

      const cen = new Uint8Array([].concat(
        u32(0x02014B50), u16(20), u16(20), u16(0x0800), u16(method),
        u16(now.time), u16(now.date),
        u32(crc), u32(data.length), u32(data.length),
        u16(nameBytes.length), u16(0), u16(0),
        u16(0), u16(0), u32(0),
        u32(offset)
      ));
      central.push(cen, nameBytes);
      offset += local.length + nameBytes.length + data.length;
    });

    const centralBytes = concat(central);
    const eocd = new Uint8Array([].concat(
      u32(0x06054B50), u16(0), u16(0),
      u16(entries.length), u16(entries.length),
      u32(centralBytes.length), u32(offset), u16(0)
    ));
    return concat(chunks.concat([centralBytes, eocd]));
  }

  function inflateRaw(u8) {
    if (typeof DecompressionStream === "undefined") {
      throw new Error("当前系统 WebView 不支持解压，请升级系统 WebView 或使用本机生成的文件");
    }
    const ds = new DecompressionStream("deflate-raw");
    const stream = new Blob([u8]).stream().pipeThrough(ds);
    return new Response(stream).arrayBuffer().then(function (buf) { return new Uint8Array(buf); });
  }

  /* 读 zip：返回 { files: {name: Uint8Array}, names: [], text(name), xml(name) } */
  function read(buffer) {
    const u8 = buffer instanceof Uint8Array ? buffer : new Uint8Array(buffer);
    const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);

    // 从末尾找 EOCD
    let eocdPos = -1;
    for (let i = u8.length - 22; i >= 0 && i >= u8.length - 66000; i--) {
      if (dv.getUint32(i, true) === 0x06054B50) { eocdPos = i; break; }
    }
    if (eocdPos < 0) throw new Error("不是有效的 ZIP 文件");

    const total = dv.getUint16(eocdPos + 10, true);
    let p = dv.getUint32(eocdPos + 16, true);
    const files = {};
    const names = [];
    const tasks = [];

    for (let i = 0; i < total; i++) {
      if (dv.getUint32(p, true) !== 0x02014B50) break;
      const method = dv.getUint16(p + 10, true);
      const compSize = dv.getUint32(p + 20, true);
      const nameLen = dv.getUint16(p + 28, true);
      const extraLen = dv.getUint16(p + 30, true);
      const commentLen = dv.getUint16(p + 32, true);
      const localOff = dv.getUint32(p + 42, true);
      const name = new TextDecoder("utf-8").decode(u8.subarray(p + 46, p + 46 + nameLen));
      p += 46 + nameLen + extraLen + commentLen;

      const lNameLen = dv.getUint16(localOff + 26, true);
      const lExtraLen = dv.getUint16(localOff + 28, true);
      const start = localOff + 30 + lNameLen + lExtraLen;
      const raw = u8.subarray(start, start + compSize);

      names.push(name);
      if (method === 0) {
        files[name] = raw;
      } else if (method === 8) {
        const key = name;
        tasks.push(inflateRaw(raw).then(function (out) { files[key] = out; }));
        files[name] = new Uint8Array(0);
      } else {
        files[name] = new Uint8Array(0);
      }
    }

    return Promise.all(tasks).then(function () {
      const dec = new TextDecoder("utf-8");
      return {
        names: names,
        files: files,
        has: function (n) { return !!files[n]; },
        text: function (n) { return files[n] ? dec.decode(files[n]) : ""; },
        blob: function (n, type) { return files[n] ? new Blob([files[n]], { type: type || "application/octet-stream" }) : null; }
      };
    });
  }

  IDX.zip = { make: make, read: read, crc32: crc32 };
})(window);
