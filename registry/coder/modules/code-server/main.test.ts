import {
  describe,
  expect,
  it,
  beforeAll,
  afterEach,
  setDefaultTimeout,
} from "bun:test";
import {
  execContainer,
  findResourceInstance,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
  withJq,
} from "~test";

setDefaultTimeout(2 * 60 * 1000);

// Mock code-server CLI that records every `--install-extension <id>` call as
// "INSTALLED:<id>" on stdout and logs "SERVER_STARTED" when launched as the
// background server. `--list-extensions` returns nothing (no cached extensions).
const MOCK_CODE_SERVER = `#!/bin/bash
if [ "$1" = "--list-extensions" ]; then
  exit 0
fi
prev=""
found_install=false
for arg in "$@"; do
  if [ "$prev" = "--install-extension" ]; then
    echo "INSTALLED:$arg"
    found_install=true
  fi
  prev="$arg"
done
if [ "$found_install" = false ]; then
  echo "SERVER_STARTED"
fi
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
  beforeAll(async () => {
    await runTerraformInit(import.meta.dir);
  });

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

    const containerId = await runContainer("ubuntu:22.04");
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

    const containerId = await runContainer(await withJq("ubuntu:22.04"));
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

    const containerId = await runContainer(await withJq("ubuntu:22.04"));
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

    const containerId = await runContainer(await withJq("ubuntu:22.04"));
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

    const containerId = await runContainer("ubuntu:22.04");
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

    const containerId = await runContainer(await withJq("ubuntu:22.04"));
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

  const runAutoInstallWithMock = async (
    image: string,
    vars: Record<string, string | boolean>,
    setupScript: string,
  ) => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      use_cached: true,
      auto_install_extensions: true,
      ...vars,
    });

    const containerId = await runContainer(image);
    cleanupContainers.push(containerId);

    const setupResult = await execContainer(containerId, [
      "bash",
      "-c",
      `mkdir -p /tmp/code-server/bin && cat > /tmp/code-server/bin/code-server << 'MOCKEOF'
${MOCK_CODE_SERVER}
MOCKEOF
chmod +x /tmp/code-server/bin/code-server
${setupScript}`,
    ]);
    if (setupResult.exitCode !== 0) {
      console.log(setupResult.stdout);
      console.log(setupResult.stderr);
    }
    expect(setupResult.exitCode).toBe(0);

    const script = findResourceInstance(state, "coder_script");
    const result = await execContainer(containerId, [
      "bash",
      "-c",
      `${script.script}\nwait`,
    ]);
    if (result.exitCode !== 0) {
      console.log(result.stdout);
      console.log(result.stderr);
    }

    const logResult = await execContainer(containerId, [
      "cat",
      "/tmp/code-server.log",
    ]);
    if (logResult.exitCode !== 0) {
      console.log(logResult.stdout);
      console.log(logResult.stderr);
    }
    return { result, logResult };
  };

  it("auto-installs recommended extensions from extensions.json using python3 when jq is missing", async () => {
    const { result, logResult } = await runAutoInstallWithMock(
      "python:3.12-slim",
      {},
      `mkdir -p /root/.vscode && cat > /root/.vscode/extensions.json << 'JSONCEOF'
${JSONC_EXTENSIONS_JSON}
JSONCEOF`,
    );

    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("INSTALLED:ms-python.python");
    expect(result.stdout).toContain("INSTALLED:dbaeumer.vscode-eslint");
    expect(result.stdout).toContain("INSTALLED:esbenp.prettier-vscode");
    expect(logResult.exitCode).toBe(0);
    expect(logResult.stdout).toContain("SERVER_STARTED");
  });

  it("auto-installs recommended extensions from a .code-workspace file using python3 when jq is missing", async () => {
    const { result, logResult } = await runAutoInstallWithMock(
      "python:3.12-slim",
      { workspace: "/root/project.code-workspace" },
      `cat > /root/project.code-workspace << 'JSONCEOF'
{
  // Workspace recommendations
  "folders": [{ "path": "." }],
  "extensions": {
    "recommendations": [
      "ms-python.python", // Python
      "dbaeumer.vscode-eslint",
    ]
  }
}
JSONCEOF`,
    );

    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("INSTALLED:ms-python.python");
    expect(result.stdout).toContain("INSTALLED:dbaeumer.vscode-eslint");
    expect(logResult.exitCode).toBe(0);
    expect(logResult.stdout).toContain("SERVER_STARTED");
  });

  it("handles invalid and non-list recommendations gracefully with python3 when jq is missing", async () => {
    // Non-list recommendations (e.g. a string) must not iterate character-by-character.
    const nonList = await runAutoInstallWithMock(
      "python:3.12-slim",
      {},
      `mkdir -p /root/.vscode && echo '{"recommendations":"ms-python.python"}' > /root/.vscode/extensions.json`,
    );
    expect(nonList.result.exitCode).toBe(0);
    expect(nonList.result.stdout).not.toContain("INSTALLED:");
    expect(nonList.result.stderr).toBe("");
    expect(nonList.logResult.stdout).toContain("SERVER_STARTED");

    // Malformed JSON warns cleanly without a traceback and still starts code-server.
    const malformed = await runAutoInstallWithMock(
      "python:3.12-slim",
      { workspace: "/root/broken.code-workspace" },
      `echo '{not valid json' > /root/broken.code-workspace`,
    );
    expect(malformed.result.exitCode).toBe(0);
    expect(malformed.result.stdout).toContain("Warning: Failed to parse");
    expect(malformed.result.stderr).not.toContain("Traceback");
    expect(malformed.logResult.stdout).toContain("SERVER_STARTED");
  });

  it("still starts code-server when auto_install_extensions is enabled without jq or python3", async () => {
    const { result, logResult } = await runAutoInstallWithMock(
      "ubuntu:22.04",
      {},
      `mkdir -p /root/.vscode && echo '{"recommendations":["ms-python.python"]}' > /root/.vscode/extensions.json`,
    );

    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("jq or python3 is required");
    expect(logResult.exitCode).toBe(0);
    expect(logResult.stdout).toContain("SERVER_STARTED");
  });

  it("installs and runs code-server", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
    });

    // ubuntu:22.04 plus curl and CA certificates, for the real download.
    const id = await runContainer("buildpack-deps:jammy-curl");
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
