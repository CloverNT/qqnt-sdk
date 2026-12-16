#!/usr/bin/env node
import { appendFileSync } from "node:fs";

const SIGN_RPC =
  "https://im.qq.com/http2rpc/gotrpc/noauth/trpc.qqntv2.urlsign.UrlSign/GetSign";
const X_OIDB = '{"uint32_command":"0x9b8e","uint32_service_type":1}';

const env = (k, d = "") => (process.env[k] ?? d).trim();
const VERSION = env("VERSION");
const WIN_X64_URL = env("WIN_X64_URL");
const WIN_ARM64_URL = env("WIN_ARM64_URL");
const LINUX_X64_URL = env("LINUX_X64_URL");
const LINUX_ARM64_URL = env("LINUX_ARM64_URL");
const MACOS_URL = env("MACOS_URL");
const FORCE = env("FORCE").toLowerCase() === "true";

function fail(msg) {
  console.error(`::error::resolve: ${msg}`);
  process.exit(1);
}

if (!VERSION) fail('VERSION is required, e.g. "9.9.38-55500".');

const entries = [
  ["win", "x64", WIN_X64_URL],
  ["win", "arm64", WIN_ARM64_URL],
  ["linux", "x64", LINUX_X64_URL],
  ["linux", "arm64", LINUX_ARM64_URL],
  ["macos", "universal", MACOS_URL],
];
if (!entries.some(([, , u]) => u)) {
  fail(
    "provide at least one of win_x64_url, win_arm64_url, linux_x64_url, linux_arm64_url, macos_url.",
  );
}

const isQQ = (u) => /^https:\/\/([a-z0-9.-]+\.)?(qq\.com|gtimg\.cn)\//i.test(u);
for (const [platform, arch, u] of entries) {
  const key = platform === "macos" ? "macos_url" : `${platform}_${arch}_url`;
  if (u && !isQQ(u)) {
    console.error(
      `::warning::resolve: ${key} is not a qq.com/gtimg.cn link: ${u}`,
    );
  }
}

async function signUrl(url) {
  if (!isQQ(url)) return { probeUrl: url, signed: true };
  try {
    const r = await fetch(SIGN_RPC, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-oidb": X_OIDB,
      },
      body: JSON.stringify({ url }),
      signal: AbortSignal.timeout(20000),
    });
    if (r.ok) {
      const d = await r.json();
      if (d?.retcode === 0 && typeof d?.data?.url === "string" && d.data.url) {
        return { probeUrl: d.data.url, signed: true };
      }
    }
  } catch {}
  const hasPreSigned = /[?&]sign=/.test(url) && /[?&]t=/.test(url);
  return { probeUrl: url, signed: hasPreSigned };
}

async function live(url) {
  const { probeUrl, signed } = await signUrl(url);
  try {
    const r = await fetch(probeUrl, {
      method: "HEAD",
      redirect: "follow",
      headers: { "User-Agent": "Mozilla/5.0 qqnt-sdk" },
      signal: AbortSignal.timeout(30000),
    });
    const deadStatuses = signed ? [403, 404, 410] : [404, 410];
    return !deadStatuses.includes(r.status);
  } catch {
    return true;
  }
}

const winLive = [];
const linLive = [];
let macLive = false;

for (const [platform, arch, url] of entries) {
  if (!url) continue;
  const ok = await live(url);
  const label = platform === "macos" ? "macos" : `${platform}-${arch}`;
  console.log(`::notice::resolve: ${ok ? "live" : "DEAD"} ${label} -> ${url}`);
  if (!ok) {
    console.error(`::warning::resolve: ${label} URL not live — skipping.`);
    continue;
  }
  if (platform === "win") winLive.push({ arch, url });
  else if (platform === "linux") linLive.push({ arch, url });
  else macLive = true;
}

if (!winLive.length && !linLive.length && !macLive) {
  fail("none of the provided URLs are live on QQ's CDN — check the links.");
}

async function releaseAssets(tag) {
  const repo = process.env.GITHUB_REPOSITORY;
  if (!repo) return new Set();
  const token = process.env.GITHUB_TOKEN || process.env.GH_TOKEN;
  try {
    const r = await fetch(
      `https://api.github.com/repos/${repo}/releases/tags/${tag}`,
      {
        headers: {
          "User-Agent": "qqnt-sdk",
          Accept: "application/vnd.github+json",
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
        signal: AbortSignal.timeout(30000),
      },
    );
    if (!r.ok) return new Set();
    return new Set(((await r.json()).assets || []).map((a) => a.name));
  } catch {
    return new Set();
  }
}

const tag = `qq-${VERSION}`;
const present = await releaseAssets(tag);
const presentZips = [...present].filter((a) => a.endsWith(".zip")).sort();
const hasSlot = (slot) => presentZips.some((a) => a.endsWith(`-${slot}.zip`));

const keepSlot = (slot) => {
  if (FORCE || !hasSlot(slot)) return true;
  console.log(`::notice::resolve: ${slot} already on ${tag} — skipping.`);
  return false;
};

const winM = winLive.filter((e) => keepSlot(`windows-${e.arch}`));
const linM = linLive.filter((e) => keepSlot(`linux-${e.arch}`));
const macArches = macLive
  ? ["x64", "arm64"].filter((arch) => keepSlot(`macos-${arch}`))
  : [];

const out = {
  version: VERSION,
  tag,
  win_matrix: JSON.stringify(winM),
  linux_matrix: JSON.stringify(linM),
  macos_url: macArches.length ? MACOS_URL : "",
  macos_arches: macArches.join(" "),
  existing: presentZips.join(","),
  force: String(FORCE),
  skip: String(!winM.length && !linM.length && !macArches.length),
};

const gh = process.env.GITHUB_OUTPUT;
if (gh) {
  appendFileSync(
    gh,
    Object.entries(out)
      .map(([k, v]) => `${k}=${String(v).replace(/\r?\n/g, " ")}`)
      .join("\n") + "\n",
  );
}

console.log("=== resolve ===");
for (const [k, v] of Object.entries(out)) console.log(`${k}: ${v}`);
