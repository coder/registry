import { afterEach, describe, expect, it } from "bun:test";
import {
  execContainer,
  readFileContainer,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
  writeExecutable,
  type TerraformState,
} from "~test";

const scriptsOf = (state: TerraformState): Record<string, string> => {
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

let containers: string[] = [];
afterEach(async () => {
  for (const id of containers) await removeContainer(id);
  containers = [];
}, 30000);

// Runs the module's install and start scripts in a container, in the order coder-utils enforces.
const runModule = async (
  vars: Record<string, string>,
  image: string,
  setup: string,
  env = "",
) => {
  const state = await runTerraformApply(import.meta.dir, {
    agent_id: "foo",
    ...vars,
  });
  const scripts = scriptsOf(state);
  const id = await runContainer(image);
  containers.push(id);
  const prep = await execContainer(id, ["sh", "-c", setup]);
  expect(prep.exitCode).toBe(0);
  // coder-utils orders the scripts with `coder exp sync`.
  await writeExecutable({
    containerId: id,
    filePath: "/usr/bin/coder",
    content: "#!/bin/sh\nexit 0\n",
  });
  let stdout = "";
  for (const name of ["Rex: Install Script", "Rex: Start Script"]) {
    expect(scripts[name]).toBeDefined();
    await writeExecutable({
      containerId: id,
      filePath: "/tmp/script.sh",
      content: scripts[name],
    });
    const out = await execContainer(id, [
      "bash",
      "-c",
      `${env} bash /tmp/script.sh`,
    ]);
    stdout += out.stdout;
    if (out.exitCode !== 0) {
      console.log(out.stdout, out.stderr);
      throw new Error(`${name} exited ${out.exitCode}`);
    }
  }
  return { id, stdout };
};

const debian =
  "apt-get update -qq && apt-get install -y -qq curl ca-certificates > /dev/null";

describe("rex", async () => {
  await runTerraformInit(import.meta.dir);

  testRequiredVariables(import.meta.dir, {
    agent_id: "foo",
  });

  it("installs the pinned release and starts the server on glibc", async () => {
    const { id, stdout } = await runModule(
      { skill_agents: '["claude"]' },
      "debian:bookworm-slim",
      debian,
    );
    expect(stdout).toContain("Checksum verified.");
    expect(stdout).toContain("rex 1.0.2-preview.3");
    expect(stdout).toContain("Rex server is running.");
    expect(stdout).toContain("open the Pair phone app");
    const log = await readFileContainer(
      id,
      "/root/.coder-modules/coder-labs/rex/logs/install.log",
    );
    expect(log).toContain("Checksum verified.");
  }, 120000);

  it("installs the musl build on Alpine", async () => {
    const { stdout } = await runModule(
      { setup_skill: "false" },
      "bash:5",
      "apk add -q curl",
    );
    expect(stdout).toContain("(amd64-musl)");
    expect(stdout).toContain("rex 1.0.2-preview.3");
  }, 120000);

  it("uses the rex that the image already has", async () => {
    const fake = [
      "#!/bin/sh",
      'case "$1" in version) echo "rex 9.9.9" ;; esac',
      "exit 0",
    ].join("\n");
    const { stdout } = await runModule(
      { install_rex: "false", setup_skill: "false" },
      "debian:bookworm-slim",
      `printf '%s\\n' '${fake.replace(/'/g, "'\\''")}' > /usr/local/bin/rex && chmod +x /usr/local/bin/rex`,
    );
    expect(stdout).toContain("Using Rex 9.9.9 from /usr/local/bin/rex.");
    expect(stdout).not.toContain("Installing Rex");
  }, 120000);

  it("takes back saved sessions when the machine ID changes", async () => {
    const stale = "00000000000000000000000000000000";
    // A saved session from an earlier container with another machine ID.
    const { id, stdout } = await runModule(
      { setup_skill: "false" },
      "debian:bookworm-slim",
      `${debian} && mkdir -p /root/.local/state/rex && echo ${stale} > /root/.local/state/rex/machine-owner`,
    );
    expect(stdout).toContain("Rex server is running.");
    const owner = await execContainer(id, [
      "sh",
      "-c",
      "cat /root/.local/state/rex/machine-owner 2>/dev/null || true",
    ]);
    expect(owner.stdout).not.toContain(stale);
  }, 120000);

  it("starts Rex on the tailnet with the auth key from a file", async () => {
    // Records how the start script calls rex, and what the key file holds at that moment.
    const fake = [
      "#!/bin/sh",
      'case "$1" in version) echo "rex 9.9.9" ;; esac',
      'if [ "$1 $2" = "server start" ]; then',
      '  echo "$@" > /tmp/rex-args',
      '  while [ $# -gt 0 ]; do [ "$1" = --tailscale-auth-key-file ] && cat "$2" > /tmp/rex-key; shift; done',
      "fi",
      "exit 0",
    ].join("\n");
    const { id, stdout } = await runModule(
      {
        install_rex: "false",
        setup_skill: "false",
        pairing: '["tailscale"]',
        tailscale_hostname: "my-rex",
        tailscale_tags: '["tag:rex"]',
      },
      "debian:bookworm-slim",
      `printf '%s\\n' '${fake.replace(/'/g, "'\\''")}' > /usr/local/bin/rex && chmod +x /usr/local/bin/rex`,
      "REX_TAILSCALE_AUTH_KEY=tskey-test",
    );
    expect(stdout).toContain("Rex also serves on your tailnet as my-rex.");
    const check = await execContainer(id, [
      "sh",
      "-c",
      "cat /tmp/rex-args /tmp/rex-key; test -e /root/.coder-modules/coder-labs/rex/tailscale-auth-key && echo KEY_FILE_LEFT",
    ]);
    expect(check.stdout).toContain(
      "--tailscale --tailscale-hostname my-rex --tailscale-advertise-tag tag:rex --tailscale-auth-key-file",
    );
    expect(check.stdout).toContain("tskey-test");
    expect(check.stdout).not.toContain("KEY_FILE_LEFT");
  }, 120000);

  it("passes the agent environment to the server", async () => {
    const fake = [
      "#!/bin/sh",
      'case "$1" in version) echo "rex 9.9.9" ;; esac',
      '[ "$1 $2" = "server start" ] && echo "$@" > /tmp/rex-args',
      "exit 0",
    ].join("\n");
    const { id } = await runModule(
      {
        install_rex: "false",
        setup_skill: "false",
        pairing: "[]",
        server_env: '["PATH", "CODER_*", "GIT_*", "TZ"]',
      },
      "debian:bookworm-slim",
      // A file that CODER_* would match as a glob in the working directory.
      `printf '%s\\n' '${fake.replace(/'/g, "'\\''")}' > /usr/local/bin/rex && chmod +x /usr/local/bin/rex && touch /CODER_glob`,
      "cd / && export CODER_AGENT_URL=http://x GIT_ASKPASS=/askpass CODER_AGENT_AUTH=token TZ=UTC TZDATA=no;",
    );
    const check = await execContainer(id, ["cat", "/tmp/rex-args"]);
    for (const name of [
      "PATH",
      "CODER_AGENT_URL",
      "CODER_AGENT_AUTH",
      "GIT_ASKPASS",
      "TZ",
    ]) {
      expect(check.stdout).toContain(`--env ${name}`);
    }
    expect(check.stdout).not.toContain("TZDATA");
    expect(check.stdout).not.toContain("CODER_glob");
    expect(check.stdout).not.toContain("=");
  }, 120000);

  it("runs rex server start under the prefix", async () => {
    const fake = [
      "#!/bin/sh",
      'case "$1" in version) echo "rex 9.9.9" ;; esac',
      '[ "$1 $2" = "server start" ] && echo "$@" > /tmp/rex-args',
      "exit 0",
    ].join("\n");
    const wrap = [
      "#!/bin/sh",
      'printf "%s|" "$@" > /tmp/wrap-args',
      'while [ "$1" != -- ]; do shift; done',
      "shift",
      'exec "$@"',
    ].join("\n");
    const install = (path: string, body: string) =>
      `printf '%s\\n' '${body.replace(/'/g, "'\\''")}' > ${path} && chmod +x ${path}`;
    const { id } = await runModule(
      {
        install_rex: "false",
        setup_skill: "false",
        pairing: "[]",
        server_env: "[]",
        start_command_prefix: '["/usr/local/bin/wrap", "--slice=a b", "--"]',
      },
      "debian:bookworm-slim",
      `${install("/usr/local/bin/rex", fake)} && ${install("/usr/local/bin/wrap", wrap)}`,
    );
    const check = await execContainer(id, [
      "sh",
      "-c",
      "cat /tmp/wrap-args; echo; cat /tmp/rex-args",
    ]);
    expect(check.stdout).toContain("--slice=a b|--|rex|server|start|");
    expect(check.stdout).toContain("server start");
  }, 120000);
});
