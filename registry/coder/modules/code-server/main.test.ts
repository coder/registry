import {
  describe,
  expect,
  it,
  beforeAll,
  afterEach,
  setDefaultTimeout,
} from "bun:test";
import { spawn } from "bun";
import {
  execContainer,
  findResourceInstance,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
} from "~test";

setDefaultTimeout(2 * 60 * 1000);

// Mock code-server CLI that records every `--install-extension <id>` call as
// "INSTALLED:<id>" on stdout so tests can assert which extensions the script
// tried to install. `--list-extensions` returns nothing (no cached extensions).
const MOCK_CODE_SERVER = `#!/bin/bash
if [ "$1" = "--list-extensions" ]; then
  exit 0
fi
prev=""
for arg in "$@"; do
  if [ "$prev" = "--install-extension" ]; then
    echo "INSTALLED:$arg"
  fi
  prev="$arg"
done
exit 0`;

// A .vscode/extensions.json exercising every JSONC feature the stripper must
// handle: a standalone line comment, an end-of-line comment, a block comment
// containing a URL (the case the previous sed pipeline corrupted), a multi-line
// block comment, and a trailing comma.
const JSONC_EXTENSIONS_JSON = `{
  // Recommended extensions for this workspace
  "recommendations": [
    "ms-python.python", // Python language support
    /* linting - see https://open-vsx.org for the registry */
    "dbaeumer.vscode-eslint",
    /*
     * Formatting tools
     */
    "esbenp.prettier-vscode", // trailing comma below is intentional
  ]
}`;

// Every container test needs jq and curl. Installing them with apt-get in
// each test made the suite flaky: a slow Ubuntu mirror could hang one install
// past the test timeout. Build the image once, with apt retries and timeouts,
// so a bad mirror costs one retry in beforeAll instead of a failed test.
const TEST_IMAGE = "registry-test/code-server:ubuntu-22.04";
const TEST_IMAGE_DOCKERFILE = `FROM ubuntu:22.04
RUN apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 update -qq \\
  && apt-get -o Acquire::Retries=5 -o Acquire::http::Timeout=30 install -y -qq --no-install-recommends ca-certificates curl jq \\
  && rm -rf /var/lib/apt/lists/*
`;

const buildTestImage = async () => {
  const proc = spawn(["docker", "build", "-q", "-t", TEST_IMAGE, "-"], {
    stdin: new Blob([TEST_IMAGE_DOCKERFILE]),
    stdout: "pipe",
    stderr: "pipe",
  });
  const [stdout, stderr, exitCode] = await Promise.all([
    new Response(proc.stdout).text(),
    new Response(proc.stderr).text(),
    proc.exited,
  ]);
  if (exitCode !== 0) {
    throw new Error(`docker build ${TEST_IMAGE} failed:\n${stdout}${stderr}`);
  }
};

let cleanupContainers: string[] = [];

afterEach(async () => {
  for (const id of cleanupContainers) {
    try {
      await removeContainer(id);
    } catch {
      // Ignore cleanup errors
    }
  }
  cleanupContainers = [];
});

