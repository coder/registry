import { describe, expect, it } from "bun:test";
import {
  executeScriptInContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
} from "~test";

describe("automatio", async () => {
  await runTerraformInit(import.meta.dir);

  testRequiredVariables(import.meta.dir, { agent_id: "foo" });

  it("installs the released binary after checking it", async () => {
    const state = await runTerraformApply(import.meta.dir, { agent_id: "foo" });
    const output = await executeScriptInContainer(
      state,
      "codercom/enterprise-base:ubuntu",
      "bash",
      undefined,
    );
    expect(output.exitCode).toBe(0);
    expect(output.stdout.join("\n")).toContain("1.1.0");
  }, 120000);
});
