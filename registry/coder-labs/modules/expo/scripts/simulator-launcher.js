// Serves the coder-labs/expo module's simulator apps. Opening an app starts an
// Expo Simulators session that loads the project in Expo Go, then embeds the
// session's live preview in the page. A running session is reused.
//
// Sessions cost simulator minutes, so a monitor loop stops a session when no
// page has shown it for UNVIEWED_TIMEOUT_MINUTES, notices sessions that ended
// on their own, and stops sessions tagged with this workspace that the
// launcher does not track. `node simulator-launcher.js stop-all` stops every
// session of this workspace, including one that is still starting; the module
// runs it when the workspace stops.
"use strict";

const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");
const { execFile } = require("node:child_process");

const config = {
  port: Number(process.env.LAUNCHER_PORT),
  projectDir: process.env.PROJECT_DIR,
  moduleDir: process.env.MODULE_DIR,
  platforms: (process.env.PLATFORMS || "").split(/\s+/).filter(Boolean),
  maxDurationMinutes: process.env.MAX_DURATION_MINUTES || "",
  maxIdleMinutes: process.env.MAX_IDLE_MINUTES || "",
  unviewedTimeoutMs: Number(process.env.UNVIEWED_TIMEOUT_MINUTES || 0) * 60000,
  monitorIntervalMs: Number(process.env.MONITOR_INTERVAL_SECONDS || 60) * 1000,
  // Marks this agent's sessions so they can be found after the launcher loses
  // its state. Each agent of a workspace runs its own launcher.
  workspaceTag: process.env.CODER_WORKSPACE_ID
    ? [
        "coder-workspace",
        process.env.CODER_WORKSPACE_ID,
        process.env.CODER_WORKSPACE_AGENT_NAME,
      ]
        .filter(Boolean)
        .join("-")
        // EAS stores tags in lowercase, and agent names may have capitals.
        .toLowerCase()
    : "",
};
const helper = path.join(config.moduleDir, "bin", "coder-expo");
const stateDir = path.join(config.moduleDir, "simulators");
const pidPath = path.join(config.moduleDir, "simulator-launcher.pid");
const childEnv = {
  ...process.env,
  PATH: [
    path.join(config.moduleDir, "npm-global", "bin"),
    process.env.PATH,
  ].join(":"),
};
const platformNames = { ios: "iOS Simulator", android: "Android Simulator" };
// Sessions that have not ended. Anything else means the session is gone.
const activeStatuses = ["new", "queued", "starting", "in-progress"];

const log = (...args) => console.log(new Date().toISOString(), ...args);

// eas calls get less time while the workspace stops, so stopping fits in the
// stop script's timeout.
let callTimeoutMs = 5 * 60 * 1000;

const run = (command, args, options = {}) =>
  new Promise((resolve) => {
    const child = execFile(
      command,
      args,
      {
        cwd: config.projectDir,
        env: childEnv,
        maxBuffer: 16 * 1024 * 1024,
        timeout: options.timeout ?? callTimeoutMs,
        killSignal: options.killSignal ?? "SIGTERM",
      },
      (error, stdout, stderr) =>
        resolve({
          ok: !error,
          stdout: String(stdout),
          stderr: [String(stderr), error && !stderr ? error.message : ""]
            .filter(Boolean)
            .join("\n"),
        }),
    );
    options.onSpawn?.(child);
  });

const tail = (text, lines = 15) =>
  text.trim().split("\n").slice(-lines).join("\n");

// Per platform, one of:
//   { status: "idle", stopped?, ended?, unviewed? }
//   { status: "starting", startedAt, child?, cancelled? }
//   { status: "ready", id, previewUrl, sessionUrl, startedAt, stopError? }
//   { status: "stopping", id }
//   { status: "error", error, details }
// Operations replace the object instead of mutating it, and only publish a
// result when the object they began with is still current.
const sessions = {};
const statePath = (platform) => path.join(stateDir, `${platform}.json`);

const loadState = (platform) => {
  try {
    const saved = JSON.parse(fs.readFileSync(statePath(platform), "utf8"));
    if (saved.id && saved.previewUrl) return { status: "ready", ...saved };
  } catch {}
  return { status: "idle" };
};

const saveState = (platform, session) => {
  fs.mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  const { id, previewUrl, sessionUrl, startedAt } = session;
  fs.writeFileSync(
    statePath(platform),
    JSON.stringify({ id, previewUrl, sessionUrl, startedAt }),
    { mode: 0o600 },
  );
};