describe("code-server", async () => {
  beforeAll(
    async () => {
      await Promise.all([runTerraformInit(import.meta.dir), buildTestImage()]);
    },
    5 * 60 * 1000,
  );

  testRequiredVariables(import.meta.dir, {
    agent_id: "foo",
  });

  it("use_cached and offline can not be used together", () => {
    const t = async () => {
      await runTerraformApply(import.meta.dir, {
        agent_id: "foo",
        use_cached: "true",
        offline: "true",
      });
    };
    expect(t).toThrow("Offline and Use Cached can not be used together");
  });

  it("offline and extensions can not be used together", () => {
    const t = async () => {
      await runTerraformApply(import.meta.dir, {
        agent_id: "foo",
        offline: "true",
        extensions: '["1", "2"]',
      });
    };
    expect(t).toThrow("Offline mode does not allow extensions to be installed");
  });

  it("creates user settings file with correct content", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      offline: true,
      settings: '{"editor.fontSize": 14}',
    });

    const containerId = await runContainer(TEST_IMAGE);
    cleanupContainers.push(containerId);

    // Create a mock code-server CLI
    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /tmp/code-server/bin && cat > /tmp/code-server/bin/code-server << 'MOCKEOF'
#!/bin/bash
if [ "$1" = "--list-extensions" ]; then
  exit 0
fi
echo "Mock code-server running"
exit 0
MOCKEOF
chmod +x /tmp/code-server/bin/code-server`,
    ]);

    const script = findResourceInstance(state, "coder_script");

    const scriptResult = await execContainer(containerId, [
      "bash",
      "-c",
      script.script,
    ]);
    expect(scriptResult.exitCode).toBe(0);

    const settingsResult = await execContainer(containerId, [
      "cat",
      "/root/.local/share/code-server/User/settings.json",
    ]);

    expect(settingsResult.exitCode).toBe(0);
    expect(settingsResult.stdout).toContain("editor.fontSize");
    expect(settingsResult.stdout).toContain("14");
  });

  it("merges user settings with existing settings file", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      offline: true,
      settings: '{"new.setting": "new_value"}',
    });

    const containerId = await runContainer(TEST_IMAGE);
    cleanupContainers.push(containerId);

    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /tmp/code-server/bin && cat > /tmp/code-server/bin/code-server << 'MOCKEOF'
#!/bin/bash
if [ "$1" = "--list-extensions" ]; then
  exit 0
fi
echo "Mock code-server running"
exit 0
MOCKEOF
chmod +x /tmp/code-server/bin/code-server`,
    ]);

    // Pre-create an existing settings file
    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /root/.local/share/code-server/User && echo '{"existing.setting": "existing_value"}' > /root/.local/share/code-server/User/settings.json`,
    ]);

    const script = findResourceInstance(state, "coder_script");

    const scriptResult = await execContainer(containerId, [
      "bash",
      "-c",
      script.script,
    ]);
    expect(scriptResult.exitCode).toBe(0);

    const settingsResult = await execContainer(containerId, [
      "cat",
      "/root/.local/share/code-server/User/settings.json",
    ]);

    expect(settingsResult.exitCode).toBe(0);
    expect(settingsResult.stdout).toContain("existing.setting");
    expect(settingsResult.stdout).toContain("existing_value");
    expect(settingsResult.stdout).toContain("new.setting");
    expect(settingsResult.stdout).toContain("new_value");
  });

  it("merges machine settings with existing settings file", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      offline: true,
      machine_settings: '{"template.setting": "template_value"}',
    });

    const containerId = await runContainer(TEST_IMAGE);
    cleanupContainers.push(containerId);

    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /tmp/code-server/bin && cat > /tmp/code-server/bin/code-server << 'MOCKEOF'
#!/bin/bash
if [ "$1" = "--list-extensions" ]; then
  exit 0
fi
echo "Mock code-server running"
exit 0
MOCKEOF
chmod +x /tmp/code-server/bin/code-server`,
    ]);

    // Pre-create an existing Machine settings file
    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /root/.local/share/code-server/Machine && echo '{"existing.machine": "machine_value"}' > /root/.local/share/code-server/Machine/settings.json`,
    ]);

    const script = findResourceInstance(state, "coder_script");

    const scriptResult = await execContainer(containerId, [
      "bash",
      "-c",
      script.script,
    ]);
    expect(scriptResult.exitCode).toBe(0);

    const settingsResult = await execContainer(containerId, [
      "cat",
      "/root/.local/share/code-server/Machine/settings.json",
    ]);

    expect(settingsResult.exitCode).toBe(0);
    expect(settingsResult.stdout).toContain("existing.machine");
    expect(settingsResult.stdout).toContain("machine_value");
    expect(settingsResult.stdout).toContain("template.setting");
    expect(settingsResult.stdout).toContain("template_value");
  });

  it("auto-installs recommended extensions from a JSONC extensions.json", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      use_cached: true,
      auto_install_extensions: true,
    });

    const containerId = await runContainer(TEST_IMAGE);
    cleanupContainers.push(containerId);

    // use_cached + a pre-existing binary skips the real install so the script
    // reaches the auto-install path.
    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /tmp/code-server/bin && cat > /tmp/code-server/bin/code-server << 'MOCKEOF'
${MOCK_CODE_SERVER}
MOCKEOF
chmod +x /tmp/code-server/bin/code-server`,
    ]);

    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /root/.vscode && cat > /root/.vscode/extensions.json << 'JSONCEOF'
