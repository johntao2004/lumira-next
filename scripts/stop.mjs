import { existsSync, readFileSync, unlinkSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as delay } from "node:timers/promises";
import { processGroupRunning } from "./process-group.mjs";
import { stopOfficeWorker } from "./office-worker-runtime.mjs";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const runtime = path.join(root, ".runtime");
const file = path.join(runtime, "processes.json");
const officeWorkerLogFile = path.join(runtime, "office-worker.log");

const useColor = process.stdout.isTTY && !process.env.NO_COLOR;
const paint = (code, text) => (useColor ? `\x1b[${code}m${text}\x1b[0m` : text);
const green = (t) => paint("32", t);
const yellow = (t) => paint("33", t);
const dim = (t) => paint("2", t);

console.log(yellow("-> 正在停止 Lumira 本地服务..."));
console.log(dim("   Stopping Lumira local services..."));

if (existsSync(file)) {
  const processes = JSON.parse(readFileSync(file));
  for (const { pid } of processes) {
    try {
      process.kill(-pid, "SIGTERM");
    } catch (error) {
      if (error.code !== "ESRCH") throw error;
    }
  }
  // Graceful shutdown is asynchronous; retain state until every process group exits.
  const deadline = Date.now() + 30000;
  for (;;) {
    const running = processes.filter(({ pid }) => processGroupRunning(pid));
    if (!running.length) break;
    if (Date.now() >= deadline) {
      throw new Error(
        "服务仍在停止中，请稍后重试\nScaffold is still stopping; process state retained. Retry after shutdown completes.",
      );
    }
    await delay(250);
  }
  unlinkSync(file);
}

await stopOfficeWorker("local", { logFile: officeWorkerLogFile });
console.log(green("✓ Lumira 本地服务已全部停止"));
console.log(dim("  All Lumira local services stopped."));
console.log(dim("  （外部 PostgreSQL 数据库保持运行 / External PostgreSQL database left running）"));