const clearState = (platform) =>
  fs.rmSync(statePath(platform), { force: true });

for (const platform of config.platforms)
  sessions[platform] = loadState(platform);

// Replaces the platform's session only if `from` is still current.
const settle = (platform, from, next) => {
  if (sessions[platform] !== from) return false;
  sessions[platform] = next;
  return true;
};

// Lists this workspace's sessions that have not ended, or returns null when
// EAS cannot be asked.
const listActive = async () => {
  const args = ["simulator:list", "--json", "--limit", "50"];
  args.push("--tag", config.workspaceTag || "coder");
  for (const status of activeStatuses) args.push("--status", status);
  const result = await run("eas", args);
  if (!result.ok) return null;
  try {
    return JSON.parse(result.stdout).sessions;
  } catch {
    return null;
  }
};

const stopSession = async (id) => {
  const result = await run("eas", [
    "simulator:stop",
    "--id",
    id,
    "--non-interactive",
  ]);
  if (!result.ok)
    log(`could not stop session ${id}: ${tail(result.stderr, 3)}`);
  return result;
};

const busy = (platform) =>
  ["starting", "stopping"].includes(sessions[platform]?.status);

// Simulators run in Expo's cloud, so they load the app from Metro's public URL.
const preflight = async () => {
  if (!fs.existsSync(path.join(config.projectDir, "package.json"))) {
    return `No Expo project was found in ${config.projectDir}.`;
  }
  if (!(await run(helper, ["status"])).ok) {
    return "Metro is not running. Open the Expo app to start it, or set start_metro = true on the module.";
  }
  const url = (await run(helper, ["url"])).stdout.trim();
  try {
    const response = await fetch(`${url}/status`, {
      redirect: "manual",
      signal: AbortSignal.timeout(10000),
    });
    if (
      response.ok &&
      (await response.text()).includes("packager-status:running")
    )
      return null;
  } catch {}
  return `Simulators load the app from ${url}, but it is not reachable without signing in to Coder. Set share = "public" on the expo module, or use metro_connection = "tunnel".`;
};

let shuttingDown = false;

// Whether the monitor should look for untracked sessions: at launch, and after
// anything that may have left a session running without the launcher knowing
// its ID. Failed looks back off, because they fail until the project is linked
// to EAS and a token is set.
let needsSweep = true;
let sweepFailures = 0;
let nextSweepAt = 0;
const requestSweep = () => {
  needsSweep = true;
  nextSweepAt = 0;
};

const start = async (platform, origin) => {
  const session = { status: "starting", startedAt: new Date().toISOString() };
  sessions[platform] = session;
  const stopped = { status: "idle", stopped: true };
  const fail = (error, details = "") => {
    log(`${platform}: ${error}`);
    return settle(platform, session, { status: "error", error, details });
  };
  log(`${platform}: starting a session`);

  const problem = await preflight();
  if (session.cancelled) return settle(platform, session, stopped);
  if (problem) return fail(problem);

  // eas writes the session token to .env.eas-simulator in the project.
  await run(helper, ["exclude-env", config.projectDir]);
  const openUrl = (await run(helper, ["expo-go-url"])).stdout.trim();
  if (session.cancelled) return settle(platform, session, stopped);
  const args = [
    "simulator:start",
    "--platform",
    platform,
    "--expo-go",
    "--open-url",
    openUrl,
    "--frame-ancestor",
    origin,
    "--name",
    `Coder ${process.env.CODER_WORKSPACE_NAME || "workspace"} ${platform}`,
    "--tag",
    "coder",
    ...(config.workspaceTag ? ["--tag", config.workspaceTag] : []),
    "--json",
    "--non-interactive",
  ];
  if (config.maxDurationMinutes)
    args.push("--max-duration-minutes", config.maxDurationMinutes);
  if (config.maxIdleMinutes)
    args.push("--max-idle-time-minutes", config.maxIdleMinutes);

  // On SIGINT, eas stops the session it created before it exits, so both
  // cancelling and the timeout use it. Time in the queue has no limit in eas.
  const result = await run("eas", args, {
    timeout: 30 * 60 * 1000,
    killSignal: "SIGINT",
    onSpawn: (child) => (session.child = child),
  });
  session.child = null;
  let output;
  try {
    output = JSON.parse(result.stdout);
  } catch {}
  const id = output?.id;
  const previewUrl = output?.remoteConfig?.previewApiUrl;

  // eas may have created a session it could not stop or report, for example
  // when the create response was lost, so look for one.
  if (!(result.ok && id && previewUrl && !session.cancelled)) {
    if (id) {
      log(`${platform}: stopping session ${id}, which cannot be shown`);
      await stopSession(id);
    }
    requestSweep();
  }
  if (session.cancelled) {
    log(`${platform}: start cancelled`);
    return settle(platform, session, stopped);
  }
  if (!result.ok || !id || !previewUrl) {
    return fail(
      "Expo Simulators could not start a session.",
      tail(result.stderr),
    );
  }
  const ready = {
    status: "ready",
    id,
    previewUrl,
    sessionUrl: output.deviceRunSessionUrl,
    startedAt: session.startedAt,
  };
  try {
    saveState(platform, ready);
  } catch (err) {
    log(`${platform}: could not save the session state: ${err}`);
  }
  settle(platform, session, ready);
  log(`${platform}: session ${id} is ready`);
};

