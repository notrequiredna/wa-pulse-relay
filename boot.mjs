// boot.mjs — Zero-Plaintext-On-Disk Runtime Loader for Encrypted Payload
// Decrypts payload/runtime.enc (AES-256-GCM + SHA-256 integrity check) using WA_PAYLOAD_KEY
// and launches the relay runtime in tmpfs / ephemeral memory directory (chmod 600).
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import crypto from "node:crypto";
import zlib from "node:zlib";
import { spawn } from "node:child_process";

const ROOT = process.cwd();
const ENC_FILE = path.join(ROOT, "payload", "runtime.enc");
const rawKey = (process.env.WA_PAYLOAD_KEY || "").trim();

if (!rawKey) {
  console.error("[boot] Missing WA_PAYLOAD_KEY secret.");
  process.exit(1);
}
if (!fs.existsSync(ENC_FILE)) {
  console.error("[boot] Missing payload/runtime.enc.");
  process.exit(1);
}

const key = /^[0-9a-f]{64}$/i.test(rawKey)
  ? Buffer.from(rawKey, "hex")
  : crypto.createHash("sha256").update(rawKey).digest();

let env;
try {
  env = JSON.parse(fs.readFileSync(ENC_FILE, "utf8"));
} catch {
  console.error("[boot] Failed to parse encrypted envelope.");
  process.exit(1);
}

if (env.alg !== "aes-256-gcm" || !env.iv || !env.tag || !env.ct) {
  console.error("[boot] Unsupported or malformed envelope.");
  process.exit(1);
}

let sourceBuf;
try {
  const decipher = crypto.createDecipheriv(
    "aes-256-gcm",
    key,
    Buffer.from(env.iv, "base64")
  );
  decipher.setAuthTag(Buffer.from(env.tag, "base64"));
  const compressed = Buffer.concat([
    decipher.update(Buffer.from(env.ct, "base64")),
    decipher.final(),
  ]);
  sourceBuf = env.compressed ? zlib.gunzipSync(compressed) : compressed;
} catch {
  console.error("[boot] Decryption failed — invalid WA_PAYLOAD_KEY or tampered payload.");
  process.exit(1);
}

const actualHash = crypto.createHash("sha256").update(sourceBuf).digest("hex");
if (env.sha256 && actualHash !== env.sha256) {
  console.error("[boot] SHA-256 integrity mismatch.");
  process.exit(1);
}

// Stage decrypted module in RAM tmpfs (/dev/shm on Linux) if available, else os.tmpdir(), with strict mode 0600
const baseTmp = fs.existsSync("/dev/shm") ? "/dev/shm" : os.tmpdir();
const runDir = fs.mkdtempSync(path.join(baseTmp, "wap-"));
// Symlink node_modules so ESM imports resolve cleanly while source stays off the repo workspace
const nmSrc = path.join(ROOT, "node_modules");
const nmDst = path.join(runDir, "node_modules");
if (fs.existsSync(nmSrc)) {
  try { fs.symlinkSync(nmSrc, nmDst, "junction"); } catch {}
}
const entryPath = path.join(runDir, "runtime.mjs");
fs.writeFileSync(entryPath, sourceBuf, { mode: 0o600 });
fs.writeFileSync(path.join(runDir, "package.json"), JSON.stringify({ type: "module" }), { mode: 0o600 });
// Wipe sensitive buffer copy in loader memory
sourceBuf.fill(0);

const cleanup = () => {
  try { fs.rmSync(runDir, { recursive: true, force: true }); } catch {}
};

const child = spawn(process.execPath, ["--max-old-space-size=4096", entryPath], {
  stdio: "inherit",
  env: { ...process.env, WA_PULSE_ROOT: ROOT },
});

const forward = (sig) => {
  try { child.kill(sig); } catch {}
};
process.on("SIGTERM", () => forward("SIGTERM"));
process.on("SIGINT", () => forward("SIGINT"));
child.on("exit", (code, signal) => {
  cleanup();
  if (signal) process.kill(process.pid, signal);
  process.exit(code ?? 0);
});