${JSONC_EXTENSIONS_JSON}
JSONCEOF`,
    ]);

    const script = findResourceInstance(state, "coder_script");
    const result = await execContainer(containerId, [
      "bash",
      "-c",
      script.script,
    ]);

    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("INSTALLED:ms-python.python");
    expect(result.stdout).toContain("INSTALLED:dbaeumer.vscode-eslint");
    expect(result.stdout).toContain("INSTALLED:esbenp.prettier-vscode");
  });

  it("runs a preparation script before auto-installing extensions", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      use_cached: true,
      auto_install_extensions: true,
      folder: "/workspace/project",
      pre_auto_install_extensions_script: `
for attempt in 1 2 3 4 5; do
  if [ -f /workspace/project/.vscode/extensions.json ]; then
    exit 0
  fi
  sleep 1
done
exit 1`,
    });

    const containerId = await runContainer(TEST_IMAGE);
    cleanupContainers.push(containerId);

    await execContainer(containerId, [
      "bash",
      "-c",
      `cat > /usr/local/bin/jq << 'JQEOF'
#!/bin/sh
cat > /dev/null
printf 'ms-python.python\n'
JQEOF
chmod +x /usr/local/bin/jq
mkdir -p /tmp/code-server/bin && cat > /tmp/code-server/bin/code-server << 'MOCKEOF'
${MOCK_CODE_SERVER}
MOCKEOF
chmod +x /tmp/code-server/bin/code-server`,
    ]);
    await execContainer(containerId, [
      "bash",
      "-c",
      `nohup bash -c 'sleep 2
mkdir -p /workspace/project/.vscode
cat > /workspace/project/.vscode/extensions.json << 'JSONEOF'
{"recommendations":["ms-python.python"]}
JSONEOF
' > /tmp/delayed-workspace.log 2>&1 &`,
    ]);

    const script = findResourceInstance(state, "coder_script");
    const result = await execContainer(containerId, [
      "bash",
      "-c",
      script.script,
    ]);

    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("INSTALLED:ms-python.python");
  });

  it("does not error on an extensions.json without a recommendations key", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      use_cached: true,
      auto_install_extensions: true,
    });

    const containerId = await runContainer(TEST_IMAGE);
    cleanupContainers.push(containerId);

    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /tmp/code-server/bin && cat > /tmp/code-server/bin/code-server << 'MOCKEOF'
${MOCK_CODE_SERVER}
MOCKEOF
chmod +x /tmp/code-server/bin/code-server`,
    ]);

    // Valid JSON, but no `recommendations` key. The null-safe query
    // `(.recommendations // [])[]` must not make jq error on the missing key.
    await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /root/.vscode && cat > /root/.vscode/extensions.json << 'JSONCEOF'
{
  "unwantedRecommendations": ["ms-python.python"]
}
JSONCEOF`,
    ]);

    const script = findResourceInstance(state, "coder_script");
    const result = await execContainer(containerId, [
      "bash",
      "-c",
      script.script,
    ]);

    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("Installing extensions from");
    expect(result.stdout).not.toContain("INSTALLED:");
    expect(result.stderr).not.toContain("jq: error");
  });

  it("installs and runs code-server", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
    });

    const id = await runContainer(TEST_IMAGE);
    cleanupContainers.push(id);

    const script = findResourceInstance(state, "coder_script").script;
    const result = await execContainer(id, ["bash", "-c", script]);
    if (result.exitCode !== 0) {
      console.log(result.stdout);
      console.log(result.stderr);
    }
    expect(result.exitCode).toBe(0);

    const version = await execContainer(id, [
      "/tmp/code-server/bin/code-server",
      "--version",
    ]);
    expect(version.exitCode).toBe(0);
    expect(version.stdout).toMatch(/\d+\.\d+\.\d+/);

    const health = await execContainer(id, [
      "curl",
      "--retry",
      "10",
      "--retry-delay",
      "1",
      "--retry-all-errors",
      "-sf",
      "http://localhost:13337/healthz",
    ]);
    expect(health.exitCode).toBe(0);
  });
});
