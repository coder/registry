import {
  afterEach,
  beforeAll,
  beforeEach,
  describe,
  expect,
  it,
} from "bun:test";
import {
  chmodSync,
  existsSync,
  mkdtempSync,
  mkdirSync,
  lstatSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runTerraformInit, terraformBinary } from "~test";

const DEFAULT_IMAGE =
  "ghcr.io/browserbox/browserbox:21.1.9@sha256:8289b0fd747e4108b55c324d6d6c0d35a1743a83926688e4f2040ad7a11dac92";
const TEST_LICENSE_KEY = "AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-1111-2222";
const TEST_LOGIN_TOKEN = "0123456789abcdef0123456789abcdef";
const CHROME_SECCOMP_IN_IMAGE =
  "/usr/local/bin/bbx-docker.d/chrome-seccomp.json";

function lstatExists(path: string): boolean {
  try {
    lstatSync(path);
    return true;
  } catch {
    return false;
  }
}

let testDir: string;
let binDir: string;
let traceFile: string;
let envTraceFile: string;

function renderScript(
  name: "install" | "start" | "stop",
  variables: Record<string, string> = {},
): string {
  const result = Bun.spawnSync(
    [
      terraformBinary(),
      "console",
      "-var=agent_id=test-agent",
      ...Object.entries(variables).map(
        ([key, value]) => `-var=${key}=${value}`,
      ),
    ],
    {
      cwd: import.meta.dir,
      stdin: Buffer.from(`base64encode(local.${name}_script)\n`),
    },
  );
  if (result.exitCode !== 0) {
    throw new Error(result.stderr.toString());
  }
  return Buffer.from(JSON.parse(result.stdout.toString()), "base64").toString();
}

function writeStub(name: string, body: string): void {
  const target = join(binDir, name);
  writeFileSync(target, `#!/usr/bin/env bash\n${body}\n`);
  chmodSync(target, 0o755);
}

function stubDocker(options: { imagePresent?: boolean } = {}): void {
  const imagePresent = options.imagePresent ?? true;
  writeStub(
    "docker",
    `
cmd="$1"
printf '%s' "$cmd" >> "$TRACE"
shift
for arg in "$@"; do
  printf '<%s>' "$arg" >> "$TRACE"
done
printf '\\n' >> "$TRACE"
printf 'DOCKER_HOST=%s;LICENSE_KEY=%s;LOGIN_TOKEN=%s\\n' "\${DOCKER_HOST:-}" "\${LICENSE_KEY:-}" "\${LOGIN_TOKEN:-}" >> "$ENV_TRACE"
if [ "$cmd" = "ps" ]; then
  printf '%s' "\${PS_OUTPUT:-}"
  exit 0
fi
if [ "$cmd" = "image" ] && [ "\${1:-}" = "inspect" ]; then
  exit ${imagePresent ? 0 : 1}
fi
exit 0
`,
  );
}

function runScript(script: string, extraEnv: Record<string, string> = {}) {
  return Bun.spawnSync(["/usr/bin/env", "bash", "-c", script], {
    env: {
      HOME: testDir,
      PATH: binDir,
      TRACE: traceFile,
      ENV_TRACE: envTraceFile,
      BROWSERBOX_DOCKER_WAIT_ATTEMPTS: "2",
      BROWSERBOX_DOCKER_WAIT_DELAY: "0",
      ...extraEnv,
    },
  });
}

beforeAll(async () => {
  await runTerraformInit(import.meta.dir);
}, 120_000);

beforeEach(() => {
  testDir = mkdtempSync(join(tmpdir(), "browserbox-test-"));
  binDir = join(testDir, "bin");
  traceFile = join(testDir, "trace");
  envTraceFile = join(testDir, "env_trace");
  mkdirSync(binDir);
  writeFileSync(traceFile, "");
  writeFileSync(envTraceFile, "");
  for (const cmd of [
    "bash",
    "base64",
    "chmod",
    "mkdir",
    "dirname",
    "mv",
    "rm",
  ]) {
    const resolved = Bun.which(cmd);
    if (!resolved) {
      throw new Error(`Required test command missing: ${cmd}`);
    }
    symlinkSync(resolved, join(binDir, cmd));
  }
});

afterEach(() => {
  rmSync(testDir, { recursive: true, force: true });
});

describe("BrowserBox install script", () => {
  it("pulls the pinned digest image by default", () => {
    stubDocker();
    const script = renderScript("install");
    const res = runScript(script);
    expect(res.exitCode).toBe(0);
    const trace = readFileSync(traceFile, "utf8");
    expect(trace).toContain("info");
    expect(trace).toContain(`pull<${DEFAULT_IMAGE}>`);
  });

  it("skips docker pull and checks local image when pull_image is false", () => {
    stubDocker({ imagePresent: false });
    const script = renderScript("install", { pull_image: "false" });
    const res = runScript(script);
    expect(res.exitCode).toBe(0);
    const trace = readFileSync(traceFile, "utf8");
    expect(trace).not.toContain("pull<");
    expect(trace).toContain(`image<inspect><${DEFAULT_IMAGE}>`);
    expect(res.stderr.toString()).toContain("not present locally yet");
  });

  it("sets DOCKER_HOST when docker_host is configured", () => {
    stubDocker();
    const script = renderScript("install", {
      docker_host: "unix:///tmp/custom-docker.sock",
    });
    const res = runScript(script);
    expect(res.exitCode).toBe(0);
    expect(readFileSync(envTraceFile, "utf8")).toContain(
      "DOCKER_HOST=unix:///tmp/custom-docker.sock;",
    );
  });

  it("fails with an actionable error when docker CLI is missing", () => {
    const script = renderScript("install");
    const res = runScript(script);
    expect(res.exitCode).toBe(1);
    expect(res.stderr.toString()).toContain("docker CLI not found");
  });
});

