import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// The scripts run against a pretend PC Place API on localhost, so these tests
// need no network and no account.

const scripts = join(import.meta.dir, "scripts");
const token = "pcp_test-token";
const agentToken = "agent-token-123";
const name = "coder-0a1b2c3d4e5f";
const initScript = '#!/bin/sh\necho "it\'s the agent"\n';

type Pc = { name: string; state: string; size: string; image?: string };
type Call = {
  method: string;
  path: string;
  body: string;
  key: string | null;
};

let pcs: Map<string, Pc>;
let calls: Call[];
let answers: Record<string, Response[]>;
let server: ReturnType<typeof Bun.serve>;
let dir: string;

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body, null, 1), { status });

// queue makes the next calls of one kind get these answers instead.
const queue = (call: string, ...responses: Response[]) => {
  answers[call] = responses;
};

beforeEach(() => {
  pcs = new Map();
  calls = [];
  answers = {};
  dir = mkdtempSync(join(tmpdir(), "pcplace-template-"));
  server = Bun.serve({
    port: 0,
    async fetch(request) {
      const { pathname } = new URL(request.url);
      const body = await request.text();
      const key = request.headers.get("idempotency-key");
      calls.push({ method: request.method, path: pathname, body, key });
      if (request.headers.get("authorization") !== `Bearer ${token}`) {
        return json(401, { error: "unknown token" });
      }
      const [pcName, action] = pathname.split("/").slice(3);
      const queued = answers[`${request.method} ${action ?? ""}`.trim()];
      if (queued?.length) return queued.shift() as Response;
      if (request.method === "POST" && !pcName) {
        const pc = { ...JSON.parse(body), state: "creating" };
        pcs.set(pc.name, pc);
        return json(202, { name: pc.name, state: "creating" });
      }
      const pc = pcs.get(pcName);
      if (!pc) return json(404, { error: `no PC named ${pcName}` });
      if (request.method === "DELETE") {
        pcs.delete(pcName);
        return json(200, { deleted: pcName });
      }
      if (action === "resize") {
        pc.size = JSON.parse(body).size;
        pc.state = "resizing";
        return json(202, { state: "resizing" });
      }
      if (action === "start") pc.state = "starting";
      if (action === "pause") pc.state = "paused";
      if (action === "exec") {
        if (pc.state !== "running") return json(409, { error: "paused" });
        const stdout = body.includes("base64 -d")
          ? "coder-agent-started\n"
          : "";
        return json(200, { exit_code: 0, stdout, stderr: "" });
      }
      const answer = json(200, pc);
      if (["creating", "starting"].includes(pc.state)) pc.state = "running";
      if (pc.state === "resizing") pc.state = "paused";
      return answer;
    },
  });
});

afterEach(() => {
  server.stop(true);
  rmSync(dir, { recursive: true, force: true });
});

async function run(script: string, env: Record<string, string> = {}) {
  const child = Bun.spawn(["bash", join(scripts, script)], {
    env: {
      PATH: process.env.PATH ?? "",
      PCPLACE_API_URL: `http://localhost:${server.port}`,
      PCPLACE_POLL_INTERVAL: "0.01",
      PCPLACE_TOKEN: token,
      PC_NAME: name,
      PC_SIZE: "4gb",
      PC_IMAGE: "",
      CODER_INIT_SCRIPT_B64: Buffer.from(initScript).toString("base64"),
      CODER_AGENT_TOKEN: agentToken,
      ...env,
    },
    stdout: "pipe",
    stderr: "pipe",
  });
  const [stdout, stderr] = await Promise.all([
    new Response(child.stdout).text(),
    new Response(child.stderr).text(),
  ]);
  expect(stdout + stderr).not.toContain(token);
  expect(stdout + stderr).not.toContain(agentToken);
  return { code: await child.exited, stderr };
}

const done = () =>
  calls
    .filter((call) => call.method !== "GET")
    .map((call) => `${call.method} ${call.path.replace("/v1/pcs", "")}`);
const have = (state: string, size = "4gb") =>
  pcs.set(name, { name, state, size });

describe("pc_create.sh", () => {
  test("creates the PC and waits until it runs", async () => {
    expect((await run("pc_create.sh")).code).toBe(0);
    expect(pcs.get(name)).toEqual({ name, size: "4gb", state: "running" });
  });

  test("creates from an image", async () => {
    expect((await run("pc_create.sh", { PC_IMAGE: "team" })).code).toBe(0);
    expect(pcs.get(name)?.image).toBe("team");
  });

  test("uses the PC an earlier build made", async () => {
    have("running");
    expect((await run("pc_create.sh")).code).toBe(0);
    expect(done()).toEqual([]);
  });

  test("asks again with the same key when the answer is lost", async () => {
    queue("POST", json(502, {}), json(503, {}));
    expect((await run("pc_create.sh")).code).toBe(0);
    const keys = calls.filter((c) => c.method === "POST").map((c) => c.key);
    expect(keys.length).toBe(3);
    expect(new Set(keys).size).toBe(1);
  });

  test("deletes a PC that never came up", async () => {
    queue(
      "GET",
      json(404, { error: "none" }),
      json(200, { name, state: "failed" }),
    );
    const result = await run("pc_create.sh");
    expect(result.code).toBe(1);
    expect(result.stderr).toContain("could not make");
    expect(pcs.size).toBe(0);
  });

  test("says why it was refused, and deletes nothing", async () => {
    queue("POST", json(402, { error: "Add a card first" }));
    const result = await run("pc_create.sh");
    expect(result.code).toBe(1);
    expect(result.stderr).toContain("payment needed: Add a card first");
    expect(done()).toEqual(["POST "]);
  });

  test("names the setting when the token is wrong", async () => {
    const result = await run("pc_create.sh", { PCPLACE_TOKEN: "pcp_wrong" });
    expect(result.code).toBe(1);
    expect(result.stderr).toContain("pcplace_token");
  });

  test("does not read a strange answer as no PC", async () => {
    queue("GET", new Response("<html>", { status: 200 }));
    expect((await run("pc_create.sh")).code).toBe(1);
    expect(done()).toEqual([]);
  });
});

