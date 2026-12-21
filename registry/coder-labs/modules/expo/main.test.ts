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
  readFileContainer,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  type TerraformState,
  writeExecutable,
} from "~test";

const moduleDir = path.resolve(import.meta.dir);
const home = "/home/coder";
const projectDir = `${home}/app`;
const scriptBinDir = "/tmp/coder-script-bin";
const helper = `${home}/.coder-modules/coder-labs/expo/bin/coder-expo`;
const installLog = `${home}/.coder-modules/coder-labs/expo/logs/install.log`;
const proxyURI = "https://{{port}}--main--ws--alice.apps.example.com";
const appURL = "https://expo--main--ws--alice.apps.example.com";

const scriptsByName = (state: TerraformState): Record<string, string> => {
  const scripts: Record<string, string> = {};
  for (const resource of state.resources) {
    if (resource.type !== "coder_script") continue;
    for (const instance of resource.instances) {
      const attrs = instance.attributes as Record<string, string>;
      scripts[attrs.display_name] = attrs.script;
    }
  }
  return scripts;
};

let cleanups: (() => Promise<void>)[] = [];
afterEach(async () => {
  const pending = cleanups.reverse();
  cleanups = [];
  for (const cleanup of pending) {
    await cleanup().catch((err) => console.error("cleanup failed:", err));
  }
});

// npm stub: reports a root-owned global prefix and fakes the eas-cli install,
// so the tests need no network access.
const npmStub = `#!/usr/bin/env bash
echo "$*" >> /tmp/npm-calls
if [ "$1 $2 $3" = "config get prefix" ]; then echo /usr/local; exit 0; fi
prefix=""
while [ $# -gt 0 ]; do
  if [ "$1" = "--prefix" ]; then prefix="$2"; fi
  shift
done
mkdir -p "$prefix/bin"
printf '#!/bin/sh\\necho "eas-cli/0.0.0-test"\\n' > "$prefix/bin/eas"
chmod +x "$prefix/bin/eas"
`;

// curl stub: serves a minimal expo/skills archive built in the container.
const curlStub = `#!/usr/bin/env bash
echo "$*" >> /tmp/curl-calls
cat /tmp/skills.tar.gz
`;

const buildSkillsArchive = [
  "set -e",
  "root=/tmp/skills-src/skills-main/plugins/expo/skills",
  'mkdir -p "$root/eas-simulator/references"',
  `printf -- '---\\nname: eas-simulator\\n---\\n' > "$root/eas-simulator/SKILL.md"`,
  'echo ref > "$root/eas-simulator/references/commands.md"',
  "tar -czf /tmp/skills.tar.gz -C /tmp/skills-src skills-main",
].join("\n");

const setup = async (vars: Record<string, string> = {}) => {
  const state = await runTerraformApply(moduleDir, {
    agent_id: "foo",
    workdir: projectDir,
    ...vars,
  });
  const scripts = scriptsByName(state);
  const id = await runContainer("codercom/enterprise-node:latest");
  cleanups.push(() => removeContainer(id));

  await writeExecutable({
    containerId: id,
    filePath: "/usr/bin/coder",
    content: "#!/bin/bash\nexit 0\n",
  });
  await writeExecutable({
    containerId: id,
    filePath: "/usr/local/bin/npm",
    content: npmStub,
  });
  await writeExecutable({
    containerId: id,
    filePath: "/usr/local/bin/curl",
    content: curlStub,
  });
  await execContainer(id, ["bash", "-c", buildSkillsArchive]);
  return { id, scripts };
};

const run = (id: string, command: string, env: Record<string, string> = {}) =>
  execContainer(
    id,
    ["bash", "-c", command],
    Object.entries({ CODER_SCRIPT_BIN_DIR: scriptBinDir, ...env }).flatMap(
      ([key, value]) => ["--env", `${key}=${value}`],
    ),
  );

const install = async (id: string, scripts: Record<string, string>) => {
  await writeExecutable({
    containerId: id,
    filePath: "/tmp/install.sh",
    content: scripts["Expo: Install Script"],
  });
  const resp = await run(id, "/tmp/install.sh");
  if (resp.exitCode !== 0) {
    console.log(resp.stdout, resp.stderr);
  }
  expect(resp.exitCode).toBe(0);
  return readFileContainer(id, installLog);
};

// A stand-in for Metro: answers /status and serves a manifest whose bundle
// URL uses the given origin.
const startFakeMetro = async (id: string, origin: string, port = 8081) => {
  const server = `
    require("http").createServer((req, res) => {
      if (req.url === "/status") return res.end("packager-status:running");
      res.setHeader("content-type", "application/json");
      res.end(JSON.stringify({ launchAsset: { url: "${origin}/index.bundle?platform=ios" } }));
    }).listen(${port});
  `;
  await execContainer(id, [
    "bash",
    "-c",
    `nohup node -e '${server}' > /tmp/fake-metro.log 2>&1 &`,
  ]);
  for (let i = 0; i < 50; i++) {
    const resp = await run(id, `${helper} status`);
    if (resp.exitCode === 0) return;
    await Bun.sleep(100);
  }
  throw new Error("fake Metro did not start");
};