// Stops the platform's session. A session that is still starting is cancelled.
// When EAS does not confirm the stop, the session stays tracked, so the next
// stop request or the monitor retries.
const stop = async (platform, reason = {}) => {
  const session = sessions[platform];
  if (session.status === "starting") {
    // A second SIGINT makes eas exit before it stops the session.
    if (!session.cancelled) {
      log(`${platform}: cancelling the start`);
      session.cancelled = true;
      session.child?.kill("SIGINT");
    }
    return;
  }
  if (session.status !== "ready") {
    if (session.status !== "stopping")
      settle(platform, session, { status: "idle", stopped: true, ...reason });
    return;
  }
  const stopping = { status: "stopping", id: session.id };
  sessions[platform] = stopping;
  log(`${platform}: stopping session ${session.id}`);
  const result = await stopSession(session.id);
  if (result.ok) {
    clearState(platform);
    settle(platform, stopping, { status: "idle", stopped: true, ...reason });
  } else {
    settle(platform, stopping, {
      ...session,
      stopError: tail(result.stderr, 3) || "eas simulator:stop failed",
    });
  }
};

// The page asks for the session every 30s or less while it is open.
const launchedAt = Date.now();
const viewedAt = {};
const monitor = async () => {
  for (const platform of config.platforms) {
    const unviewedFor = Date.now() - (viewedAt[platform] ?? launchedAt);
    if (
      config.unviewedTimeoutMs > 0 &&
      sessions[platform].status === "ready" &&
      unviewedFor > config.unviewedTimeoutMs
    ) {
      log(
        `${platform}: no page has shown the session for ${Math.round(unviewedFor / 1000)}s`,
      );
      await stop(platform, { unviewed: true });
    }
  }

  const tracked = () =>
    config.platforms.filter((p) => sessions[p].status === "ready");
  if (!tracked().length && (!needsSweep || Date.now() < nextSweepAt)) return;
  const before = Object.fromEntries(
    config.platforms.map((p) => [p, sessions[p]]),
  );
  // A request made while this look runs stays set for the next one.
  const sweeping = needsSweep;
  needsSweep = false;
  const active = await listActive();
  if (!active) {
    if (sweeping) {
      needsSweep = true;
      sweepFailures++;
      const delay = Math.min(
        30 * 60 * 1000,
        config.monitorIntervalMs * 2 ** sweepFailures,
      );
      nextSweepAt = Date.now() + delay;
      if (sweepFailures === 1) {
        log("could not list simulator sessions; retrying with backoff");
      }
    }
    return;
  }
  sweepFailures = 0;
  const activeIds = new Set(active.map((s) => s.id));

  // Sessions that reached their idle or duration limit, or were stopped
  // elsewhere.
  for (const platform of tracked()) {
    const session = sessions[platform];
    if (session !== before[platform] || activeIds.has(session.id)) continue;
    log(`${platform}: session ${session.id} has ended`);
    clearState(platform);
    settle(platform, session, { status: "idle", ended: true });
  }

  if (!config.workspaceTag) return;
  // A session that is starting or stopping may be listed but not tracked yet.
  if (config.platforms.some(busy)) {
    if (sweeping) needsSweep = true;
    return;
  }
  const trackedIds = new Set(config.platforms.map((p) => sessions[p].id));
  const untracked = active.filter((s) => !trackedIds.has(s.id));
  const results = await Promise.all(
    untracked.map((session) => {
      log(`stopping untracked session ${session.id}`);
      return stopSession(session.id);
    }),
  );
  if (results.some((result) => !result.ok)) needsSweep = true;
};

