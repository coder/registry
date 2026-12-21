// Serves the coder-labs/expo module's simulator apps. Opening an app starts an
// Expo Simulators session that loads the project in Expo Go, then embeds the
// session's live preview in the page. A running session is reused.
//
// Sessions cost simulator minutes, so the launcher stops a session when no page
// has shown it for UNVIEWED_TIMEOUT_MINUTES, and stops sessions of this
// workspace it no longer tracks when it starts. `node simulator-launcher.js
// stop-all` stops every session of this workspace and exits; the module runs
// it when the workspace stops.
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
  // Marks this workspace's sessions so they can be found after the launcher
  // loses its state.
  workspaceTag: process.env.CODER_WORKSPACE_ID
    ? `coder-workspace-${process.env.CODER_WORKSPACE_ID}`
    : "",
};
const helper = path.join(config.moduleDir, "bin", "coder-expo");
const stateDir = path.join(config.moduleDir, "simulators");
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

const run = (command, args) =>
  new Promise((resolve) => {
    execFile(
      command,
      args,
      {
        cwd: config.projectDir,
        env: childEnv,
        maxBuffer: 16 * 1024 * 1024,
        timeout: 15 * 60 * 1000,
      },
      (error, stdout, stderr) =>
        resolve({ ok: !error, stdout: String(stdout), stderr: String(stderr) }),
    );
  });

const tail = (text, lines = 15) =>
  text.trim().split("\n").slice(-lines).join("\n");

// Per platform: { status: "idle" | "starting" | "ready" | "error", ... }.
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

// Lists sessions that have not ended, or returns null when EAS cannot be asked.
const listActive = async (filters) => {
  const args = ["simulator:list", "--json", "--limit", "50", ...filters];
  for (const status of activeStatuses) args.push("--status", status);
  const result = await run("eas", args);
  if (!result.ok) return null;
  try {
    return JSON.parse(result.stdout).sessions;
  } catch {
    return null;
  }
};

// Asks EAS whether the session is still running. It may have reached its idle
// or duration limit, or been stopped elsewhere.
const isRunning = async (platform, id) => {
  const active = await listActive(["--platform", platform]);
  return active ? active.some((s) => s.id === id) : true;
};

const stopSession = (id) =>
  run("eas", ["simulator:stop", "--id", id, "--non-interactive"]);

// Stops sessions tagged with this workspace that no state file tracks, such as
// sessions whose state was lost with the workspace's home directory.
const stopUntracked = async () => {
  if (!config.workspaceTag) return;
  const tracked = new Set(
    config.platforms.map((p) => loadState(p).id).filter(Boolean),
  );
  const active = await listActive(["--tag", config.workspaceTag]);
  for (const session of active || []) {
    if (tracked.has(session.id)) continue;
    log(`stopping untracked session ${session.id}`);
    await stopSession(session.id);
  }
};

const fail = (platform, message, details = "") => {
  log(`${platform}: ${message}`);
  sessions[platform] = { status: "error", error: message, details };
};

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
    const response = await fetch(`${url}/status`, { redirect: "manual" });
    if (
      response.ok &&
      (await response.text()).includes("packager-status:running")
    )
      return null;
  } catch {}
  return `Simulators load the app from ${url}, but it is not reachable without signing in to Coder. Set share = "public" on the expo module, or use metro_connection = "tunnel".`;
};

const start = async (platform, origin) => {
  sessions[platform] = {
    status: "starting",
    startedAt: new Date().toISOString(),
  };
  log(`${platform}: starting a session`);

  const problem = await preflight();
  if (problem) return fail(platform, problem);

  const openUrl = (await run(helper, ["expo-go-url"])).stdout.trim();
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

  const result = await run("eas", args);
  let output;
  try {
    output = JSON.parse(result.stdout);
  } catch {}
  const previewUrl = output?.remoteConfig?.previewApiUrl;
  if (!result.ok || !output?.id || !previewUrl) {
    return fail(
      platform,
      "Expo Simulators could not start a session.",
      tail(result.stderr),
    );
  }
  sessions[platform] = {
    status: "ready",
    id: output.id,
    previewUrl,
    sessionUrl: output.deviceRunSessionUrl,
    startedAt: sessions[platform].startedAt,
    checkedAt: Date.now(),
  };
  saveState(platform, sessions[platform]);
  log(`${platform}: session ${output.id} is ready`);
};

// Returns the current session, after checking with EAS at most every 15s that
// a ready session is still running.
const current = async (platform) => {
  sessions[platform] ??= loadState(platform);
  const session = sessions[platform];
  if (
    session.status === "ready" &&
    Date.now() - (session.checkedAt || 0) > 15000
  ) {
    session.checkedAt = Date.now();
    if (!(await isRunning(platform, session.id))) {
      log(`${platform}: session ${session.id} has ended`);
      clearState(platform);
      sessions[platform] = { status: "idle", ended: true };
    }
  }
  return sessions[platform];
};

const stop = async (platform, reason = {}) => {
  const session = await current(platform);
  if (session.id) {
    log(`${platform}: stopping session ${session.id}`);
    await stopSession(session.id);
  }
  clearState(platform);
  sessions[platform] = { status: "idle", stopped: true, ...reason };
};