setDefaultTimeout(90 * 1000);

describe("expo", () => {
  beforeAll(async () => {
    await runTerraformInit(moduleDir);
  });

  test("install-sets-up-helper-eas-and-skills", async () => {
    const { id, scripts } = await setup();
    await execContainer(id, ["bash", "-c", `mkdir -p ${projectDir}/.git`]);
    const log = await install(id, scripts);

    expect(log).toContain(`Installed ${helper}`);
    expect(log).toContain("EAS CLI version: eas-cli/0.0.0-test");
    expect(log).toContain("Installed Expo skill 'eas-simulator'");

    const npmCalls = await readFileContainer(id, "/tmp/npm-calls");
    expect(npmCalls).toContain(
      `install --global --no-fund --no-audit --prefix ${home}/.coder-modules/coder-labs/expo/npm-global eas-cli@latest`,
    );
    const curlCalls = await readFileContainer(id, "/tmp/curl-calls");
    expect(curlCalls.trim()).toBe(
      "-fsSL https://codeload.github.com/expo/skills/tar.gz/main",
    );

    const links = await run(
      id,
      `readlink ${scriptBinDir}/coder-expo ${scriptBinDir}/eas`,
    );
    expect(links.stdout.trim().split("\n")).toEqual([
      helper,
      `${home}/.coder-modules/coder-labs/expo/npm-global/bin/eas`,
    ]);

    for (const dir of [".coder/skills", ".claude/skills", ".agents/skills"]) {
      const skill = await run(
        id,
        `test -f ${home}/${dir}/eas-simulator/SKILL.md && test -f ${home}/${dir}/eas-simulator/references/commands.md && test ! -L ${home}/${dir}/eas-simulator`,
      );
      expect(skill.exitCode).toBe(0);
    }

    const exclude = await readFileContainer(
      id,
      `${projectDir}/.git/info/exclude`,
    );
    expect(exclude).toContain(".env.eas-simulator");
  });

  test("install-skips-optional-steps", async () => {
    const { id, scripts } = await setup({
      install_eas_cli: "false",
      agent_skills: "[]",
    });
    const log = await install(id, scripts);
    expect(log).toContain("Skipping EAS CLI installation.");
    expect(log).not.toContain("Installed Expo skill");
    const calls = await run(
      id,
      "test -e /tmp/npm-calls || test -e /tmp/curl-calls",
    );
    expect(calls.exitCode).not.toBe(0);
  });

  test("install-uses-mirrors", async () => {
    const mirror = "https://mirror.example.com/expo-skills.tar.gz";
    const { id, scripts } = await setup({
      npm_registry: "https://npm.example.com/",
      eas_cli_version: "18.5.0",
      agent_skills_archive_url: mirror,
    });
    const log = await install(id, scripts);
    expect(log).toContain("Installed Expo skill 'eas-simulator'");
    const npmCalls = await readFileContainer(id, "/tmp/npm-calls");
    expect(npmCalls).toContain("--registry https://npm.example.com/ --prefix");
    expect(npmCalls).toContain("eas-cli@18.5.0");
    const curlCalls = await readFileContainer(id, "/tmp/curl-calls");
    expect(curlCalls.trim()).toBe(`-fsSL ${mirror}`);
  });

  test("install-warns-on-unknown-skill", async () => {
    const { id, scripts } = await setup({
      agent_skills: '["not-a-skill"]',
    });
    const log = await install(id, scripts);
    expect(log).toContain(
      "WARNING: skill 'not-a-skill' was not found in https://codeload.github.com/expo/skills/tar.gz/main",
    );
  });

  test("helper-builds-coder-app-urls", async () => {
    const { id, scripts } = await setup();
    await install(id, scripts);
    const env = { VSCODE_PROXY_URI: proxyURI };

    const url = await run(id, `${helper} url`, env);
    expect(url.exitCode).toBe(0);
    expect(url.stdout.trim()).toBe(appURL);

    const expoGo = await run(id, `${helper} expo-go-url`, env);
    expect(expoGo.stdout.trim()).toBe(
      "exps://expo--main--ws--alice.apps.example.com",
    );

    const devClient = await run(id, `${helper} dev-client-url myapp`, env);
    expect(devClient.stdout.trim()).toBe(
      `myapp://expo-development-client/?url=${encodeURIComponent(appURL)}`,
    );

    const exports = await run(id, `${helper} env`, env);
    expect(exports.stdout.trim()).toBe(
      `export EXPO_PACKAGER_PROXY_URL='${appURL}'`,
    );
  });

  test("helper-requires-wildcard-access-url", async () => {
    const { id, scripts } = await setup();
    await install(id, scripts);
    const resp = await run(id, `unset VSCODE_PROXY_URI; ${helper} url`);
    expect(resp.exitCode).not.toBe(0);
    expect(resp.stderr).toContain("needs a wildcard access URL");
  });

  test("helper-reports-running-metro-url", async () => {
    const { id, scripts } = await setup({ metro_connection: "tunnel" });
    await install(id, scripts);

    const stopped = await run(id, `${helper} url`);
    expect(stopped.exitCode).not.toBe(0);
    expect(stopped.stderr).toContain("Metro is not running");

    await startFakeMetro(id, "https://abc-anonymous-8081.exp.direct");
    const url = await run(id, `${helper} url`);
    expect(url.stdout.trim()).toBe("https://abc-anonymous-8081.exp.direct");
  });

  test("helper-start-runs-expo-for-a-project-created-later", async () => {
    const { id, scripts } = await setup();
    await install(id, scripts);
    // The project, with its own git repository, appears after install.
    await execContainer(id, [
      "bash",
      "-c",
      `mkdir -p ${projectDir}/.git && echo '{}' > ${projectDir}/package.json`,
    ]);
    await writeExecutable({
      containerId: id,
      filePath: "/usr/local/bin/npx",
      content: `#!/usr/bin/env bash
echo "pwd=$PWD args=$* proxy=$EXPO_PACKAGER_PROXY_URL" > /tmp/npx-call
`,
    });

    const resp = await run(id, `${helper} start --clear`, {
      VSCODE_PROXY_URI: proxyURI,
    });
    expect(resp.exitCode).toBe(0);
    const call = await readFileContainer(id, "/tmp/npx-call");
    expect(call.trim()).toBe(
      `pwd=${projectDir} args=expo start --port 8081 --clear proxy=${appURL}`,
    );
    const exclude = await readFileContainer(
      id,
      `${projectDir}/.git/info/exclude`,
    );
    expect(exclude).toContain(".env.eas-simulator");
  });

  test("connect-starts-metro-or-shows-qr-and-log", async () => {
    const { id, scripts } = await setup();
    await install(id, scripts);
    const env = { VSCODE_PROXY_URI: proxyURI };
    // A project whose Expo CLI resolves toqr to a stub that returns a 3x3
    // code, so the rendered QR code is predictable.
    await execContainer(id, [
      "bash",
      "-c",
      [
        `mkdir -p ${projectDir} && cd ${projectDir}`,
        "echo '{}' > package.json",
        "mkdir -p node_modules/expo node_modules/@expo/cli node_modules/toqr",
        `echo '{"name":"expo"}' > node_modules/expo/package.json`,
        `echo '{"name":"@expo/cli"}' > node_modules/@expo/cli/package.json`,
        `echo 'exports.toQR = () => Uint8Array.from([1,0,1,0,1,0,1,0,1]);' > node_modules/toqr/index.js`,
      ].join(" && "),
    ]);
    await writeExecutable({
      containerId: id,
      filePath: "/usr/local/bin/npx",
      content: `#!/usr/bin/env bash
echo "args=$*" > /tmp/npx-call
`,
    });

    // Without Metro, connect runs it in the foreground.
    const started = await run(id, `${helper} connect`, env);
    expect(started.exitCode).toBe(0);
    expect(started.stdout).toContain("Metro is not running");
    const call = await readFileContainer(id, "/tmp/npx-call");
    expect(call.trim()).toBe("args=expo start --port 8081");

    // With Metro running, connect shows the QR code and follows the log.
    await startFakeMetro(id, appURL);
    await run(
      id,
      `mkdir -p ${home}/.coder-modules/coder-labs/expo/logs && echo "iOS Bundled" > ${home}/.coder-modules/coder-labs/expo/logs/metro.log`,
    );
    const shown = await run(id, `timeout 5 ${helper} connect`, env);
    expect(shown.exitCode).toBe(124);
    expect(shown.stdout).toContain(
      [
        "▄▄▄▄▄",
        "█▄▀▄█",
        "█▄█▄█",
        "exps://expo--main--ws--alice.apps.example.com",
      ].join("\n"),
    );
    expect(shown.stdout).toContain("iOS Bundled");
  });

  test("start-script-waits-for-dependencies", async () => {
    const { id, scripts } = await setup({ start_metro: "true" });
    await install(id, scripts);
    await execContainer(id, [
      "bash",
      "-c",
      `mkdir -p ${projectDir} && echo '{}' > ${projectDir}/package.json`,
    ]);
    await writeExecutable({
      containerId: id,
      filePath: "/tmp/start.sh",
      content: scripts["Expo: Start Script"],
    });
    const resp = await run(id, "/tmp/start.sh");
    expect(resp.exitCode).toBe(0);
    const log = await readFileContainer(
      id,
      `${home}/.coder-modules/coder-labs/expo/logs/start.log`,
    );
    expect(log).toContain("expo is not installed");
  });
});
