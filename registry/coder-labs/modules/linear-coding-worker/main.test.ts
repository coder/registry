import {
  afterAll,
  beforeAll,
  describe,
  expect,
  it,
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
  writeCoder,
} from "~test";

setDefaultTimeout(5 * 60 * 1000);

describe("linear-coding-worker", () => {
  let id: string;

  beforeAll(async () => {
    await runTerraformInit(import.meta.dir);
    id = await runContainer("codercom/enterprise-base:ubuntu");
    await writeCoder(id, "exit 0");
  });

  afterAll(async () => {
    await removeContainer(id);
  });

  testRequiredVariables(import.meta.dir, { agent_id: "test-agent" });

  it("installs the worker and waits for a Linear login", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "test-agent",
      folders: JSON.stringify(["~/projects", "~/my code/app", "/no-access"]),
    });
    const run = async (name: string) => {
      const script = findResourceInstance(state, "coder_script", name).script;
      const resp = await execContainer(id, [
        "bash",
        "-c",
        `export TMPDIR=/home/coder/custom-tmp CODER_SCRIPT_BIN_DIR=/tmp/coder-script-bin && mkdir -p $TMPDIR $CODER_SCRIPT_BIN_DIR && ${script}`,
      ]);
      if (resp.exitCode !== 0) console.log(resp.stdout, resp.stderr);
      expect(resp.exitCode).toBe(0);
      return resp.stdout;
    };

    const install = await run("install_script");
    expect(install).toMatch(/Installed Linear coding worker|already installed/);

    const version = await execContainer(id, [
      "bash",
      "-c",
      "/tmp/coder-script-bin/linear-local-coding-worker --version",
    ]);
    expect(version.stdout).toMatch(
      /^linear-local-coding-worker \d+\.\d+-[0-9a-f]{40}/,
    );

    const settings = await execContainer(id, [
      "bash",
      "-c",
      "cat ~/.linear/local-coding-worker/config.json",
    ]);
    expect(JSON.parse(settings.stdout).locations.folders).toEqual([
      "~/projects",
      "~/my code/app",
      "/no-access",
    ]);

    // A folder the user cannot create must not fail the install.
    const folders = await execContainer(id, [
      "bash",
      "-c",
      'test -d ~/projects && test -d "$HOME/my code/app" && test ! -e /no-access',
    ]);
    expect(folders.exitCode).toBe(0);

    // A PID left over from before a restart may now belong to another process.
    await execContainer(id, [
      "bash",
      "-c",
      "mkdir -p ~/.coder-modules/coder-labs/linear-coding-worker && (sleep 999 & echo $! > ~/.coder-modules/coder-labs/linear-coding-worker/worker.pid)",
    ]);
    const start = await run("start_script");
    expect(start).toContain("Started the Linear coding worker supervisor");
    expect(start).toContain("linear-local-coding-worker login");
    const supervisor = await execContainer(id, [
      "bash",
      "-c",
      "kill -0 $(cat ~/.coder-modules/coder-labs/linear-coding-worker/worker.pid)",
    ]);
    expect(supervisor.exitCode).toBe(0);
    expect(await run("start_script")).toContain("already running");

    const app = findResourceInstance(state, "coder_app", "login").command;
    const login = await execContainer(id, [
      "bash",
      "-c",
      `echo ${Buffer.from(app).toString("base64")} | base64 -d > /home/coder/app.sh && export TMPDIR=/home/coder/custom-tmp && timeout 10 script -qc "sh /home/coder/app.sh" /dev/null < /dev/null || true`,
    ]);
    expect(login.stdout).toContain("https://linear.app/oauth/authorize");
    expect(login.stdout).toContain("paste the address");

    expect(await run("install_script")).toContain("already installed");
  });
});