describe("agent_start.sh", () => {
  test("starts a paused PC and the agent on it", async () => {
    have("paused");
    expect((await run("agent_start.sh")).code).toBe(0);
    expect(done()).toEqual([`POST /${name}/start`, `POST /${name}/exec`]);
  });

  test("sends a whole script, with the token only in the input", async () => {
    have("running");
    expect((await run("agent_start.sh")).code).toBe(0);
    const body = JSON.parse(calls.at(-1)?.body ?? "{}");
    expect(body.command).toBe("base64 -d | sudo bash");
    const script = Buffer.from(body.stdin, "base64").toString();
    expect(script).toContain(`'CODER_AGENT_TOKEN=%s\\n' '${agentToken}'`);
    expect(script).toContain(Buffer.from(initScript).toString("base64"));
    expect(script).not.toContain("PCPLACE");
    const file = join(dir, "remote.sh");
    writeFileSync(file, script);
    expect(Bun.spawnSync(["bash", "-n", file]).exitCode).toBe(0);
    expect(readFileSync(file, "utf8")).toContain("KillMode=process");
  });

  test("changes the size first", async () => {
    have("paused", "2gb");
    expect((await run("agent_start.sh")).code).toBe(0);
    expect(done()).toEqual([
      `POST /${name}/resize`,
      `POST /${name}/start`,
      `POST /${name}/exec`,
    ]);
    expect(pcs.get(name)).toMatchObject({ size: "4gb", state: "running" });
  });

  test("says why a size was refused, and pauses the PC", async () => {
    have("running", "2gb");
    queue("POST resize", json(402, { error: "Add a card first" }));
    const result = await run("agent_start.sh");
    expect(result.code).toBe(1);
    expect(result.stderr).toContain("Add a card first");
    expect(pcs.get(name)).toMatchObject({ size: "2gb", state: "paused" });
  });

  test("pauses the PC again when the agent does not start", async () => {
    have("running");
    queue("POST exec", json(200, { exit_code: 1, stdout: "", stderr: "no" }));
    const result = await run("agent_start.sh");
    expect(result.code).toBe(1);
    expect(result.stderr).toContain("could not start the Coder agent");
    expect(pcs.get(name)?.state).toBe("paused");
  });

  test("says so when the PC is gone", async () => {
    const result = await run("agent_start.sh");
    expect(result.code).toBe(1);
    expect(result.stderr).toContain("there is no PC named");
    expect(done()).toEqual([]);
  });
});

describe("agent_stop.sh", () => {
  test("stops the agent, then pauses the PC", async () => {
    have("running");
    expect((await run("agent_stop.sh")).code).toBe(0);
    expect(done()).toEqual([`POST /${name}/exec`, `POST /${name}/pause`]);
    expect(pcs.get(name)?.state).toBe("paused");
  });

  test("pauses even when the agent cannot be stopped", async () => {
    have("running");
    queue("POST exec", json(500, { error: "busy" }));
    expect((await run("agent_stop.sh")).code).toBe(0);
    expect(pcs.get(name)?.state).toBe("paused");
  });

  test("fails when the PC cannot be paused", async () => {
    have("running");
    queue("POST pause", json(500, { error: "busy" }));
    expect((await run("agent_stop.sh")).code).toBe(1);
  });

  test("has nothing to do for a paused or missing PC", async () => {
    expect((await run("agent_stop.sh")).code).toBe(0);
    have("paused");
    expect((await run("agent_stop.sh")).code).toBe(0);
    expect(done()).toEqual([]);
  });
});

describe("pc_destroy.sh", () => {
  test("deletes this workspace's PC and no other", async () => {
    have("paused");
    pcs.set("mine", { name: "mine", state: "running", size: "4gb" });
    expect((await run("pc_destroy.sh")).code).toBe(0);
    expect([...pcs.keys()]).toEqual(["mine"]);
  });

  test("is fine when it is gone already", async () => {
    expect((await run("pc_destroy.sh")).code).toBe(0);
  });

  test("fails when the API refuses", async () => {
    have("paused");
    queue("DELETE", json(403, { error: "no" }));
    expect((await run("pc_destroy.sh")).code).toBe(1);
  });
});
