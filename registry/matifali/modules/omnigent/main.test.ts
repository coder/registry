import {
  afterEach,
  beforeAll,
  describe,
  expect,
  it,
  setDefaultTimeout,
} from "bun:test";
import {
  execContainer,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
} from "~test";

setDefaultTimeout(60 * 1000);

const containers: string[] = [];

afterEach(async () => {
  for (const id of containers.splice(0)) {
    await removeContainer(id);
  }
});

// Runs the install script with stubs for the given commands. The curl stub
// records that it was called and serves a tampered archive.
const runInstall = async (
  vars: Record<string, string>,
  stubs: Record<string, string> = {},
  { image = "ubuntu:24.04", before = "true" } = {},
) => {
  const state = await runTerraformApply(import.meta.dir, {
    agent_id: "foo",
    ...vars,
  });
  const script = state.resources.find(
    (r) => r.type === "coder_script" && r.name === "install_script",
  )?.instances[0].attributes.script as string;

  const id = await runContainer(image);
  containers.push(id);

  const curl = `touch /tmp/curl-called
while [ $# -gt 0 ]; do [ "$1" = "-o" ] && echo tampered > "$2"; shift; done`;
  for (const [name, body] of Object.entries({ coder: "", curl, ...stubs })) {
    const encoded = Buffer.from(`#!/bin/sh\n${body}\n`).toString("base64");
    await execContainer(id, [
      "sh",
      "-c",
      `echo ${encoded} | base64 -d > /usr/local/bin/${name} && chmod +x /usr/local/bin/${name}`,
    ]);
  }

  await execContainer(id, ["sh", "-c", before]);
  const result = await execContainer(id, ["bash", "-c", script]);
  const exists = async (path: string) =>
    (await execContainer(id, ["test", "-e", path])).exitCode === 0;
  return {
    exitCode: result.exitCode,
    output: result.stdout + result.stderr,
    curlCalled: await exists("/tmp/curl-called"),
    uvInstalled: await exists("/root/.local/bin/uv"),
    omnigentLinked: await exists("/root/.local/bin/omnigent"),
    venvLocked: await exists(
      "/root/.coder-modules/matifali/omnigent/venv/requirements.lock",
    ),
  };
};

