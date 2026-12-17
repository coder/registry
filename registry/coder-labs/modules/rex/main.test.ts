import { describe, expect, it } from "bun:test";
import {
  executeScriptInContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
} from "~test";

describe("rex", async () => {
  await runTerraformInit(import.meta.dir);

  testRequiredVariables(import.meta.dir, {
    agent_id: "foo",
  });

  it("installs the pinned release and starts the server on glibc", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      skill_agents: '["claude"]',
    });
    const output = await executeScriptInContainer(
      state,
      "debian:bookworm-slim",
      "bash",
      "apt-get update -qq && apt-get install -y -qq curl ca-certificates > /dev/null",
    );
    const stdout = output.stdout.join("\n");
    expect(output.exitCode).toBe(0);
    expect(stdout).toContain("Checksum verified.");
    expect(stdout).toContain("rex 1.0.2-preview.3");
    expect(stdout).toContain("Rex server is running.");
  }, 120000);

  it("installs the musl build on Alpine", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      setup_skill: "false",
    });
    const output = await executeScriptInContainer(
      state,
      "bash:5",
      "bash",
      "apk add -q curl",
    );
    const stdout = output.stdout.join("\n");
    expect(output.exitCode).toBe(0);
    expect(stdout).toContain("(amd64-musl)");
    expect(stdout).toContain("rex 1.0.2-preview.3");
  }, 120000);

  it("takes back saved sessions when the machine ID changes", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      setup_skill: "false",
    });
    // A saved session from an earlier container with another machine ID.
    const before = [
      "apt-get update -qq && apt-get install -y -qq curl ca-certificates > /dev/null",
      "mkdir -p /root/.local/state/rex",
      "echo 00000000000000000000000000000000 > /root/.local/state/rex/machine-owner",
    ].join(" && ");
    const output = await executeScriptInContainer(
      state,
      "debian:bookworm-slim",
      "bash",
      before,
    );
    expect(output.exitCode).toBe(0);
    expect(output.stdout.join("\n")).toContain("Rex server is running.");
  }, 120000);
});
