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
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  findResourceInstance,
  runTerraformApply,
  runTerraformInit,
} from "~test";

const TOKEN = "0123456789abcdef0123456789abcdef";
const KEY = "TEST-GRIP-KEY";
const EXISTING_ID = "00112233445566778899aabbccddeeff";
const MODULE_DIR = ".coder-modules/dosaygo/browserbox-grip";

let testDir: string;
let binDir: string;
let traceFile: string;
let machineIdFile: string;
let gripPath: string;

// The start script contains the workspace id, which is only known after an apply, so read the scripts from the state.
async function renderScript(
  name: "install" | "start" | "stop",
  variables: Record<string, string> = {},
): Promise<string> {
  const state = await runTerraformApply(import.meta.dir, {
    agent_id: "test-agent",
    ...variables,
  });
  if (name === "stop") {
    return findResourceInstance(state, "coder_script", "stop").script;
  }
  const wrapper = findResourceInstance(
    state,
    "coder_script",
    `${name}_script`,
  ).script;
  const encoded = wrapper.match(/echo -n '([A-Za-z0-9+/=]+)' \| base64 -d/);
  if (!encoded) {
    throw new Error(`No ${name} script found in the coder-utils wrapper`);
  }
  return Buffer.from(encoded[1], "base64").toString();
}

function writeExecutable(path: string, body: string): void {
  writeFileSync(path, `#!/usr/bin/env bash\n${body}\n`);
  chmodSync(path, 0o755);
}

// Every stub writes its name and arguments to the trace file.
function stub(name: string, body = ""): void {
  writeExecutable(
    join(binDir, name),
    `printf '${name}' >> "$TRACE"; printf '<%s>' "$@" >> "$TRACE"; echo >> "$TRACE"\n${body}`,
  );
}

function stubGrip(options: { activated?: boolean; failures?: number } = {}) {
  mkdirSync(join(testDir, MODULE_DIR, "bin"), { recursive: true });
  writeExecutable(
    gripPath,
    `
printf 'gripui' >> "$TRACE"; printf '<%s>' "$@" >> "$TRACE"; echo >> "$TRACE"
case "$*" in
  "license status --json") echo '{"data":{"activated":${options.activated ?? false}}}' ;;
  "license deactivate") exit "\${DEACTIVATE_EXIT:-0}" ;;
  *" connect "*)
    n=$(cat "$HOME/tries" 2>/dev/null || echo 0)
    echo $((n + 1)) > "$HOME/tries"
    if [ "$n" -lt ${options.failures ?? 0} ]; then
      echo "error: could not reach $5" >&2
      exit 1
    fi
    ;;
esac`,
  );
}

function stubWorkspace(): void {
  stub("coder");
  stub("sudo", `[ "$1" = "-n" ] && shift; exec "$@"`);
  stub(
    "docker",
    `
case "$1" in
  inspect) echo "172.17.0.2 " ;;
  exec) echo "https://localhost:8080/login?token=${TOKEN}" ;;
esac`,
  );
}

function runScript(script: string, extraEnv: Record<string, string> = {}) {
  const result = Bun.spawnSync(["/usr/bin/env", "bash", "-c", script], {
    env: {
      HOME: testDir,
      PATH: binDir,
      TRACE: traceFile,
      GRIP_MACHINE_ID_FILE: machineIdFile,
      GRIP_RETRY_DELAY: "0",
      ...extraEnv,
    },
  });
  return {
    exitCode: result.exitCode,
    output: result.stdout.toString() + result.stderr.toString(),
    trace: readFileSync(traceFile, "utf8"),
  };
}

beforeAll(async () => {
  await runTerraformInit(import.meta.dir);
}, 120_000);

beforeEach(() => {
  testDir = mkdtempSync(join(tmpdir(), "browserbox-grip-test-"));
  binDir = join(testDir, "stubs");
  traceFile = join(testDir, "trace");
  machineIdFile = join(testDir, "machine-id");
  gripPath = join(testDir, MODULE_DIR, "bin/gripui");
  mkdirSync(binDir);
  writeFileSync(traceFile, "");
  writeFileSync(machineIdFile, `${EXISTING_ID}\n`);
  // Only these real commands are reachable; everything else has to be a stub.
  for (const cmd of [
    "bash",
    "cat",
    "chmod",
    "cut",
    "env",
    "grep",
    "gzip",
    "ln",
    "mkdir",
    "mktemp",
    "mv",
    "rm",
    "sed",
    "sleep",
    "tar",
    "tee",
    "tr",
  ]) {
    const resolved = Bun.which(cmd);
    if (!resolved) {
      throw new Error(`Required test command missing: ${cmd}`);
    }
    symlinkSync(resolved, join(binDir, cmd));
  }
  // The scripts must see a normal user even when the tests run as root.
  writeExecutable(join(binDir, "id"), "echo 1000");
  // macOS has shasum instead of sha256sum.
  const sha256sum = Bun.which("sha256sum");
  if (sha256sum) {
    symlinkSync(sha256sum, join(binDir, "sha256sum"));
  } else {
    writeExecutable(
      join(binDir, "sha256sum"),
      `exec "${Bun.which("shasum")}" -a 256 "$@"`,
    );
  }
});

