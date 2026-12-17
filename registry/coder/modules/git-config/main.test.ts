import { describe, expect, it } from "bun:test";
import { spawn } from "bun";
import { createHash } from "node:crypto";
import { existsSync } from "node:fs";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  findResourceInstance,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
} from "~test";

const parameterEnv = (name: string) =>
  `CODER_PARAMETER_${createHash("sha256").update(name).digest("hex")}`;

describe("git-config", async () => {
  await runTerraformInit(import.meta.dir);

  testRequiredVariables(import.meta.dir, {
    agent_id: "foo",
  });

  it("can run apply allow_username_change and allow_email_change disabled", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      allow_username_change: "false",
      allow_email_change: "false",
    });

    const resources = state.resources;
    expect(resources).toHaveLength(7);
    expect(resources).toMatchObject([
      { type: "coder_workspace", name: "me" },
      { type: "coder_workspace_owner", name: "me" },
      { type: "coder_env", name: "git_author_email" },
      { type: "coder_env", name: "git_author_name" },
      { type: "coder_env", name: "git_commmiter_email" },
      { type: "coder_env", name: "git_commmiter_name" },
      { type: "coder_script", name: "git_user_config" },
    ]);
  });

  it("can run apply allow_email_change enabled", async () => {
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      allow_email_change: "true",
    });

    const resources = state.resources;
    expect(resources).toHaveLength(9);
    expect(resources).toMatchObject([
      { type: "coder_parameter", name: "user_email" },
      { type: "coder_parameter", name: "username" },
      { type: "coder_workspace", name: "me" },
      { type: "coder_workspace_owner", name: "me" },
      { type: "coder_env", name: "git_author_email" },
      { type: "coder_env", name: "git_author_name" },
      { type: "coder_env", name: "git_commmiter_email" },
      { type: "coder_env", name: "git_commmiter_name" },
      { type: "coder_script", name: "git_user_config" },
    ]);
  });

  it("can run apply allow_email_change enabled", async () => {
    const state = await runTerraformApply(
      import.meta.dir,
      {
        agent_id: "foo",
        allow_username_change: "false",
        allow_email_change: "false",
      },
      { CODER_WORKSPACE_OWNER_EMAIL: "foo@email.com" },
    );

    const resources = state.resources;
    expect(resources).toHaveLength(7);
    expect(resources).toMatchObject([
      { type: "coder_workspace", name: "me" },
      { type: "coder_workspace_owner", name: "me" },
      { type: "coder_env", name: "git_author_email" },
      { type: "coder_env", name: "git_author_name" },
      { type: "coder_env", name: "git_commmiter_email" },
      { type: "coder_env", name: "git_commmiter_name" },
      { type: "coder_script", name: "git_user_config" },
    ]);
  });

  it("set custom order for coder_parameter for both fields", async () => {
    const order = 20;
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      allow_username_change: "true",
      allow_email_change: "true",
      coder_parameter_order: order.toString(),
    });
    const resources = state.resources;
    expect(resources).toHaveLength(9);
    expect(resources).toMatchObject([
      { type: "coder_parameter", name: "user_email" },
      { type: "coder_parameter", name: "username" },
      { type: "coder_workspace", name: "me" },
      { type: "coder_workspace_owner", name: "me" },
      { type: "coder_env", name: "git_author_email" },
      { type: "coder_env", name: "git_author_name" },
      { type: "coder_env", name: "git_commmiter_email" },
      { type: "coder_env", name: "git_commmiter_name" },
      { type: "coder_script", name: "git_user_config" },
    ]);
    // user_email order is the same as the order
    expect(resources[0].instances[0].attributes.order).toBe(order);
    // username order is incremented by 1
    // @ts-ignore: Object is possibly 'null'.
    expect(resources[1].instances[0]?.attributes.order).toBe(order + 1);
  });

  it("set custom order for coder_parameter for just username", async () => {
    const order = 30;
    const state = await runTerraformApply(import.meta.dir, {
      agent_id: "foo",
      allow_email_change: "false",
      allow_username_change: "true",
      coder_parameter_order: order.toString(),
    });
    const resources = state.resources;
    expect(resources).toHaveLength(8);
    expect(resources).toMatchObject([
      { type: "coder_parameter", name: "username" },
      { type: "coder_workspace", name: "me" },
      { type: "coder_workspace_owner", name: "me" },
      { type: "coder_env", name: "git_author_email" },
      { type: "coder_env", name: "git_author_name" },
      { type: "coder_env", name: "git_commmiter_email" },
      { type: "coder_env", name: "git_commmiter_name" },
      { type: "coder_script", name: "git_user_config" },
    ]);
    // user_email was not created
    // username order is incremented by 1
    expect(resources[0].instances[0].attributes.order).toBe(order + 1);
  });

  describe("treats user-controlled values as plain text", async () => {
    const dir = await mkdtemp(join(tmpdir(), "git-config-"));
    const marker = join(dir, "pwned");
    const stubDir = join(dir, "bin");
    await mkdir(stubDir);
    await writeFile(
      join(stubDir, "git"),
      `#!/usr/bin/env bash\nprintf '%s\\0' "$4" >> "${dir}/$3"\n`,
      { mode: 0o755 },
    );

    const values = [
      "Conan O'Brien",
      `$(touch ${marker})`,
      `\`touch ${marker}\``,
      `a"; touch ${marker}; echo "`,
      `a'; touch ${marker}; echo '`,
      `a\ntouch ${marker}`,
    ];

    const runScript = async (script: string) => {
      await rm(join(dir, "user.name"), { force: true });
      await rm(join(dir, "user.email"), { force: true });
      await rm(marker, { force: true });
      const proc = spawn(["bash", "-c", script], {
        env: { ...process.env, PATH: `${stubDir}:${process.env.PATH}` },
      });
      expect(await proc.exited).toBe(0);
      expect(existsSync(marker)).toBe(false);
      const read = async (key: string) =>
        (await readFile(join(dir, key), "utf8")).replace(/\0$/, "");
      return { name: await read("user.name"), email: await read("user.email") };
    };

    for (const value of values) {
      it(`username parameter ${JSON.stringify(value)}`, async () => {
        const state = await runTerraformApply(
          import.meta.dir,
          { agent_id: "foo" },
          {
            CODER_WORKSPACE_OWNER_EMAIL: "foo@email.com",
            [parameterEnv("username")]: value,
          },
        );
        const { script } = findResourceInstance(state, "coder_script");
        expect(await runScript(script)).toEqual({
          name: value,
          email: "foo@email.com",
        });
      });

      it(`owner full name ${JSON.stringify(value)}`, async () => {
        const state = await runTerraformApply(
          import.meta.dir,
          { agent_id: "foo", allow_username_change: "false" },
          {
            CODER_WORKSPACE_OWNER_EMAIL: "foo@email.com",
            CODER_WORKSPACE_OWNER_NAME: value,
          },
        );
        const { script } = findResourceInstance(state, "coder_script");
        expect((await runScript(script)).name).toBe(value);
      });

      it(`user_email parameter ${JSON.stringify(value)}`, async () => {
        const state = await runTerraformApply(
          import.meta.dir,
          { agent_id: "foo", allow_email_change: "true" },
          {
            CODER_WORKSPACE_OWNER_EMAIL: "foo@email.com",
            [parameterEnv("user_email")]: value,
          },
        );
        const { script } = findResourceInstance(state, "coder_script");
        expect((await runScript(script)).email).toBe(value);
      });
    }
  });
});