describe("omnigent", async () => {
  beforeAll(async () => {
    await runTerraformInit(import.meta.dir);
  });

  it.each([
    ["pinned", {}],
    ["latest", { omnigent_version: "latest" }],
  ])("aborts on a tampered uv archive (%s)", async (_, variables) => {
    const result = await runInstall(variables);
    expect(result.output).toContain("checksum mismatch");
    expect(result.exitCode).not.toBe(0);
    expect(result.curlCalled).toBe(true);
    expect(result.uvInstalled).toBe(false);
  });

  it("downloads nothing when the requested version is installed", async () => {
    const result = await runInstall(
      { omnigent_version: "0.26.0" },
      { omnigent: 'echo "omnigent 0.26.0"' },
    );
    expect(result.output).toContain("0.26.0 is already installed");
    expect(result.exitCode).toBe(0);
    expect(result.curlCalled).toBe(false);
  });

  it("uses the image's version when an old install hides it", async () => {
    const result = await runInstall(
      { omnigent_version: "0.26.0" },
      { omnigent: 'echo "omnigent 0.26.0"' },
      {
        before: `mkdir -p /root/.local/bin
printf '#!/bin/sh\necho omnigent 0.12.0\n' > /root/.local/bin/omnigent
chmod +x /root/.local/bin/omnigent`,
      },
    );
    expect(result.output).toContain("0.26.0 is already installed");
    expect(result.exitCode).toBe(0);
    expect(result.curlCalled).toBe(false);
  });

  it.each([
    ["keeps", "a venv with the same lock", true],
    ["reinstalls", "a venv without a lock", false],
  ])("%s %s on an image without cmp", async (_, __, locked) => {
    const lock = "omnigent==0.26.0 --hash=sha256:abc";
    const venv = "/root/.coder-modules/matifali/omnigent/venv";
    const result = await runInstall(
      { omnigent_version: "0.26.0", omnigent_requirements: lock },
      {},
      {
        before: `rm "$(command -v cmp)"
mkdir -p ${venv}/bin /root/.local/bin
printf '#!/bin/sh\necho omnigent 0.26.0\n' > ${venv}/bin/omnigent
chmod +x ${venv}/bin/omnigent
ln -s ${venv}/bin/omnigent /root/.local/bin/omnigent
${locked ? `printf '%s' '${lock}' > ${venv}/requirements.lock` : ""}`,
      },
    );
    expect(result.output).toContain(
      locked ? "0.26.0 is already installed" : "Installing uv",
    );
    expect(result.exitCode === 0).toBe(locked);
    expect(result.curlCalled).toBe(!locked);
  });

  it.each([
    ["installs the latest version when asked to", true, false, 0],
    ["keeps the installed version when PyPI is unreachable", false, true, 0],
    ["fails when nothing can be installed", false, false, 1],
  ])("%s", async (_, online, installed, exitCode) => {
    const venv = "/root/.coder-modules/matifali/omnigent/venv";
    const install = (version: string) => `mkdir -p ${venv}/bin
printf '#!/bin/sh\necho omnigent ${version}\n' > ${venv}/bin/omnigent
chmod +x ${venv}/bin/omnigent`;
    const result = await runInstall(
      { omnigent_version: "latest" },
      {
        uv: `[ "$1" = pip ] || exit 0
echo "uv $*"
${online ? install("9.9.9") : "exit 1"}`,
      },
      {
        before: installed
          ? `${install("0.27.0")}
touch ${venv}/requirements.lock
mkdir -p /root/.local/bin
ln -s ${venv}/bin/omnigent /root/.local/bin/omnigent`
          : "true",
      },
    );
    expect(result.exitCode).toBe(exitCode);
    expect(result.output).toContain("without hash verification");
    expect(result.output).toContain("--only-binary :all: omnigent[databricks]");
    if (online) expect(result.output).toContain("omnigent 9.9.9");
    if (installed) expect(result.output).toContain("Keeping omnigent 0.27.0");
    expect(result.venvLocked).toBe(false);
  });

  it("aborts when a package does not match its locked hash", async () => {
    const result = await runInstall(
      {
        omnigent_version: "0.26.0",
        omnigent_requirements: `six==1.17.0 --hash=sha256:${"0".repeat(64)}`,
      },
      {},
      { image: "ghcr.io/astral-sh/uv:python3.12-bookworm-slim" },
    );
    expect(result.output).toContain("Hash mismatch");
    expect(result.exitCode).not.toBe(0);
    expect(result.omnigentLinked).toBe(false);
  });

  it("refuses a version it has no hashes for", async () => {
    const result = await runInstall({ omnigent_version: "0.26.0" });
    expect(result.output).toContain("has no hashes for it");
    expect(result.exitCode).not.toBe(0);
    expect(result.curlCalled).toBe(false);
  });

  it("routes Codex through AI Gateway only when it is safe to", async () => {
    const state = await runTerraformApply(import.meta.dir, { agent_id: "foo" });
    const script = state.resources.find(
      (r) => r.type === "coder_script" && r.name === "start_script",
    )?.instances[0].attributes.script as string;
    const id = await runContainer("python:3.12-slim");
    containers.push(id);
    const sh = async (command: string) => {
      const result = await execContainer(id, ["bash", "-c", command]);
      expect(result.exitCode, result.stdout + result.stderr).toBe(0);
      return result.stdout;
    };
    await sh(`pip install -q PyYAML 2>/dev/null
for name in curl omnigent coder; do printf '#!/bin/sh\n' > /usr/local/bin/$name; chmod +x /usr/local/bin/$name; done
mkdir -p ~/.codex ~/.omnigent ~/.coder-modules/matifali/omnigent/{scripts,logs}`);

    const gateway = `model_provider = "aigateway"
[model_providers.aigateway]
env_key = "OPENAI_CODER_AIGATEWAY_SESSION_TOKEN"
`;
    const token = "OPENAI_CODER_AIGATEWAY_SESSION_TOKEN=secret-token";
    const start = async (codex: string, env: string, config?: string) => {
      await sh(`printf '%s' '${codex}' > ~/.codex/config.toml`);
      if (config !== undefined) {
        await sh(`printf '%s' '${config}' > ~/.omnigent/config.yaml`);
      }
      const encoded = Buffer.from(script).toString("base64");
      await sh(
        `echo ${encoded} | base64 -d | env CODER_WORKSPACE_ID=foo ${env} bash`,
      );
      return sh("cat ~/.omnigent/config.yaml");
    };

    const base = "server: http://localhost:6767\n";
    const routed = await start(gateway, token, base);
    expect(routed).toContain(base);
    expect(routed).toContain("model_provider: aigateway");
    expect(routed).not.toContain("secret-token");
    expect(await start(gateway, token)).toBe(routed);
    expect(await start("", "A=b")).toBe(base);

    const own = `${base}providers:\n  mine:\n    kind: subscription\n`;
    expect(await start(gateway, token, own)).toBe(own);
    expect(await start(gateway, `${token} OPENAI_API_KEY=key`, base)).toBe(
      base,
    );
    expect(await start("", token, base)).toBe(base);
    expect(await start("not toml [", token, base)).toBe(base);
  });
});
