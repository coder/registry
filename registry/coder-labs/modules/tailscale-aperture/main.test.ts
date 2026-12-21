import {
  afterEach,
  beforeAll,
  describe,
  expect,
  setDefaultTimeout,
  test,
} from "bun:test";
import {
  execContainer,
  readFileContainer,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
  TerraformState,
  writeExecutable,
} from "~test";
import path from "path";

const moduleDir = path.resolve(import.meta.dir);
const moduleDataDir =
  "/home/coder/.coder-modules/coder-labs/tailscale-aperture";
const image = "codercom/enterprise-base:ubuntu";
const authKey = "tskey-auth-mock-not-a-real-key";

const collectScripts = (state: TerraformState) => {
  const byDisplayName: Record<string, string> = {};
  for (const resource of state.resources) {
    if (resource.type !== "coder_script") continue;
    for (const instance of resource.instances) {
      const attrs = instance.attributes as Record<string, unknown>;
      byDisplayName[attrs.display_name as string] = attrs.script as string;
    }
  }
  const install = byDisplayName["Tailscale Aperture: Install Script"];
  const start = byDisplayName["Tailscale Aperture: Start Script"];
  if (!install || !start) {
    throw new Error("install or start script not found in terraform state");
  }
  return { install, start };
};

let cleanupFunctions: (() => Promise<void>)[] = [];
afterEach(async () => {
  const fns = cleanupFunctions.slice().reverse();
  cleanupFunctions = [];
  for (const fn of fns) {
    try {
      await fn();
    } catch (error) {
      console.error("Error during cleanup:", error);
    }
  }
});

// Containers share the host network, so each test uses its own port.
const setup = async ({
  vars,
  mock = true,
  coderMock = "#!/bin/bash\nexit 0\n",
  terraformEnv,
}: {
  vars: Record<string, string>;
  mock?: boolean;
  coderMock?: string;
  terraformEnv?: Record<string, string>;
}) => {
  const state = await runTerraformApply(
    moduleDir,
    {
      agent_id: "foo",
      ...vars,
    },
    terraformEnv,
  );
  const scripts = collectScripts(state);
  const id = await runContainer(image);
  cleanupFunctions.push(async () => {
    if (process.env["DEBUG"] === "true" || process.env["DEBUG"] === "1") {
      console.log(`Not removing container ${id} in debug mode`);
      return;
    }
    await removeContainer(id);
  });
  // The coder-utils wrappers call `coder exp sync`.
  await writeExecutable({
    containerId: id,
    filePath: "/usr/bin/coder",
    content: coderMock,
  });
  if (mock) {
    await writeExecutable({
      containerId: id,
      filePath: "/usr/local/bin/aperture",
      content: await Bun.file(
        path.join(moduleDir, "testdata", "aperture-mock.sh"),
      ).text(),
    });
  }
  return { id, scripts };
};

const run = async (
  id: string,
  script: string,
  env: Record<string, string> = {},
) => {
  await writeExecutable({
    containerId: id,
    filePath: "/tmp/run.sh",
    content: script,
  });
  const exports = Object.entries(env)
    .map(([k, v]) => `export ${k}='${v}' && `)
    .join("");
  const resp = await execContainer(id, ["bash", "-c", `${exports}/tmp/run.sh`]);
  if (resp.exitCode !== 0) {
    console.log(resp.stdout);
    console.log(resp.stderr);
  }
  return resp;
};

const calls = async (id: string) =>
  (await readFileContainer(id, "/home/coder/.mock-aperture/calls")).trim();

