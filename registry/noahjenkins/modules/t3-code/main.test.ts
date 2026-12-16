import {
  afterEach,
  beforeAll,
  describe,
  expect,
  setDefaultTimeout,
  test,
} from "bun:test";
import path from "path";
import {
  execContainer,
  extractCoderEnvVars,
  readFileContainer,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  TerraformState,
  writeExecutable,
} from "~test";

setDefaultTimeout(3 * 60 * 1000);

const moduleDir = path.resolve(import.meta.dir);
const moduleLogDir = "/home/coder/.coder-modules/noahjenkins/t3-code/logs";
const mockCalls = "/tmp/t3-mock-calls";

// Tests run containers on the host network, so avoid T3 Code's default ports
// in case T3 Code also runs on the test machine.
const port = 43773;
const launcherPort = 43774;

let cleanup: (() => Promise<void>)[] = [];
afterEach(async () => {
  for (const fn of cleanup.reverse()) {
    try {
      await fn();
    } catch (error) {
      console.error("cleanup failed:", error);
    }
  }
  cleanup = [];
});

interface Scripts {
  install: string;
  start: string;
}

const collectScripts = (state: TerraformState): Scripts => {
  const scripts: Record<string, string> = {};
  for (const resource of state.resources) {
    if (resource.type !== "coder_script") continue;
    for (const instance of resource.instances) {
      const attrs = instance.attributes as Record<string, string>;
      scripts[attrs.display_name] = attrs.script;
    }
  }
  return {
    install: scripts["T3 Code: Install Script"],
    start: scripts["T3 Code: Start Script"],
  };
};

const dataSourceName = (state: TerraformState, type: string): string => {
  const resource = state.resources.find(
    (r) => r.mode === "data" && r.type === type,
  );
  return (resource?.instances[0].attributes as Record<string, string>).name;
};

const setup = async (vars: Record<string, string> = {}) => {
  const state = await runTerraformApply(moduleDir, {
    agent_id: "foo",
    install_t3: "false",
    port: String(port),
    launcher_port: String(launcherPort),
    ...vars,
  });
  const id = await runContainer("codercom/enterprise-base:ubuntu");
  cleanup.push(() => removeContainer(id));
  await writeExecutable({
    containerId: id,
    filePath: "/usr/bin/coder",
    content: "#!/bin/bash\nexit 0\n",
  });
  await writeExecutable({
    containerId: id,
    filePath: "/usr/local/bin/t3",
    content: await Bun.file(path.join(moduleDir, "testdata/t3-mock.sh")).text(),
  });
  return {
    id,
    state,
    scripts: collectScripts(state),
    env: extractCoderEnvVars(state),
    workspace: dataSourceName(state, "coder_workspace"),
    owner: dataSourceName(state, "coder_workspace_owner"),
  };
};

const runScript = async (
  id: string,
  name: string,
  script: string,
  env: Record<string, string> = {},
) => {
  const file = `/tmp/coder-utils-${name}.sh`;
  await writeExecutable({ containerId: id, filePath: file, content: script });
  const envArgs = Object.entries(env).flatMap(([k, v]) => [
    "--env",
    `${k}=${v}`,
  ]);
  const resp = await execContainer(id, ["bash", "-c", file], envArgs);
  if (resp.exitCode !== 0) {
    console.log(`${name} failed:\n${resp.stdout}\n${resp.stderr}`);
  }
  return resp;
};

const installAndStart = async (
  id: string,
  scripts: Scripts,
  env: Record<string, string> = {},
) => {
  expect((await runScript(id, "install", scripts.install, env)).exitCode).toBe(
    0,
  );
  const start = await runScript(id, "start", scripts.start, env);
  expect(start.exitCode).toBe(0);
  return start;
};

// Requests the launcher the way Coder's app proxy does.
const launch = async (
  id: string,
  host: string,
  headers: string[] = ["X-Forwarded-For: 203.0.113.7"],
) => {
  const headerArgs = [`-H 'Host: ${host}'`, ...headers.map((h) => `-H '${h}'`)];
  const resp = await execContainer(id, [
    "bash",
    "-c",
    `curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -D /tmp/launch-headers ${headerArgs.join(" ")} http://127.0.0.1:${launcherPort}/`,
  ]);
  const [status, location = ""] = resp.stdout.trim().split(" ");
  const rawLocation = await execContainer(id, [
    "bash",
    "-c",
    "grep -i '^location:' /tmp/launch-headers | cut -d' ' -f2- | tr -d '\\r'",
  ]);
  return { status, location, rawLocation: rawLocation.stdout.trim() };
};