afterEach(() => {
  rmSync(testDir, { recursive: true, force: true });
});

describe("install script", () => {
  let archive: string;
  let sha256: string;

  beforeEach(() => {
    const payload = join(testDir, "payload");
    mkdirSync(payload);
    writeExecutable(join(payload, "gripui"), "echo gripui 0.0.0-test");
    archive = join(testDir, "archive.tar.gz");
    const tar = Bun.spawnSync([
      "tar",
      "-czf",
      archive,
      "-C",
      payload,
      "gripui",
    ]);
    expect(tar.exitCode).toBe(0);
    sha256 = new Bun.CryptoHasher("sha256")
      .update(readFileSync(archive))
      .digest("hex");
    writeExecutable(
      join(binDir, "uname"),
      `if [ "$1" = "-s" ]; then echo Linux; else echo "\${TEST_ARCH:-x86_64}"; fi`,
    );
    // curl -fsSL --retry 3 -o <file> <url>
    stub("curl", `cat "${archive}" > "$5"`);
  });

  it("downloads nothing until the agreement is accepted", async () => {
    const res = runScript(await renderScript("install"));
    expect(res.exitCode).toBe(2);
    expect(res.output).toContain("https://gripui.com/eula");
    expect(res.trace).not.toContain("curl");
  });

  it("installs the verified binary once and links it", async () => {
    const script = await renderScript("install", {
      accept_agreement: "true",
      download_sha256: sha256,
    });
    const scriptBin = join(testDir, "script-bin");
    mkdirSync(scriptBin);
    let res = runScript(script, { CODER_SCRIPT_BIN_DIR: scriptBin });
    expect(res.output).toContain("gripui 0.0.0-test");
    expect(res.exitCode).toBe(0);
    expect(existsSync(join(testDir, ".local/bin/gripui"))).toBe(true);
    expect(existsSync(join(scriptBin, "gripui"))).toBe(true);

    writeFileSync(traceFile, "");
    res = runScript(script, { CODER_SCRIPT_BIN_DIR: scriptBin });
    expect(res.exitCode).toBe(0);
    expect(res.trace).not.toContain("curl");
  });

  it("installs nothing when the checksum does not match", async () => {
    const res = runScript(
      await renderScript("install", {
        accept_agreement: "true",
        download_sha256: "0".repeat(64),
      }),
    );
    expect(res.exitCode).toBe(1);
    expect(res.output).toContain("does not match download_sha256");
    expect(existsSync(gripPath)).toBe(false);
  });

  it("refuses an architecture Grip has no build for", async () => {
    const res = runScript(
      await renderScript("install", { accept_agreement: "true" }),
      {
        TEST_ARCH: "aarch64",
      },
    );
    expect(res.exitCode).toBe(1);
    expect(res.output).toContain("Linux aarch64");
    expect(res.trace).not.toContain("curl");
  });
});

