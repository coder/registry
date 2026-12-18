import { expect, test } from "bun:test";
import {
  execContainer,
  removeContainer,
  runContainer,
  runTerraformInit,
  terraformBinary,
  writeFileContainer,
} from "../../../../test/test";

test("installs as the workspace user and reuses the CLI offline", async () => {
  await runTerraformInit(import.meta.dir);
  const render = Bun.spawn(
    [terraformBinary(), "console", "-var", "agent_id=test-agent"],
    { cwd: import.meta.dir, stdin: new Blob(["base64encode(local.install_script)\n"]), stdout: "pipe" },
  );
  const encoded = await new Response(render.stdout).text();
  expect(await render.exited).toBe(0);
  const script = Buffer.from(JSON.parse(encoded), "base64").toString("utf8");
  const id = await runContainer("node:24-bookworm-slim");
  const run = (command: string) =>
    execContainer(id, ["bash", "-ec", command], ["--user", "node", "-e", "HOME=/home/node"]);

  try {
    await writeFileContainer(id, "/home/node/install.sh", script, { user: "node" });
    const install = await run("bash /home/node/install.sh");
    expect(install.exitCode, install.stderr).toBe(0);
    const reuse = await run("npm_config_registry=http://127.0.0.1:9 bash /home/node/install.sh");
    expect(reuse.exitCode, reuse.stderr).toBe(0);
    expect(reuse.stdout).toContain("already available");

    const audit = await run(`
      mkdir -p "$HOME/.claude/debug"
      echo sample > "$HOME/.claude/debug/session.txt"
      "$HOME/.coder-modules/vincentkoc/agentrinse/bin/agentrinse" audit --no-state --providers claude --json
      test ! -e "$HOME/.local/state/agentrinse"
    `);
    expect(audit.exitCode, audit.stderr).toBe(0);
    const report = JSON.parse(audit.stdout);
    expect(report.status).toBe("ok");
    expect(report.data.findings.some((f: { resource: { adapter: string } }) => f.resource.adapter === "claude")).toBe(true);
  } finally {
    await removeContainer(id);
  }
}, 180_000);