let monitoring = null;
const runMonitor = () => {
  monitoring ??= monitor()
    .catch((err) => log(`monitor failed: ${err}`))
    .finally(() => (monitoring = null));
  return monitoring;
};

const readJSON = (req) =>
  new Promise((resolve) => {
    let body = "";
    req.on("data", (chunk) => (body += chunk));
    req.on("end", () => {
      try {
        resolve(JSON.parse(body || "{}"));
      } catch {
        resolve(null);
      }
    });
  });

const sendJSON = (res, status, value) => {
  res.writeHead(status, {
    "content-type": "application/json",
    "cache-control": "no-store",
  });
  res.end(JSON.stringify(value));
};

const publicView = (session) => ({
  status:
    session.status === "starting" && session.cancelled
      ? "stopping"
      : session.status,
  previewUrl: session.previewUrl,
  startedAt: session.startedAt,
  error: session.error,
  details: session.details,
  stopError: session.stopError,
  ended: session.ended,
  stopped: session.stopped,
  unviewed: session.unviewed,
});

const handleAPI = async (req, res, url) => {
  // The preview URL carries a token that controls the device, and starting a
  // session costs simulator minutes, so only this page may use the API.
  // Browsers send Sec-Fetch-Site; other apps of the same Coder user are
  // "same-site", which Coder's CORS rules would otherwise let through.
  const fetchSite = req.headers["sec-fetch-site"];
  if (fetchSite && fetchSite !== "same-origin") {
    return sendJSON(res, 403, { error: "cross-origin request" });
  }
  const platform = url.searchParams.get("platform");
  if (!config.platforms.includes(platform))
    return sendJSON(res, 404, { error: "unknown platform" });
  viewedAt[platform] = Date.now();

  if (req.method === "GET" && url.pathname === "/api/session") {
    return sendJSON(res, 200, publicView(sessions[platform]));
  }
  if (req.method !== "POST")
    return sendJSON(res, 405, { error: "method not allowed" });

  // Cross-site forms cannot send JSON without a CORS preflight.
  if (!String(req.headers["content-type"]).startsWith("application/json")) {
    return sendJSON(res, 415, { error: "expected application/json" });
  }
  const body = await readJSON(req);
  const origin = body?.origin;
  if (typeof origin !== "string" || !/^https?:\/\/[^/\s]+$/.test(origin)) {
    return sendJSON(res, 400, { error: "invalid origin" });
  }
  if (req.headers.origin && req.headers.origin !== origin) {
    return sendJSON(res, 403, { error: "origin mismatch" });
  }

  if (url.pathname === "/api/start") {
    if (shuttingDown) {
      return sendJSON(res, 503, { error: "the workspace is stopping" });
    }
    const status = sessions[platform].status;
    if (status === "idle" || status === "error") {
      start(platform, origin).catch((err) => {
        log(`${platform}: start failed: ${err}`);
        requestSweep();
        sessions[platform] = {
          status: "error",
          error: "The launcher failed to start a session.",
          details: String(err),
        };
      });
    }
    return sendJSON(res, 202, publicView(sessions[platform]));
  }
  if (url.pathname === "/api/stop") {
    await stop(platform);
    return sendJSON(res, 200, publicView(sessions[platform]));
  }
  return sendJSON(res, 404, { error: "not found" });
};