describe("tailscale-aperture", async () => {
  setDefaultTimeout(120 * 1000);

  beforeAll(async () => {
    await runTerraformInit(moduleDir);
  });

  testRequiredVariables(moduleDir, {
    agent_id: "foo",
  });

  test("configures the bridge and reports it ready", async () => {
    const { id, scripts } = await setup({
      vars: { port: "19891", tailscale_auth_key: authKey },
    });

    const install = await run(id, scripts.install);
    expect(install.exitCode).toBe(0);
    expect(install.stdout).toContain(
      "Aperture CLI v0.1.5 is already installed.",
    );
    expect(install.stdout).toContain(
      "Aperture CLI is installed and bridge coder is configured for http://ai.",
    );

    const start = await run(id, scripts.start);
    expect(start.exitCode).toBe(0);
    expect(start.stdout).toContain(
      "Aperture bridge is ready on http://127.0.0.1:19891 with 2 models.",
    );
    expect(start.stdout).toContain("ARG_AUTH_KEY: (set)");

    expect(await calls(id)).toBe(
      [
        "add bridge coder",
        "add endpoint coder http://ai",
        "serve authkey=set",
      ].join("\n"),
    );
    expect(
      await readFileContainer(id, "/home/coder/.mock-aperture/authkey"),
    ).toBe(authKey);

    // The bridge outlives the start script.
    const models = await execContainer(id, [
      "curl",
      "-sf",
      "http://127.0.0.1:19891/v1/models",
    ]);
    expect(models.exitCode).toBe(0);

    // The key reaches only the bridge process, never the logs.
    const logs = await execContainer(id, [
      "bash",
      "-c",
      `cat ${moduleDataDir}/logs/*.log`,
    ]);
    expect(logs.stdout).toContain("Aperture bridge is ready");
    expect(logs.stdout).not.toContain(authKey);
  });

  test("is idempotent across restarts", async () => {
    const { id, scripts } = await setup({ vars: { port: "19892" } });

    for (let i = 0; i < 2; i++) {
      expect((await run(id, scripts.install)).exitCode).toBe(0);
    }
    const first = await run(id, scripts.start);
    expect(first.exitCode).toBe(0);
    expect(first.stdout).toContain("ARG_AUTH_KEY: \n");
    const second = await run(id, scripts.start);
    expect(second.exitCode).toBe(0);
    expect(second.stdout).toContain(
      "Aperture bridge is already running on http://127.0.0.1:19892.",
    );
    expect(second.stdout).toContain(
      "Aperture bridge is ready on http://127.0.0.1:19892 with 2 models.",
    );

    expect(await calls(id)).toBe(
      [
        "add bridge coder",
        "add endpoint coder http://ai",
        "serve authkey=unset",
      ].join("\n"),
    );
  });

  test("replaces the endpoint when aperture_url changes", async () => {
    const { id, scripts } = await setup({ vars: { port: "19893" } });
    expect((await run(id, scripts.install)).exitCode).toBe(0);

    const changed = collectScripts(
      await runTerraformApply(moduleDir, {
        agent_id: "foo",
        port: "19893",
        aperture_url: "http://aperture",
      }),
    );
    const install = await run(id, changed.install);
    expect(install.exitCode).toBe(0);
    expect(install.stdout).toContain("Replacing Aperture endpoint coder");

    expect(await calls(id)).toBe(
      [
        "add bridge coder",
        "add endpoint coder http://ai",
        "delete endpoint coder",
        "add endpoint coder http://aperture",
      ].join("\n"),
    );
  });

  test("shows the login URL when there is no key", async () => {
    const { id, scripts } = await setup({
      vars: { port: "19894", ready_timeout: "3" },
    });
    expect((await run(id, scripts.install)).exitCode).toBe(0);

    const start = await run(id, scripts.start, { MOCK_APERTURE_LOGIN: "1" });
    expect(start.exitCode).toBe(0);
    expect(start.stdout).toContain(
      "No Tailscale auth key is set and the bridge has no saved login",
    );
    expect(start.stdout).toContain(
      "Open this URL to join the tailnet: https://login.tailscale.com/a/mock123",
    );
    expect(start.stdout).toContain(
      "Aperture bridge is waiting for the Tailscale login above.",
    );
  });

  test("fails when another process owns the port", async () => {
    const { id, scripts } = await setup({ vars: { port: "19895" } });
    expect((await run(id, scripts.install)).exitCode).toBe(0);
    await execContainer(id, [
      "bash",
      "-c",
      "setsid nohup python3 -m http.server 19895 --bind 127.0.0.1 > /dev/null 2>&1 < /dev/null &",
    ]);
    await execContainer(id, [
      "bash",
      "-c",
      "for i in $(seq 1 50); do curl -s -o /dev/null http://127.0.0.1:19895/ && exit 0; sleep 0.1; done; exit 1",
    ]);

    const start = await run(id, scripts.start);
    expect(start.exitCode).not.toBe(0);
    expect(start.stdout).toContain("port 19895 is in use by another process");
    expect(await calls(id)).not.toContain("serve");
  });

  test("joins as the workspace owner and removes the used link", async () => {
    const sessionToken = "mock-owner-session-token";
    const ownerKey = "tskey-auth-mock-owner-once";
    const { id, scripts } = await setup({
      vars: { port: "19897", tailscale_external_auth_id: "tailscale" },
      coderMock: [
        "#!/bin/bash",
        'if [ "$1 $2" = "external-auth access-token" ]; then',
        `  printf '%s' '${ownerKey}'`,
        "fi",
        "exit 0",
        "",
      ].join("\n"),
      terraformEnv: { CODER_WORKSPACE_OWNER_SESSION_TOKEN: sessionToken },
    });
    expect((await run(id, scripts.install)).exitCode).toBe(0);

    // A stand-in for the Coder API that records the unlink call.
    await execContainer(id, [
      "bash",
      "-c",
      `setsid nohup python3 -c '
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_DELETE(self):
        with open("/tmp/unlink", "a") as f:
            f.write(self.path + " " + self.headers.get("Coder-Session-Token", "") + "\\n")
        self.send_response(200)
        self.end_headers()
    def log_message(self, *a):
        pass
http.server.HTTPServer(("127.0.0.1", 19898), H).serve_forever()
' > /dev/null 2>&1 < /dev/null &
for i in $(seq 1 50); do curl -s -o /dev/null http://127.0.0.1:19898/ && exit 0; sleep 0.1; done; exit 1`,
    ]);

    const start = await run(id, scripts.start, {
      CODER_AGENT_URL: "http://127.0.0.1:19898/",
    });
    expect(start.exitCode).toBe(0);
    expect(start.stdout).toContain(
      "Joining the tailnet as the workspace owner",
    );
    expect(start.stdout).toContain(
      "Aperture bridge is ready on http://127.0.0.1:19897 with 2 models.",
    );
    expect(start.stdout).toContain(
      "Removed the used Tailscale login from Coder",
    );
    expect(
      await readFileContainer(id, "/home/coder/.mock-aperture/authkey"),
    ).toBe(ownerKey);
    expect((await readFileContainer(id, "/tmp/unlink")).trim()).toBe(
      `/api/v2/external-auth/tailscale ${sessionToken}`,
    );

    const logs = await execContainer(id, [
      "bash",
      "-c",
      `cat ${moduleDataDir}/logs/*.log`,
    ]);
    expect(logs.stdout).not.toContain(ownerKey);
    expect(logs.stdout).not.toContain(sessionToken);
  });

  test("installs the real Aperture CLI without root", async () => {
    const { id, scripts } = await setup({
      vars: { port: "19896" },
      mock: false,
    });

    const install = await run(id, scripts.install);
    expect(install.exitCode).toBe(0);
    expect(install.stdout).toContain(
      "Installing Aperture CLI v0.1.5 to /home/coder/.local/bin",
    );
    expect(install.stdout).toContain("Verifying checksum");
    expect(install.stdout).toMatch(
      /aperture-cli_linux_(amd64|arm64)\.tar\.gz: OK/,
    );
    expect(install.stdout).toContain("Aperture CLI: v0.1.5");

    const version = await execContainer(id, [
      "/home/coder/.local/bin/aperture",
      "--version",
    ]);
    expect(version.stdout).toStartWith("v0.1.5 ");

    const again = await run(id, scripts.install);
    expect(again.exitCode).toBe(0);
    expect(again.stdout).toContain("Aperture CLI v0.1.5 is already installed.");
    expect(again.stdout).toContain("Aperture bridge coder already exists.");
    expect(again.stdout).toContain(
      "Aperture endpoint coder already points at http://ai.",
    );
  });
});
