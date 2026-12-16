#!/usr/bin/env node
// Usage: pe_to_def.mjs <pe-file> <dll-name> <out.def>
import { readFileSync, writeFileSync } from "node:fs";

const [file, dllName, outDef] = process.argv.slice(2);
if (!file || !dllName || !outDef) {
  console.error("usage: pe_to_def.mjs <pe-file> <dll-name> <out.def>");
  process.exit(2);
}

const b = readFileSync(file);
if (b.length < 0x40 || b.readUInt16LE(0) !== 0x5a4d) {
  console.error(`${file}: not a PE (no MZ)`);
  process.exit(1);
}
const pe = b.readUInt32LE(0x3c);
if (pe + 24 > b.length || b.readUInt32LE(pe) !== 0x00004550) {
  console.error(`${file}: not a PE (no PE\\0\\0)`);
  process.exit(1);
}

const nsec = b.readUInt16LE(pe + 6);
const optSize = b.readUInt16LE(pe + 20);
const magic = b.readUInt16LE(pe + 24); // 0x10b PE32 / 0x20b PE32+
const ddOff = pe + 24 + (magic === 0x20b ? 112 : 96);
const expRVA = b.readUInt32LE(ddOff);
const expSize = b.readUInt32LE(ddOff + 4);
const secOff = pe + 24 + optSize;

const sections = [];
for (let i = 0; i < nsec; i++) {
  const s = secOff + i * 40;
  sections.push({
    vsize: b.readUInt32LE(s + 8),
    va: b.readUInt32LE(s + 12),
    rawSize: b.readUInt32LE(s + 16),
    rawPtr: b.readUInt32LE(s + 20),
    chars: b.readUInt32LE(s + 36),
  });
}

const rva2off = (rva) => {
  for (const s of sections) {
    if (rva >= s.va && rva < s.va + s.rawSize) return rva - s.va + s.rawPtr;
  }
  return -1;
};

const isDataRva = (rva) => {
  if (!rva || (rva >= expRVA && rva < expRVA + expSize)) return false;
  for (const s of sections) {
    const span = Math.max(s.vsize, s.rawSize);
    if (rva >= s.va && rva < s.va + span) {
      return (s.chars & 0x20000020) === 0;
    }
  }
  return false;
};

const cstr = (o) => {
  let e = o;
  while (e < b.length && b[e]) e++;
  return b.toString("latin1", o, e);
};

const entries = [];
if (expRVA) {
  const e = rva2off(expRVA);
  if (e >= 0) {
    const nFuncs = b.readUInt32LE(e + 20);
    const nNames = b.readUInt32LE(e + 24);
    const funcsArr = rva2off(b.readUInt32LE(e + 28));
    const namesArr = rva2off(b.readUInt32LE(e + 32));
    const ordsArr = rva2off(b.readUInt32LE(e + 36));
    if (namesArr >= 0) {
      for (let i = 0; i < nNames; i++) {
        const off = rva2off(b.readUInt32LE(namesArr + i * 4));
        if (off < 0) continue;
        const name = cstr(off);
        let isData = false;
        if (funcsArr >= 0 && ordsArr >= 0) {
          const ordIdx = b.readUInt16LE(ordsArr + i * 2);
          if (ordIdx < nFuncs) {
            isData = isDataRva(b.readUInt32LE(funcsArr + ordIdx * 4));
          }
        }
        entries.push(isData ? `    ${name} DATA` : `    ${name}`);
      }
    }
  }
}

const def = `LIBRARY "${dllName}"\nEXPORTS\n${entries.join("\n")}\n`;
writeFileSync(outDef, def);
console.log(`${dllName}: ${entries.length} exports -> ${outDef}`);