// The page asks for the session every 30s or less while it is open, so a
// session nobody asked about for the timeout has no page showing it.
const launchedAt = Date.now();
const viewedAt = {};
const stopUnviewed = async () => {
  for (const platform of config.platforms) {
    sessions[platform] ??= loadState(platform);
    const unviewedFor = Date.now() - (viewedAt[platform] ?? launchedAt);
    if (
      sessions[platform].status === "ready" &&
      unviewedFor > config.unviewedTimeoutMs
    ) {
      log(
        `${platform}: no page has shown the session for ${Math.round(unviewedFor / 1000)}s`,
      );
      await stop(platform, { unviewed: true });
    }
  }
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

const publicView = (session) => {
  const {
    status,
    previewUrl,
    sessionUrl,
    startedAt,
    error,
    details,
    ended,
    stopped,
    unviewed,
  } = session;
  return {
    status,
    previewUrl,
    sessionUrl,
    startedAt,
    error,
    details,
    ended,
    stopped,
    unviewed,
  };
};

const handleAPI = async (req, res, url) => {
  const platform = url.searchParams.get("platform");
  if (!config.platforms.includes(platform))
    return sendJSON(res, 404, { error: "unknown platform" });
  viewedAt[platform] = Date.now();

  if (req.method === "GET" && url.pathname === "/api/session") {
    return sendJSON(res, 200, publicView(await current(platform)));
  }
  if (req.method !== "POST")
    return sendJSON(res, 405, { error: "method not allowed" });

  // Starting a session costs simulator minutes, so only accept JSON requests
  // from this page. Cross-site forms cannot send JSON without a preflight.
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
    const session = await current(platform);
    if (session.status !== "starting" && session.status !== "ready") {
      start(platform, origin).catch((err) =>
        fail(platform, "The launcher failed to start a session.", String(err)),
      );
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
  button, a.button { background: #1f1f24; color: inherit; border: 1px solid #34343b; border-radius: 6px; padding: 5px 10px; font-size: 13px; cursor: pointer; text-decoration: none; }
  button:hover, a.button:hover { background: #2a2a31; }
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
  <a id="open" class="button hidden" target="_blank" rel="noopener">Open in new tab</a>
  <button id="restart" class="hidden">Restart</button>
  <button id="stop" class="hidden">Stop</button>
</header>
<main id="main"></main>
<script>
  const names = ${JSON.stringify(platformNames)};
  const platforms = ${JSON.stringify(config.platforms)};
  const platform = new URLSearchParams(location.search).get("platform");
  const $ = (id) => document.getElementById(id);
  const main = $("main");
  let shown = null;
  let timer = null;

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
    $("open").classList.toggle("hidden", !ready);
    if (ready) {
      $("status").textContent = "Running in Expo Simulators. The app loads from Metro in this workspace.";
      $("open").href = session.previewUrl;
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

  const refresh = () => api("session", "GET").then(render).catch(() => (timer = setTimeout(refresh, 5000)));
  const begin = () => api("start").then(render);
  $("stop").onclick = () => { $("status").textContent = "Stopping..."; api("stop").then(render); };
  $("restart").onclick = () => { $("status").textContent = "Restarting..."; api("stop").then(begin); };

  if (!platforms.includes(platform)) {
    $("title").textContent = "Expo Simulators";
    message(platforms.map((p) => '<p><a class="button" href="?platform=' + p + '">' + names[p] + "</a></p>").join(""));
  } else {
    $("title").textContent = names[platform];
    document.title = names[platform];
    api("session", "GET").then((session) => (session.status === "idle" && !session.stopped ? begin() : render(session)));
  }
</script>
</body>
</html>
`;

const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://localhost");
  if (url.pathname === "/healthz") return sendJSON(res, 200, { ok: true });
  if (url.pathname.startsWith("/api/")) {
    return handleAPI(req, res, url).catch((err) =>
      sendJSON(res, 500, { error: String(err) }),
    );
  }
  res.writeHead(200, {
    "content-type": "text/html; charset=utf-8",
    "cache-control": "no-store",
  });
  res.end(page(url.searchParams.get("platform")));
});

// Stops every session of this workspace, for when the workspace stops.
const stopAll = async () => {
  await Promise.all(
    config.platforms.map(async (platform) => {
      const { id } = loadState(platform);
      if (!id) return;
      log(`${platform}: stopping session ${id}`);
      await stopSession(id);
      clearState(platform);
    }),
  );
  await stopUntracked();
};

if (process.argv[2] === "stop-all") {
  stopAll().then(() => process.exit(0));
} else {
  server.listen(config.port, "127.0.0.1", () => {
    log(
      `simulator launcher listening on 127.0.0.1:${config.port} for ${config.platforms.join(", ")}`,
    );
    stopUntracked().catch((err) =>
      log(`could not stop untracked sessions: ${err}`),
    );
    if (config.unviewedTimeoutMs > 0) {
      let sweeping = false;
      setInterval(
        () => {
          if (sweeping) return;
          sweeping = true;
          stopUnviewed()
            .catch((err) => log(`could not stop unviewed sessions: ${err}`))
            .finally(() => (sweeping = false));
        },
        Math.min(15000, config.unviewedTimeoutMs / 4),
      );
    }
  });
}