const page = (platform) => `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${platformNames[platform] || "Expo Simulators"}</title>
<style>
  :root { color-scheme: dark; font-family: system-ui, sans-serif; }
  body { margin: 0; height: 100vh; display: flex; flex-direction: column; background: #0d0d0f; color: #e8e8ea; }
  header { display: flex; align-items: center; gap: 12px; padding: 8px 14px; border-bottom: 1px solid #26262b; }
  header h1 { font-size: 15px; margin: 0; font-weight: 600; }
  #status { color: #9a9aa3; font-size: 13px; flex: 1; }
  button { background: #1f1f24; color: inherit; border: 1px solid #34343b; border-radius: 6px; padding: 5px 10px; font-size: 13px; cursor: pointer; }
  button:hover { background: #2a2a31; }
  button:disabled { opacity: 0.5; cursor: default; }
  a.button { color: inherit; }
  main { flex: 1; display: flex; align-items: center; justify-content: center; min-height: 0; }
  iframe { width: 100%; height: 100%; border: 0; }
  .message { max-width: 640px; padding: 24px; text-align: center; line-height: 1.5; }
  pre { text-align: left; white-space: pre-wrap; background: #16161a; padding: 12px; border-radius: 6px; font-size: 12px; }
  .hidden { display: none; }
</style>
</head>
<body>
<header>
  <h1 id="title"></h1>
  <span id="status"></span>
  <button id="restart" class="hidden">Restart</button>
  <button id="stop" class="hidden">Stop</button>
</header>
<main id="main"></main>
<script>
  const names = ${JSON.stringify(platformNames)};
  const platforms = ${JSON.stringify(config.platforms)};
  const unviewedMinutes = ${JSON.stringify(config.unviewedTimeoutMs / 60000)};
  const platform = new URLSearchParams(location.search).get("platform");
  const $ = (id) => document.getElementById(id);
  const main = $("main");
  let shown = null;
  let timer = null;
  let pending = false;

  const api = (action, method = "POST") =>
    fetch("api/" + action + "?platform=" + encodeURIComponent(platform), {
      method,
      headers: method === "POST" ? { "content-type": "application/json" } : {},
      body: method === "POST" ? JSON.stringify({ origin: location.origin }) : undefined,
    }).then((r) => r.json());

  const message = (html) => {
    shown = null;
    main.innerHTML = '<div class="message">' + html + "</div>";
  };
  const escape = (text) => String(text).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
  const startButton = (label) => '<p><button onclick="begin()">' + label + "</button></p>";

  const render = (session) => {
    clearTimeout(timer);
    const ready = session.status === "ready";
    $("stop").classList.toggle("hidden", !ready && session.status !== "starting");
    $("restart").classList.toggle("hidden", !ready);
    $("stop").disabled = $("restart").disabled = pending;
    if (ready) {
      $("status").textContent = session.stopError
        ? "Expo Simulators did not confirm the stop: " + session.stopError
        : unviewedMinutes > 0
          ? "Running in Expo Simulators. The session stops " + unviewedMinutes + " minutes after you close this page."
          : "Running in Expo Simulators until you stop it or it reaches its idle or duration limit.";
      if (shown !== session.previewUrl) {
        main.innerHTML = "";
        const frame = document.createElement("iframe");
        frame.src = session.previewUrl;
        frame.allow = "clipboard-read; clipboard-write; fullscreen";
        main.appendChild(frame);
        shown = session.previewUrl;
      }
      timer = setTimeout(refresh, 30000);
    } else if (session.status === "starting") {
      const seconds = Math.round((Date.now() - Date.parse(session.startedAt)) / 1000);
      $("status").textContent = "Starting...";
      message("<p>Starting " + names[platform] + " in Expo Simulators and opening the app in Expo Go.</p><p>This usually takes under a minute. " + seconds + "s</p>");
      timer = setTimeout(refresh, 2000);
    } else if (session.status === "stopping") {
      $("status").textContent = "Stopping...";
      message("<p>Stopping the session.</p>");
      timer = setTimeout(refresh, 2000);
    } else if (session.status === "error") {
      $("status").textContent = "Could not start";
      message("<p>" + escape(session.error) + "</p>" + (session.details ? "<pre>" + escape(session.details) + "</pre>" : "") + startButton("Try again"));
    } else {
      $("status").textContent = session.stopped ? "Stopped" : session.ended ? "Session ended" : "";
      const why = session.ended
        ? "<p>The session ended after its idle or duration limit.</p>"
        : session.unviewed
          ? "<p>The session was stopped because no page showed it.</p>"
          : "";
      message(why + startButton("Start " + names[platform]));
    }
  };

  const act = (label, action) => {
    if (pending) return;
    pending = true;
    $("status").textContent = label;
    $("stop").disabled = $("restart").disabled = true;
    action()
      .then(render, () => (timer = setTimeout(refresh, 2000)))
      .finally(() => {
        pending = false;
        $("stop").disabled = $("restart").disabled = false;
      });
  };
  const refresh = () => api("session", "GET").then(render).catch(() => (timer = setTimeout(refresh, 5000)));
  const begin = () => act("Starting...", () => api("start"));
  $("stop").onclick = () => act("Stopping...", () => api("stop"));
  $("restart").onclick = () => act("Restarting...", () => api("stop").then((s) => (s.status === "idle" ? api("start") : s)));

  if (!platforms.includes(platform)) {
    $("title").textContent = "Expo Simulators";
    message(platforms.map((p) => '<p><a class="button" href="?platform=' + p + '">' + names[p] + "</a></p>").join(""));
  } else {
    $("title").textContent = names[platform];
    document.title = names[platform];
    // Opening the app starts a session. Reloading the page or going back to
    // it does not, so a session that ended or was stopped stays stopped.
    const navigation = performance.getEntriesByType("navigation")[0];
    const opened = !navigation || navigation.type === "navigate";
    api("session", "GET").then((session) =>
      opened && (session.status === "idle" || session.status === "error") ? begin() : render(session),
    );
  }
</script>
</body>
</html>
`;

