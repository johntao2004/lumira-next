import {
  existsSync,
  copyFileSync,
  mkdirSync,
  readFileSync,
  writeFileSync,
  openSync,
  closeSync,
  readdirSync,
} from "node:fs";
import { spawn, spawnSync } from "node:child_process";
import path from "node:path";
import net from "node:net";
import { fileURLToPath } from "node:url";
import { startOfficeWorker, stopOfficeWorker } from "./office-worker-runtime.mjs";
import {
  buildChildEnvironment,
  readLocalRuntime,
  resolveLocalBackendPort,
  resolveWorkspaceFile,
  withLocalRuntimeLock,
} from "./local-runtime-config.mjs";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const line = "================================================================";
const formatElapsed = (ms) => `${(ms / 1000).toFixed(1)}s`;

const useColor = process.stdout.isTTY && !process.env.NO_COLOR;
const paint = (code, text) => (useColor ? `\x1b[${code}m${text}\x1b[0m` : text);
const bold = (t) => paint("1", t);
const dim = (t) => paint("2", t);
const green = (t) => paint("32", t);
const yellow = (t) => paint("33", t);
const blueBold = (t) => paint("1;34", t);
const cyan = (t) => paint("36", t);
const cyanBold = (t) => paint("1;36", t);

const banner = (zh, en) => {
  console.log(`\n${cyanBold(line)}`);
  console.log(cyanBold(`  ${zh}`));
  console.log(cyan(`  ${en}`));
  console.log(cyanBold(line));
};
const step = (num, zh, en) => {
  console.log(`${blueBold(`[${num}]`)} ${bold(zh)}`);
  console.log(dim(`      ${en}`));
};
const ok = (zh, en) => {
  console.log(green(`  ✓ ${zh}`));
  console.log(dim(`    ${en}`));
};
const info = (zh, en) => {
  console.log(yellow(`  -> ${zh}`));
  console.log(dim(`     ${en}`));
};

function readLogTail(filePath, lines = 25) {
  try {
    const content = readFileSync(filePath, "utf8").trim();
    if (!content) return "";
    return content.split(/\r?\n/).slice(-lines).join("\n");
  } catch {
    return "";
  }
}

function summarizeDatabaseUrl(dbUrl) {
  if (!dbUrl || typeof dbUrl !== "string") return "PostgreSQL (Not configured)";
  const match = /^jdbc:postgresql:\/\/(?:[^@/?]+@)?([^/?]+)\/([^?]+)/.exec(dbUrl.trim());
  if (!match) return "PostgreSQL (External)";
  return `${match[1]}/${match[2]}`;
}