describe("start script", () => {
  it("activates, then attaches to the engine at the container's address", async () => {
    stubWorkspace();
    stubGrip();
    const res = runScript(await renderScript("start"), {
      GRIP_LICENSE_KEY: KEY,
    });
    expect(res.output).toContain("Grip is attached to BrowserBox");
    expect(res.exitCode).toBe(0);
    expect(res.trace).toContain(`gripui<license><activate><${KEY}>`);
    expect(res.trace).toContain(
      `gripui<--profile><browserbox><connect><browserbox><http://172.17.0.2:8080/login?token=${TOKEN}><--engine>`,
    );
    expect(res.trace.indexOf("dosaygo-browserbox-start_script")).toBeLessThan(
      res.trace.indexOf("<connect>"),
    );
    expect(res.output).not.toContain(TOKEN);
    expect(res.output).not.toContain(KEY);
  });

  it("reads the key from license_key_file and uses the given container and port", async () => {
    stubWorkspace();
    stubGrip();
    const keyFile = join(testDir, "grip.key");
    writeFileSync(keyFile, `${KEY}\n`);
    const res = runScript(
      await renderScript("start", {
        license_key_file: keyFile,
        container_name: "other",
        port: "9090",
      }),
    );
    expect(res.exitCode).toBe(0);
    expect(res.trace).toContain(`gripui<license><activate><${KEY}>`);
    expect(res.trace).toContain("<other>");
    expect(res.trace).toContain("<http://172.17.0.2:9090/login?token=");
  });

  it("fails when license_key_file is missing", async () => {
    stubWorkspace();
    stubGrip();
    const res = runScript(
      await renderScript("start", {
        license_key_file: join(testDir, "missing"),
      }),
    );
    expect(res.exitCode).toBe(1);
    expect(res.output).toContain("license_key_file is not readable");
  });

  it("fails with a hint when there is no license at all", async () => {
    stubWorkspace();
    stubGrip({ activated: false });
    const res = runScript(await renderScript("start"));
    expect(res.exitCode).toBe(1);
    expect(res.output).toContain("Grip needs its own license key");
    expect(res.trace).not.toContain("<connect>");
  });

  it("uses an activation made by hand", async () => {
    stubWorkspace();
    stubGrip({ activated: true });
    const res = runScript(await renderScript("start"));
    expect(res.exitCode).toBe(0);
    expect(res.trace).not.toContain("<activate>");
    expect(res.trace).toContain("<connect>");
  });

  it("prefers the browserbox module's login_token over the login link", async () => {
    stubWorkspace();
    stubGrip({ activated: true });
    const given = "f".repeat(32);
    const res = runScript(await renderScript("start"), {
      BROWSERBOX_LOGIN_TOKEN: given,
    });
    expect(res.exitCode).toBe(0);
    expect(res.trace).toContain(`login?token=${given}>`);
    expect(res.trace).not.toContain("docker<exec>");
  });

  it("retries while BrowserBox is still starting", async () => {
    stubWorkspace();
    stubGrip({ activated: true, failures: 2 });
    const res = runScript(await renderScript("start"));
    expect(res.exitCode).toBe(0);
    expect(res.trace.match(/<connect>/g)?.length).toBe(3);
  });

  it("gives up after connect_timeout without printing the token", async () => {
    stubWorkspace();
    stubGrip({ activated: true, failures: 1_000_000 });
    const res = runScript(
      await renderScript("start", { connect_timeout: "1" }),
    );
    expect(res.exitCode).toBe(1);
    expect(res.output).toContain("could not attach to BrowserBox within 1 s");
    expect(res.output).toContain("token=<hidden>");
    expect(res.output).not.toContain(TOKEN);
  });

  it("replaces the image's machine id with the workspace's own, the same one each time", async () => {
    stubWorkspace();
    stubGrip({ activated: true });
    const script = await renderScript("start");
    let res = runScript(script);
    expect(res.exitCode).toBe(0);
    expect(res.output).toContain("to this workspace's own id");
    const machineId = readFileSync(machineIdFile, "utf8");
    expect(machineId).toMatch(/^[0-9a-f]{32}\n$/);
    expect(machineId).not.toBe(`${EXISTING_ID}\n`);

    // A rebuilt container starts from the image's id again.
    writeFileSync(machineIdFile, `${EXISTING_ID}\n`);
    expect(runScript(script).exitCode).toBe(0);
    expect(readFileSync(machineIdFile, "utf8")).toBe(machineId);

    writeFileSync(traceFile, "");
    res = runScript(script);
    expect(res.output).toContain("already has this workspace's id");
    expect(res.trace).not.toContain("sudo");
  });

  it("creates a missing or empty machine id, also with per_workspace_machine_id off", async () => {
    stubWorkspace();
    stubGrip({ activated: true });
    for (const setting of ["true", "false"]) {
      const script = await renderScript("start", {
        per_workspace_machine_id: setting,
      });
      rmSync(machineIdFile);
      expect(runScript(script).exitCode).toBe(0);
      const machineId = readFileSync(machineIdFile, "utf8");
      expect(machineId).toMatch(/^[0-9a-f]{32}\n$/);

      writeFileSync(machineIdFile, "");
      expect(runScript(script).exitCode).toBe(0);
      expect(readFileSync(machineIdFile, "utf8")).toBe(machineId);
    }
  });

  it("keeps an existing machine id with per_workspace_machine_id off", async () => {
    stubWorkspace();
    stubGrip({ activated: true });
    const res = runScript(
      await renderScript("start", { per_workspace_machine_id: "false" }),
    );
    expect(res.exitCode).toBe(0);
    expect(res.output).toContain("leaving it unchanged");
    expect(res.trace).not.toContain("sudo");
    expect(readFileSync(machineIdFile, "utf8")).toBe(`${EXISTING_ID}\n`);
  });

  it("warns once and carries on when the machine id cannot be written", async () => {
    stubWorkspace();
    stub("sudo", "echo 'sudo: a password is required' >&2; exit 1");
    stubGrip({ activated: true });
    const res = runScript(await renderScript("start"));
    expect(res.exitCode).toBe(0);
    expect(res.output).toContain("Warning: could not write");
    expect(res.output).not.toContain("a password is required");
    expect(res.output).toContain("Grip is attached to BrowserBox");
    expect(readFileSync(machineIdFile, "utf8")).toBe(`${EXISTING_ID}\n`);
  });
});

describe("stop script", () => {
  it("does nothing when Grip is not installed", async () => {
    expect(runScript(await renderScript("stop")).exitCode).toBe(0);
  });

  it("detaches but keeps an activation made by hand", async () => {
    stubGrip();
    const res = runScript(await renderScript("stop"));
    expect(res.exitCode).toBe(0);
    expect(res.trace).toContain("gripui<quit><--profile><browserbox>");
    expect(res.trace).not.toContain("<deactivate>");
  });

  it("deactivates the module's own activation and reports a failure", async () => {
    stubGrip();
    const script = await renderScript("stop", { license_key: KEY });
    const res = runScript(script);
    expect(res.exitCode).toBe(0);
    expect(res.trace).toContain("gripui<license><deactivate>");
    const failed = runScript(script, { DEACTIVATE_EXIT: "1" });
    expect(failed.exitCode).toBe(1);
    expect(failed.output).toContain("still in use");
  });
});