const server = http.createServer((req, res) => {
  let url;
  try {
    url = new URL(req.url, "http://localhost");
  } catch {
    return sendJSON(res, 400, { error: "invalid URL" });
  }
  if (url.pathname === "/healthz") return sendJSON(res, 200, { ok: true });
  if (url.pathname.startsWith("/api/")) {
    return handleAPI(req, res, url).catch((err) =>
      sendJSON(res, 500, { error: String(err) }),
    );
  }
  res.writeHead(200, {
    "content-type": "text/html; charset=utf-8",
    "cache-control": "no-store",
    // Framing would let another page start sessions with the owner's cookies.
    "content-security-policy": "frame-ancestors 'none'",
    "x-frame-options": "DENY",
  });
  res.end(page(url.searchParams.get("platform")));
});

// Stops every session, cancelling starts in progress, then exits. Runs on
// SIGTERM, which `stop-all` sends when the workspace stops.
const shutdown = async () => {
  if (shuttingDown) return;
  shuttingDown = true;
  callTimeoutMs = 10000;
  log("stopping all sessions");
  server.close();
  // Cancelled starts stop their sessions within this deadline.
  const deadline = Date.now() + 20000;
  await Promise.all(config.platforms.map((p) => stop(p)));
  while (config.platforms.some(busy) && Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  await Promise.all(
    config.platforms
      .filter((p) => sessions[p].status === "ready")
      .map((p) => stop(p)),
  );
  await monitoring;
  requestSweep();
  await monitor().catch((err) => log(`final sweep failed: ${err}`));
  // Without the pid file, stop-all trusts that every session stopped.
  const clean =
    !needsSweep &&
    config.platforms.every(
      (p) => sessions[p].status === "idle" || sessions[p].status === "error",
    );
  if (clean) fs.rmSync(pidPath, { force: true });
  else log("some sessions may still be running");
  process.exit(0);
};

const isLauncher = (pid) => {
  try {
    return fs
      .readFileSync(`/proc/${pid}/cmdline`, "utf8")
      .includes("simulator-launcher.js");
  } catch {
    return false;
  }
};

const readPid = () => {
  try {
    return Number(fs.readFileSync(pidPath, "utf8").trim()) || 0;
  } catch {
    return 0;
  }
};

// Asks the running launcher to stop its sessions, so a start in progress is
// cancelled too. When no launcher runs, or it did not finish, stops the
// sessions in the state files and the untracked ones here.
const stopAll = async () => {
  callTimeoutMs = 10000;
  const pid = readPid();
  if (pid && pid !== process.pid && isLauncher(pid)) {
    process.kill(pid, "SIGTERM");
    // The launcher needs at most about 40s. The stop script has 90s.
    const deadline = Date.now() + 45000;
    while (isLauncher(pid) && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 200));
    }
    if (!fs.existsSync(pidPath)) return;
  }
  await Promise.all(
    config.platforms.map(async (platform) => {
      sessions[platform] = loadState(platform);
      const { id } = sessions[platform];
      if (id && (await stopSession(id)).ok) {
        clearState(platform);
        sessions[platform] = { status: "idle" };
      }
    }),
  );
  requestSweep();
  await monitor();
};

if (process.argv[2] === "stop-all") {
  stopAll()
    .catch((err) => log(`stop-all failed: ${err}`))
    .finally(() => process.exit(0));
} else {
  server.listen(config.port, "127.0.0.1", () => {
    fs.writeFileSync(pidPath, String(process.pid));
    log(
      `simulator launcher listening on 127.0.0.1:${config.port} for ${config.platforms.join(", ")}`,
    );
    runMonitor();
    setInterval(runMonitor, config.monitorIntervalMs);
  });
  process.on("SIGTERM", shutdown);
  process.on("SIGINT", shutdown);
}