await withLocalRuntimeLock(root, "start", async () => {
  const totalStart = Date.now();
  const runtime = path.join(root, ".runtime");
  const localRuntime = readLocalRuntime(root);
  const config = localRuntime.config;
  const backendPort = resolveLocalBackendPort(localRuntime, process.env);
  const frontendPort = 8010;
  const startupTimeoutMs = (() => {
    const raw = process.env.LUMIRA_LOCAL_STARTUP_TIMEOUT_MS;
    if (raw === undefined || raw === "") return 600000;
    const value = Number(raw);
    if (!Number.isInteger(value) || value < 30000 || value > 1800000)
      throw new Error(
        "LUMIRA_LOCAL_STARTUP_TIMEOUT_MS 必须是 30000 到 1800000 之间的整数\nLUMIRA_LOCAL_STARTUP_TIMEOUT_MS must be an integer from 30000 to 1800000.",
      );
    return value;
  })();

  const stateFile = path.join(runtime, "processes.json");
  const buildLogFile = path.join(runtime, "build.log");
  const officeWorkerLogFile = path.join(runtime, "office-worker.log");
  const alive = (pid) => {
    try {
      process.kill(pid, 0);
      return true;
    } catch {
      return false;
    }
  };

  async function isHttpOk(url) {
    try {
      const response = await fetch(url, { signal: AbortSignal.timeout(2000) });
      return response.status === 200;
    } catch {
      return false;
    }
  }

  if (existsSync(stateFile)) {
    const existing = JSON.parse(readFileSync(stateFile));
    const liveExisting = existing.filter((p) => alive(p.pid));
    if (liveExisting.length > 0) {
      const [backendHealthy, webHealthy] = await Promise.all([
        isHttpOk(`http://127.0.0.1:${backendPort}/actuator/health/readiness`),
        isHttpOk(`http://127.0.0.1:${frontendPort}/user/login`),
      ]);
      if (backendHealthy && webHealthy) {
        const webLoginUrl = `http://127.0.0.1:${frontendPort}/user/login`;
        const backendUrl = `http://127.0.0.1:${backendPort}`;
        banner("Lumira 本地服务已在运行", "Lumira Local Services Already Running");
        ok("检测到后端与前端均健康在线，已自动跳过重复启动", "Backend & web console are healthy; skipped restart");
        console.log(`  前端控制台 : ${cyanBold(webLoginUrl)}  ${green(`(端口: ${frontendPort})`)}`);
        console.log(dim(`  Web Console: ${webLoginUrl}  (Port: ${frontendPort})`));
        console.log(`  后端接口   : ${cyan(backendUrl)}  ${green(`(端口: ${backendPort})`)}`);
        console.log(dim(`  Backend API: ${backendUrl}  (Port: ${backendPort})`));
        console.log(dim(`  数据库 (DB): ${summarizeDatabaseUrl(config.LUMIRA_DB_URL)}`));
        console.log(`  停止服务   : ${cyan("pnpm stop")}`);
        console.log(`${cyanBold(line)}\n`);
        console.log(`Lumira scaffold ready: ${webLoginUrl}`);
        return;
      }
      info("检测到残留或异常进程，正在自动清理后重新启动...", "Stale or unhealthy processes detected; auto-healing...");
      for (const p of liveExisting) {
        try {
          process.kill(-p.pid, "SIGTERM");
        } catch {}
      }
      await new Promise((resolve) => setTimeout(resolve, 1000));
    }
  }

  for (const port of [frontendPort, backendPort]) {
    await new Promise((resolve, reject) => {
      const server = net.createServer();
      server.once("error", () =>
        reject(
          new Error(
            `端口 ${port} 已被占用，请先停止占用进程或执行 pnpm stop\nPort ${port} is occupied.`,
          ),
        ),
      );
      server.listen(port, "127.0.0.1", () => server.close(resolve));
    });
  }

  const workerUrl = localRuntime.pinned
    ? config.LUMIRA_OFFICE_WORKER_URL
    : process.env.LUMIRA_OFFICE_WORKER_URL;
  const workerToken = localRuntime.pinned
    ? config.LUMIRA_OFFICE_WORKER_TOKEN
    : process.env.LUMIRA_OFFICE_WORKER_TOKEN;
  if (Boolean(workerUrl) !== Boolean(workerToken)) {
    throw new Error(
      "请同时设置 LUMIRA_OFFICE_WORKER_URL 和 LUMIRA_OFFICE_WORKER_TOKEN，或两者均留空以使用本地隔离预览服务\nSet both LUMIRA_OFFICE_WORKER_URL and LUMIRA_OFFICE_WORKER_TOKEN, or leave both unset to start the local isolated worker.",
    );
  }

  let managedOfficeWorker = false;
  let officeWorker;

  function resolveJavaHome(env) {
    const explicit = env.LUMIRA_JAVA_HOME ?? env.JAVA_HOME;
    if (explicit && existsSync(path.join(explicit, "bin", "java"))) return explicit;
    const candidates = [
      "/opt/homebrew/opt/openjdk@25/libexec/openjdk.jdk/Contents/Home",
      "/usr/local/opt/openjdk@25/libexec/openjdk.jdk/Contents/Home",
      "/usr/lib/jvm/java-25-openjdk-amd64",
      "/usr/lib/jvm/java-25-openjdk-arm64",
    ];
    if (process.platform === "darwin") {
      const probed = spawnSync("/usr/libexec/java_home", ["-v", "25"], { encoding: "utf8" });
      if (probed.status === 0 && probed.stdout.trim()) candidates.unshift(probed.stdout.trim());
    }
    for (const candidate of candidates) {
      if (existsSync(path.join(candidate, "bin", "java"))) return candidate;
    }
    throw new Error(
      "未找到 JDK 25，请安装 OpenJDK 25 或设置 JAVA_HOME\nJDK 25 not found. Install OpenJDK 25 or set JAVA_HOME before starting Lumira.",
    );
  }

  function runQuietBuild(zhLabel, enLabel, command, args, extraEnv = {}) {
    info(`${zhLabel}...`, `${enLabel}...`);
    mkdirSync(runtime, { recursive: true });
    const fd = openSync(buildLogFile, "a", 0o600);
    let result;
    try {
      result = spawnSync(command, args, {
        cwd: root,
        env: { ...process.env, ...extraEnv },
        stdio: ["ignore", fd, fd],
      });
    } finally {
      closeSync(fd);
    }
    if (result.error || result.status !== 0) {
      const tail = readLogTail(buildLogFile, 30);
      const detail = result.error ? result.error.message : `exit ${result.status ?? "unknown"}`;
      throw new Error(
        `${zhLabel}失败 (${detail})，日志: .runtime/build.log\n${enLabel} failed (${detail}). Log: .runtime/build.log${tail ? `\n${tail}` : ""}`,
      );
    }
  }

  banner("Lumira 本地服务启动中", "Starting Lumira Local Services");

  const step1Start = Date.now();
  step("1/4", "检查运行环境与构建产物...", "Checking environment & build artifacts...");
  const javaHome = resolveJavaHome(process.env);
  const java = path.join(javaHome, "bin/java");
  const node = process.execPath;
  const [nodeMajor, nodeMinor, nodePatch] = process.versions.node.split(".").map(Number);
  if (nodeMajor !== 26 || nodeMinor < 15 || (nodeMinor === 15 && nodePatch < 1)) {
    throw new Error(
      `需要原生 Node.js >=26.15.1 <27，当前版本 ${process.versions.node}\nLumira requires native Node.js >=26.15.1 <27 (patched for CVE-2026-143945); received ${process.versions.node}.`,
    );
  }

  let backendJar;
  if (localRuntime.pin?.artifact) {
    backendJar = resolveWorkspaceFile(root, localRuntime.pin.artifact.path, "backend JAR");
  } else {
    const jarDir = path.join(root, "backend/target");
    let jars = existsSync(jarDir)
      ? readdirSync(jarDir).filter((f) => f.endsWith(".jar") && !f.endsWith(".jar.original"))
      : [];
    if (jars.length !== 1) {
      runQuietBuild(
        "正在首次编译后端服务包（仅缺少产物时执行）",
        "Building backend JAR (first-time artifact setup)",
        path.join(root, "backend/mvnw"),
        ["-f", "pom.xml", "-pl", "backend", "-am", "-B", "-DskipTests", "clean", "package"],
        { JAVA_HOME: javaHome },
      );
      jars = existsSync(jarDir)
        ? readdirSync(jarDir).filter((f) => f.endsWith(".jar") && !f.endsWith(".jar.original"))
        : [];
    }
    if (jars.length !== 1) {
      throw new Error(
        "后端 JAR 产物数量异常，请检查 .runtime/build.log\nBuild exactly one backend jar first.",
      );
    }
    // Run an isolated artifact: Maven may replace target JARs while this process is alive.
    backendJar = path.join(runtime, `platform-server-${Date.now()}.jar`);
    copyFileSync(path.join(jarDir, jars[0]), backendJar);
  }

  if (!localRuntime.pinned) {
    const bootstrapFile = path.join(root, "plugins/bootstrap.json");
    if (existsSync(bootstrapFile)) {
      const bootstrapIds = JSON.parse(readFileSync(bootstrapFile, "utf8"));
      const missingPlugin = bootstrapIds.some((id) => {
        const manifestPath = path.join(root, "plugins", id, "plugin.json");
        if (!existsSync(manifestPath)) return false;
        const { version } = JSON.parse(readFileSync(manifestPath, "utf8"));
        return !existsSync(
          path.join(root, "plugins", id, "dist", `${id}-${version}.lumira-plugin.zip`),
        );
      });
      if (missingPlugin) {
        runQuietBuild(
          "正在构建内置核心插件包",
          "Building core platform plugins",
          node,
          [path.join(root, "scripts/build-plugins.mjs")],
          { JAVA_HOME: javaHome },
        );
      }
    }
  }

  const maxCli = path.join(root, "apps/web/node_modules/@umijs/max/bin/max.js");
  if (!existsSync(maxCli)) {
    runQuietBuild(
      "正在安装前端依赖包",
      "Installing frontend dependencies",
      "pnpm",
      ["install", "--frozen-lockfile"],
    );
  }

  const pluginInventory = localRuntime.pinned
    ? await import("./local-plugin-inventory.mjs")
    : null;
  if (localRuntime.pinned) {
    await pluginInventory.assertLocalPluginInventory({ root, config });
  }
  const s1 = formatElapsed(Date.now() - step1Start);
  ok(`环境与构建产物就绪 (${s1})`, `Environment & artifacts ready (${s1})`);

  const processes = [];
  function launch(name, command, args, cwd, extraEnv = {}) {
    const fd = openSync(path.join(runtime, `${name}.log`), "w", 0o600);
    const cookieSecure = localRuntime.pinned
      ? config.LUMIRA_COOKIE_SECURE ?? "false"
      : process.env.LUMIRA_COOKIE_SECURE ?? config.LUMIRA_COOKIE_SECURE ?? "false";
    const childEnv = buildChildEnvironment(process.env, config, {
      pinned: localRuntime.pinned,
      service: name,
      extra: { ...extraEnv, LUMIRA_COOKIE_SECURE: cookieSecure },
    });
    const child = spawn(command, args, {
      cwd,
      env: childEnv,
      detached: true,
      stdio: ["ignore", fd, fd],
    });
    child.on("error", (error) => console.error(name, error.message));
    closeSync(fd);
    child.unref();
    if (!child.pid) throw new Error(`Unable to start ${name}`);
    processes.push({ name, pid: child.pid });
    writeFileSync(stateFile, JSON.stringify(processes));
  }

  try {
    const step2Start = Date.now();
    step("2/4", "启动文档预览服务...", "Starting Office Preview Worker...");
    if (workerUrl) {
      officeWorker = { url: workerUrl, token: workerToken };
      ok(`使用外部文档预览服务 (${officeWorker.url})`, `Using external Office Worker (${officeWorker.url})`);
    } else {
      managedOfficeWorker = true;
      writeFileSync(officeWorkerLogFile, "", { mode: 0o600 });
      officeWorker = await startOfficeWorker({
        logFile: officeWorkerLogFile,
        onProgress: ({ building, hostPort }) => {
          if (building) {
            info(
              "首次构建文档预览 Docker 镜像（仅首次约 2–3 分钟，后续启动仅需数秒）...",
              "Building Office Worker image (first run ~2–3 min; subsequent starts take seconds)...",
            );
          } else {
            info(
              `启动文档预览隔离容器（端口 ${hostPort}）...`,
              `Starting isolated Office Worker containers (port ${hostPort})...`,
            );
          }
        },
      });
      const s2 = formatElapsed(Date.now() - step2Start);
      ok(`文档预览服务已就绪 (${officeWorker.url}, ${s2})`, `Office Worker ready (${officeWorker.url}, ${s2})`);
    }

    const step3Start = Date.now();
    step("3/4", `启动后端 API 服务 (端口 ${backendPort})...`, `Starting Backend API Server (Port ${backendPort})...`);
    launch("backend", java, ["-jar", backendJar], root, {
      LUMIRA_OFFICE_WORKER_URL: officeWorker.url,
      LUMIRA_OFFICE_WORKER_TOKEN: officeWorker.token,
    });

    const productionWeb = process.env.LUMIRA_WEB_MODE === "production";
    if (productionWeb) {
      const productionIndex = path.join(root, "apps/web/dist/index.html");
      if (!existsSync(productionIndex)) {
        throw new Error(
          "请先构建前端生产产物（pnpm build）\nBuild the Umi web app before starting the production preview.",
        );
      }
      launch(
        "web",
        node,
        [maxCli, "preview", "--host", "127.0.0.1", "--port", String(frontendPort)],
        path.join(root, "apps/web"),
        { NODE_ENV: "production" },
      );
    } else {
      launch("web", node, [maxCli, "dev"], path.join(root, "apps/web"), {
        PORT: String(frontendPort),
        HOST: "127.0.0.1",
        STRICT_PORT: String(frontendPort),
      });
    }

    const waitChecks = [
      {
        name: "backend",
        url: `http://127.0.0.1:${backendPort}/actuator/health/readiness`,
        timeoutMs: Math.min(startupTimeoutMs, 180000),
        verifyWebAssets: false,
        onReady: (elapsed) => {
          ok(`后端 API 已就绪 (http://127.0.0.1:${backendPort}, ${elapsed})`, `Backend API ready (http://127.0.0.1:${backendPort}, ${elapsed})`);
          step("4/4", `启动前端控制台 (端口 ${frontendPort})...`, `Starting Web Console (Port ${frontendPort})...`);
        },
      },
      {
        name: "web",
        url: `http://127.0.0.1:${frontendPort}/user/login`,
        timeoutMs: startupTimeoutMs,
        verifyWebAssets: !productionWeb,
        onReady: (elapsed) => {
          ok(`前端控制台已就绪 (http://127.0.0.1:${frontendPort}, ${elapsed})`, `Web Console ready (http://127.0.0.1:${frontendPort}, ${elapsed})`);
        },
      },
    ];

    let checkStart = step3Start;
    for (const check of waitChecks) {
      const deadline = Date.now() + check.timeoutMs;
      let ready = false;
      while (Date.now() < deadline) {
        const exited = processes.find((p) => !alive(p.pid));
        if (exited) {
          const logPath = path.join(runtime, `${exited.name}.log`);
          const tail = readLogTail(logPath, 20);
          throw new Error(
            `服务 ${exited.name} 异常退出，请查看 .runtime/${exited.name}.log\nService "${exited.name}" exited unexpectedly; inspect .runtime/${exited.name}.log.${tail ? `\n${tail}` : ""}`,
          );
        }
        try {
          const response = await fetch(check.url, {
            signal: AbortSignal.timeout(3000),
          });
          let assetsReady = true;
          if (response.status === 200 && check.verifyWebAssets) {
            for (const asset of ["/umi.js", "/umi.css"]) {
              try {
                const assetResponse = await fetch(`http://127.0.0.1:${frontendPort}${asset}`, {
                  signal: AbortSignal.timeout(3000),
                  redirect: "error",
                });
                if (assetResponse.status !== 200) assetsReady = false;
              } catch {
                assetsReady = false;
              }
            }
          }
          if (response.status === 200 && assetsReady) {
            ready = true;
            break;
          }
        } catch {}
        await new Promise((resolve) => setTimeout(resolve, 500));
      }
      if (!ready) {
        const error = new Error(
          `服务就绪超时: ${check.url}（进程已保留，请查看 .runtime/${check.name}.log）\nReadiness timeout: ${check.url} (services retained; check .runtime/${check.name}.log)`,
        );
        error.code = "READINESS_TIMEOUT";
        throw error;
      }
      check.onReady(formatElapsed(Date.now() - checkStart));
      checkStart = Date.now();
    }

    if (localRuntime.pinned) {
      await pluginInventory.assertLocalPluginInventory({ root, config });
    }

    const totalElapsed = formatElapsed(Date.now() - totalStart);
    const webLoginUrl = `http://127.0.0.1:${frontendPort}/user/login`;
    const backendUrl = `http://127.0.0.1:${backendPort}`;
    const workerPortMatch = /:(\d+)$/.exec(officeWorker.url.replace(/\/$/, ""));
    const workerPortLabel = workerPortMatch ? green(` (端口: ${workerPortMatch[1]})`) : "";
    const workerPortEn = workerPortMatch ? ` (Port: ${workerPortMatch[1]})` : "";

    banner(`Lumira 启动成功 (${totalElapsed})`, `Lumira is Ready (${totalElapsed})`);
    console.log(`  前端控制台 : ${cyanBold(webLoginUrl)}  ${green(`(端口: ${frontendPort})`)}`);
    console.log(dim(`  Web Console: ${webLoginUrl}  (Port: ${frontendPort})`));
    console.log(`  后端接口   : ${cyan(backendUrl)}  ${green(`(端口: ${backendPort})`)}`);
    console.log(dim(`  Backend API: ${backendUrl}  (Port: ${backendPort})`));
    console.log(`  文档预览   : ${cyan(officeWorker.url)}${workerPortLabel}`);
    console.log(dim(`  Office     : ${officeWorker.url}${workerPortEn}`));
    console.log(dim(`  健康检查 (Health): ${backendUrl}/actuator/health/readiness`));
    console.log(dim(`  数据库 (PostgreSQL): ${summarizeDatabaseUrl(config.LUMIRA_DB_URL)}`));
    console.log("");
    console.log(dim("  运行日志 (Logs) : .runtime/backend.log, .runtime/web.log, .runtime/office-worker.log"));
    console.log(`  停止服务 (Stop) : ${cyan("pnpm stop")}`);
    console.log(`  查看状态 (Stat) : ${cyan("pnpm status")}`);
    console.log(`${cyanBold(line)}\n`);
    console.log(`Lumira scaffold ready: ${webLoginUrl}`);
  } catch (error) {
    if (error.code === "READINESS_TIMEOUT") throw error;
    for (const p of processes) {
      try {
        process.kill(-p.pid, "SIGTERM");
      } catch {}
    }
    if (managedOfficeWorker) {
      try {
        await stopOfficeWorker("local", { logFile: officeWorkerLogFile });
      } catch (cleanupError) {
        console.error(
          `文档预览容器清理失败: ${cleanupError.message}\nOffice worker cleanup failed: ${cleanupError.message}`,
        );
      }
    }
    throw error;
  }
});