describe("t3-code", () => {
  beforeAll(async () => {
    await runTerraformInit(moduleDir);
  });

  test("starts T3 Code on loopback in the configured folder", async () => {
    const { id, scripts } = await setup({ folder: "/home/coder/project" });
    await installAndStart(id, scripts);

    const calls = await readFileContainer(id, mockCalls);
    expect(calls).toContain(
      `serve --no-browser --host 127.0.0.1 --port ${port} /home/coder/project`,
    );
    expect(calls).toContain("project add /home/coder/project");
    const health = await execContainer(id, [
      "curl",
      "-s",
      "-o",
      "/dev/null",
      "-w",
      "%{http_code}",
      `http://127.0.0.1:${launcherPort}/healthz`,
    ]);
    expect(health.stdout).toBe("200");
  });

  test("restarting the scripts reuses the running servers", async () => {
    const { id, scripts } = await setup({ folder: "/home/coder/project" });
    await installAndStart(id, scripts);
    const second = await runScript(id, "start", scripts.start);
    expect(second.exitCode).toBe(0);
    expect(second.stdout).toContain("assuming T3 Code is already running");
    expect(second.stdout).toContain("already a T3 Code project");
    expect(second.stdout).toContain(
      "assuming the T3 Code launcher is already running",
    );
  });

  test("launcher redirects to the T3 Code app with a pairing token", async () => {
    const { id, scripts, workspace, owner } = await setup();
    await installAndStart(id, scripts);

    const withAgent = await launch(
      id,
      `t3-code--main--${workspace}--${owner}.apps.example.com:3000`,
    );
    expect(withAgent.status).toBe("302");
    expect(withAgent.rawLocation).toBe(
      `//t3-code-server--main--${workspace}--${owner}.apps.example.com:3000/pair#token=mock%2Btoken%2F1`,
    );

    const noAgentWithPrefix = await launch(
      id,
      `pr1---t3-code--${workspace}--${owner}.apps.example.com`,
    );
    expect(noAgentWithPrefix.rawLocation).toBe(
      `//pr1---t3-code-server--${workspace}--${owner}.apps.example.com/pair#token=mock%2Btoken%2F1`,
    );

    // A wildcard access URL such as *--apps.example.com appends "--apps".
    const suffixWildcard = await launch(
      id,
      `t3-code--main--${workspace}--${owner}--apps.example.com`,
    );
    expect(suffixWildcard.rawLocation).toBe(
      `//t3-code-server--main--${workspace}--${owner}--apps.example.com/pair#token=mock%2Btoken%2F1`,
    );
    const suffixWildcardNoAgent = await launch(
      id,
      `t3-code--${workspace}--${owner}--apps.example.com`,
    );
    expect(suffixWildcardNoAgent.rawLocation).toBe(
      `//t3-code-server--${workspace}--${owner}--apps.example.com/pair#token=mock%2Btoken%2F1`,
    );

    const calls = await readFileContainer(id, mockCalls);
    expect(calls).toContain(
      "auth pairing create --ttl 2m --label Coder dashboard --json",
    );
  });

  test("launcher refuses requests that did not come from Coder", async () => {
    const { id, scripts, workspace, owner } = await setup();
    await installAndStart(id, scripts);
    const host = `t3-code--main--${workspace}--${owner}.apps.example.com`;

    expect((await launch(id, host, [])).status).toBe("403");
    expect((await launch(id, "attacker.example.com")).status).toBe("400");
    expect(
      (await launch(id, `t3-code--main--other--${owner}.apps.example.com`))
        .status,
    ).toBe("400");
    expect(
      (await launch(id, `t3-code--main--other--${owner}--apps.example.com`))
        .status,
    ).toBe("400");
    expect(
      (
        await launch(
          id,
          `vscode--main--${workspace}--${owner}.apps.example.com`,
        )
      ).status,
    ).toBe("400");

    const calls = await readFileContainer(id, mockCalls);
    expect(calls).not.toContain("auth pairing create");
  });

  test("launcher reports pairing failures", async () => {
    const { id, scripts, workspace, owner } = await setup();
    await installAndStart(id, scripts);
    await execContainer(id, ["touch", "/tmp/t3-mock-pairing-fails"]);
    const resp = await launch(
      id,
      `t3-code--main--${workspace}--${owner}.apps.example.com`,
    );
    expect(resp.status).toBe("502");
  });

  test("web_app = false skips the launcher", async () => {
    const { id, scripts } = await setup({ web_app: "false" });
    await installAndStart(id, scripts);
    const resp = await execContainer(id, [
      "bash",
      "-c",
      `curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:${launcherPort}/healthz || true`,
    ]);
    expect(resp.stdout).toBe("000");
  });

  test("data_dir sets T3CODE_HOME for scripts and terminals", async () => {
    const { id, scripts, env } = await setup({ data_dir: "~/t3-data" });
    expect(env.T3CODE_HOME).toBe("~/t3-data");
    await installAndStart(id, scripts, env);
    const pair = await readFileContainer(
      id,
      "/home/coder/.coder-modules/noahjenkins/t3-code/scripts/pair.sh",
    );
    expect(pair).toContain("t3 auth pairing create");
  });

  describe("install", () => {
    // Serves a fake release: an archive holding the mock t3, and SHA256SUMS.
    const mockRelease = async (id: string, corruptChecksum = false) => {
      await execContainer(id, [
        "bash",
        "-c",
        [
          "set -e",
          "mkdir -p /tmp/release/t3-0.1.16-linux-x64",
          "cp /usr/local/bin/t3 /tmp/release/t3-0.1.16-linux-x64/t3",
          "cd /tmp/release && tar -czf t3-0.1.16-linux-x64.tar.gz t3-0.1.16-linux-x64",
          corruptChecksum
            ? "echo '0000000000000000000000000000000000000000000000000000000000000000 *t3-0.1.16-linux-x64.tar.gz' > SHA256SUMS"
            : "sha256sum t3-0.1.16-linux-x64.tar.gz | sed 's/  / */' > SHA256SUMS",
        ].join("\n"),
      ]);
      await execContainer(id, ["rm", "/usr/local/bin/t3"], ["--user", "root"]);
      await writeExecutable({
        containerId: id,
        filePath: "/usr/local/bin/curl",
        content: [
          "#!/bin/bash",
          'printf "%s\\n" "$*" >> /tmp/curl-calls',
          'while [ $# -gt 0 ]; do case "$1" in --output) out="$2"; shift;; http*) url="$1";; esac; shift; done',
          'cp "/tmp/release/${url##*/}" "$out"',
        ].join("\n"),
      });
    };

    test("downloads, verifies, and links the release", async () => {
      const { id, scripts } = await setup({ install_t3: "true" });
      await mockRelease(id);
      const resp = await runScript(id, "install", scripts.install);
      expect(resp.exitCode).toBe(0);
      expect(resp.stdout).toContain("Installed T3 Code 0.1.16.");

      const marker = await readFileContainer(
        id,
        "/home/coder/.t3/runtime/versions/0.1.16/.install-complete",
      );
      expect(marker.trim()).toBe("0.1.16");
      const linked = await execContainer(id, [
        "bash",
        "-c",
        "$HOME/.local/bin/t3 --version",
      ]);
      expect(linked.stdout.trim()).toBe("t3 v0.0.0-mock");
      const curlCalls = await readFileContainer(id, "/tmp/curl-calls");
      expect(curlCalls).toContain(
        "https://github.com/pingdotgg/t3code/releases/download/v0.1.16/SHA256SUMS",
      );

      const again = await runScript(id, "install", scripts.install);
      expect(again.stdout).toContain("already installed");
    });

    test("downloads from a mirror", async () => {
      const { id, scripts } = await setup({
        install_t3: "true",
        t3_download_url: "https://mirror.example.com/t3/",
      });
      await mockRelease(id);
      const resp = await runScript(id, "install", scripts.install);
      expect(resp.exitCode).toBe(0);
      const curlCalls = await readFileContainer(id, "/tmp/curl-calls");
      expect(curlCalls).toContain(
        "https://mirror.example.com/t3/v0.1.16/t3-0.1.16-linux-x64.tar.gz",
      );
      expect(curlCalls).not.toContain("github.com");
    });

    test("rejects a release that fails its checksum", async () => {
      const { id, scripts } = await setup({ install_t3: "true" });
      await mockRelease(id, true);
      const resp = await runScript(id, "install", scripts.install);
      expect(resp.exitCode).not.toBe(0);
      // coder-utils merges the script's stderr into its stdout.
      expect(resp.stdout).toContain("Checksum mismatch");
      const marker = await execContainer(id, [
        "test",
        "-e",
        "/home/coder/.t3/runtime/versions/0.1.16/.install-complete",
      ]);
      expect(marker.exitCode).not.toBe(0);
    });
  });

  describe("tailscale", () => {
    // Stands in for the Tailscale release so the install script skips the
    // download. `up` fails when /tmp/tailscale-up-fails exists.
    const mockTailscale = async (id: string) => {
      await writeExecutable({
        containerId: id,
        filePath: "/tmp/ts-mock-tailscale",
        content: [
          "#!/bin/bash",
          'printf "%s\\n" "$*" >> /tmp/tailscale-calls',
          'case " $* " in',
          '  *" status --json "*)',
          "    state=NeedsLogin; [ -e /tmp/tailscale-running ] && state=Running",
          '    printf \'{\\n  "BackendState": "%s"\\n}\\n\' "$state" ;;',
          '  *" status "*) [ -e /tmp/tailscale-running ] ;;',
          '  *" up "*)',
          '    if [ -e /tmp/tailscale-up-fails ]; then echo "invalid key" >&2; exit 1; fi',
          "    touch /tmp/tailscale-running ;;",
          "esac",
        ].join("\n"),
      });
      await writeExecutable({
        containerId: id,
        filePath: "/tmp/ts-mock-tailscaled",
        content: [
          "#!/bin/bash",
          'for a; do case "$a" in --socket=*) sock="${a#--socket=}" ;; esac; done',
          "exec python3 -c 'import socket, sys, time; s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(); time.sleep(3600)' \"$sock\"",
        ].join("\n"),
      });
      const dir =
        "/home/coder/.coder-modules/noahjenkins/t3-code/tailscale/1.106.5";
      await execContainer(
        id,
        [
          "bash",
          "-c",
          `mkdir -p ${dir} && cp /tmp/ts-mock-tailscale ${dir}/tailscale && cp /tmp/ts-mock-tailscaled ${dir}/tailscaled`,
        ],
        ["--user", "coder"],
      );
    };

    test("signs in and publishes T3 Code with Tailscale Serve", async () => {
      const { id, scripts, env } = await setup({
        tailscale_auth_key: "tskey-auth-test",
        tailscale_hostname: "ts-test",
      });
      await mockTailscale(id);
      await installAndStart(id, scripts, env);

      const tsCalls = await readFileContainer(id, "/tmp/tailscale-calls");
      expect(tsCalls).toContain(
        "up --auth-key=tskey-auth-test --hostname=ts-test --timeout=60s",
      );
      const calls = await readFileContainer(id, mockCalls);
      expect(calls).toContain(`--port ${port} --tailscale-serve`);
    });

    test("starts T3 Code without Tailscale when sign-in fails", async () => {
      const { id, scripts, env } = await setup({
        tailscale_auth_key: "tskey-auth-used",
      });
      await mockTailscale(id);
      await execContainer(id, ["touch", "/tmp/tailscale-up-fails"]);
      const start = await installAndStart(id, scripts, env);
      expect(start.stdout).toContain("Tailscale sign-in failed");

      const calls = await readFileContainer(id, mockCalls);
      expect(calls).toContain(
        `serve --no-browser --host 127.0.0.1 --port ${port}`,
      );
      expect(calls).not.toContain("--tailscale-serve");
      const health = await execContainer(id, [
        "curl",
        "-s",
        "-o",
        "/dev/null",
        "-w",
        "%{http_code}",
        `http://127.0.0.1:${launcherPort}/healthz`,
      ]);
      expect(health.stdout).toBe("200");
    });
  });

  test("start logs stay private", async () => {
    const { id, scripts } = await setup();
    await installAndStart(id, scripts);
    const mode = await execContainer(id, [
      "stat",
      "-c",
      "%a",
      `${moduleLogDir}/t3.log`,
    ]);
    expect(mode.stdout.trim()).toBe("600");
  });
});