describe("BrowserBox start script", () => {
  it("exits with code 2 when accept_agreement is false", () => {
    stubDocker();
    const script = renderScript("start", { accept_agreement: "false" });
    const res = runScript(script, { BROWSERBOX_LICENSE_KEY: TEST_LICENSE_KEY });
    expect(res.exitCode).toBe(2);
    expect(res.stderr.toString()).toContain("accept_agreement must be true");
    expect(readFileSync(traceFile, "utf8")).toBe("");
  });

  it("exits with code 1 when no license key or key file is available", () => {
    stubDocker();
    const script = renderScript("start", { accept_agreement: "true" });
    const res = runScript(script);
    expect(res.exitCode).toBe(1);
    expect(res.stderr.toString()).toContain("https://browserbox.io");
    expect(readFileSync(traceFile, "utf8")).toBe("");
  });

  it("passes BROWSERBOX_LICENSE_KEY and BROWSERBOX_LOGIN_TOKEN via env without argv leaks", () => {
    stubDocker();
    const script = renderScript("start", { accept_agreement: "true" });
    const res = runScript(script, {
      BROWSERBOX_LICENSE_KEY: TEST_LICENSE_KEY,
      BROWSERBOX_LOGIN_TOKEN: TEST_LOGIN_TOKEN,
    });
    expect(res.exitCode).toBe(0);
    const trace = readFileSync(traceFile, "utf8");
    const envTrace = readFileSync(envTraceFile, "utf8");

    expect(trace).toContain("inspect<browserbox>");
    expect(trace).toContain("stop<--time><300><browserbox>");
    expect(trace).toContain("rm<browserbox>");
    expect(trace).not.toContain("<-f>");
    expect(trace).not.toContain("<--restart>");
    expect(trace).toContain(
      `run<--rm><--entrypoint><cat><${DEFAULT_IMAGE}><${CHROME_SECCOMP_IN_IMAGE}>`,
    );
    expect(trace).toContain(
      `<--security-opt><seccomp=${testDir}/.coder-modules/dosaygo/browserbox/chrome-seccomp.json>`,
    );
    expect(trace).not.toContain("unconfined");
    expect(trace).toContain("run<-d><--name><browserbox>");
    expect(trace).toContain("<--stop-timeout><300>");
    expect(trace).toContain("<--shm-size><1g>");
    expect(trace).toContain("<-p><127.0.0.1:8080:8080>");
    expect(trace).toContain("<-e><PORT=8080>");
    expect(trace).toContain("<-e><BBX_TEST_AGREEMENT=true>");
    expect(trace).toContain("<-e><BBX_TLS_MODE=external>");
    expect(trace).toContain("<-e><BBX_SUDOLESS=true>");
    expect(trace).toContain("<-e><BBX_HOSTNAME=localhost>");
    expect(trace).toContain("<-e><LICENSE_KEY>");
    expect(trace).toContain("<-e><LOGIN_TOKEN>");
    expect(trace).toContain(`<${DEFAULT_IMAGE}>`);
    expect(trace).not.toContain(TEST_LICENSE_KEY);
    expect(trace).not.toContain(TEST_LOGIN_TOKEN);
    expect(envTrace).toContain(
      `LICENSE_KEY=${TEST_LICENSE_KEY};LOGIN_TOKEN=${TEST_LOGIN_TOKEN}`,
    );
    expect(
      existsSync(join(testDir, ".coder-modules/dosaygo/browserbox/data")),
    ).toBe(true);
  });

  it("ignores generic LICENSE_KEY and LOGIN_TOKEN variables from the workspace", () => {
    stubDocker();
    const script = renderScript("start", { accept_agreement: "true" });
    const res = runScript(script, {
      LICENSE_KEY: TEST_LICENSE_KEY,
      LOGIN_TOKEN: TEST_LOGIN_TOKEN,
    });
    expect(res.exitCode).toBe(1);
    expect(readFileSync(traceFile, "utf8")).toBe("");
  });

  it("adds --pull never when pull_image is false", () => {
    stubDocker();
    const script = renderScript("start", {
      accept_agreement: "true",
      pull_image: "false",
    });
    const res = runScript(script, { BROWSERBOX_LICENSE_KEY: TEST_LICENSE_KEY });
    expect(res.exitCode).toBe(0);
    const trace = readFileSync(traceFile, "utf8");
    expect(trace).toContain("run<--rm><--pull><never><--entrypoint><cat>");
    expect(trace).toContain(`run<--pull><never><-d><--name><browserbox>`);
  });

  describe("stale Chromium profile locks", () => {
    const staleNames = ["SingletonLock", "SingletonCookie", "SingletonSocket"];

    function seedProfile(): string {
      const profileDir = join(
        testDir,
        ".coder-modules/dosaygo/browserbox/data/.config/dosaygo/bbpro/browser-cache",
      );
      mkdirSync(profileDir, { recursive: true });
      for (const name of staleNames) {
        symlinkSync("old-container-561", join(profileDir, name));
      }
      writeFileSync(join(profileDir, "Cookies"), "keep");
      return profileDir;
    }

    it("removes the three links an unclean stop left, and nothing else", () => {
      stubDocker();
      const profileDir = seedProfile();
      const script = renderScript("start", { accept_agreement: "true" });
      const res = runScript(script, {
        BROWSERBOX_LICENSE_KEY: TEST_LICENSE_KEY,
      });
      expect(res.exitCode).toBe(0);
      for (const name of staleNames) {
        expect(lstatExists(join(profileDir, name))).toBe(false);
      }
      expect(readFileSync(join(profileDir, "Cookies"), "utf8")).toBe("keep");
    });

    it("leaves the links alone while a container still uses the data directory", () => {
      stubDocker();
      const profileDir = seedProfile();
      const script = renderScript("start", { accept_agreement: "true" });
      const res = runScript(script, {
        BROWSERBOX_LICENSE_KEY: TEST_LICENSE_KEY,
        PS_OUTPUT: "abc123\n",
      });
      expect(res.exitCode).toBe(0);
      for (const name of staleNames) {
        expect(lstatExists(join(profileDir, name))).toBe(true);
      }
    });
  });

  it("mounts the policy read-only as the global policy only when policy is set", () => {
    const policy = JSON.stringify({ featureControls: { copy: "deny" } });
    const policyFile = join(
      testDir,
      ".coder-modules/dosaygo/browserbox/policy.json",
    );
    const mount = `<-v><${policyFile}:/etc/browserbox/policy.json:ro>`;

    stubDocker();
    let res = runScript(renderScript("start", { accept_agreement: "true" }), {
      BROWSERBOX_LICENSE_KEY: TEST_LICENSE_KEY,
    });
    expect(res.exitCode).toBe(0);
    expect(readFileSync(traceFile, "utf8")).not.toContain(
      "/etc/browserbox/policy.json",
    );
    expect(existsSync(policyFile)).toBe(false);

    writeFileSync(traceFile, "");
    res = runScript(
      renderScript("start", { accept_agreement: "true", policy }),
      { BROWSERBOX_LICENSE_KEY: TEST_LICENSE_KEY },
    );
    expect(res.exitCode).toBe(0);
    expect(readFileSync(traceFile, "utf8")).toContain(mount);
    expect(readFileSync(policyFile, "utf8")).toBe(policy);
  });

  it("mounts license_key_file read-only and configures service_hosts and SYS_NICE", () => {
    stubDocker();
    const keyFile = join(testDir, "license.key");
    writeFileSync(keyFile, `${TEST_LICENSE_KEY}\n`);
    const script = renderScript("start", {
      accept_agreement: "true",
      license_key_file: keyFile,
      port: "9090",
      add_sys_nice: "true",
      service_hosts: JSON.stringify({
        main: "browser.example.com",
        audio: "audio.example.com",
        docs: "docs.example.com",
        devtools: "devtools.example.com",
      }),
    });
    const res = runScript(script);
    expect(res.exitCode).toBe(0);
    const trace = readFileSync(traceFile, "utf8");

    expect(trace).toContain("<--cap-add><SYS_NICE>");
    expect(trace).toContain("<-p><127.0.0.1:9090:9090>");
    expect(trace).toContain(
      `<-v><${keyFile}:/run/browserbox-secrets/license.key:ro>`,
    );
    expect(trace).toContain(
      "<-e><LICENSE_KEY_FILE=/run/browserbox-secrets/license.key>",
    );
    expect(trace).toContain("BBX_SERVICE_HOSTS=");
    expect(trace).toContain("browser.example.com");
    expect(trace).not.toContain("BBX_HOSTNAME=");
  });
});

describe("BrowserBox stop script", () => {
  it("stops with a long timeout before removing, honouring DOCKER_HOST", () => {
    stubDocker();
    const script = renderScript("stop", {
      docker_host: "unix:///tmp/custom-docker.sock",
    });
    const res = runScript(script);
    expect(res.exitCode).toBe(0);
    const trace = readFileSync(traceFile, "utf8");
    expect(trace.indexOf("stop<--time><300><browserbox>")).toBeGreaterThan(-1);
    expect(trace.indexOf("rm<browserbox>")).toBeGreaterThan(
      trace.indexOf("stop<--time><300><browserbox>"),
    );
    expect(trace).not.toContain("<-f>");
    expect(readFileSync(envTraceFile, "utf8")).toContain(
      "DOCKER_HOST=unix:///tmp/custom-docker.sock;",
    );
  });
});
