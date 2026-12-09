import { beforeEach, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdtempSync,
  readFileSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// The scripts run against a fake boxd CLI and a fake curl, so these tests
// need no network and no boxd account. The fake prints JSON in the same shape
// as the real CLI; tests/fixtures holds output captured from the real CLI.

const scripts = join(import.meta.dir, "scripts");
const fixtures = join(import.meta.dir, "tests", "fixtures");
const workspaceId = "0a1b2c3d-4e5f-4000-8000-000000000001";
const otherWorkspace = "99999999-0000-4000-8000-000000000000";
const apiKey = "test-api-key";
const agentToken = "agent-token-123";

// Fake boxd CLI. Machines live in $FAKE/machines as "name|id|labels" lines.
// Every call is logged to $FAKE/calls (argv joined by spaces), the agent
// setup script to $FAKE/stdin, and whether BOXD_API_KEY was visible to
// $FAKE/saw_key. Env switches make single calls fail.
const fakeBoxd = `#!/usr/bin/env bash
set -eu
echo "$*" >> "$FAKE/calls"
[ -n "\${BOXD_API_KEY:-}" ] && echo yes >> "$FAKE/saw_key"
[ -n "\${BOXD_TOKEN:-}" ] || { echo "no token" >&2; exit 9; }
args=("$@")
[ "\${args[0]}" = "--region" ] && args=("\${args[@]:2}")
label_of() { echo "$1" | tr ',' '\\n' | sed -n 's/^coder-workspace-id=//p'; }
case "\${args[0]} \${args[1]}" in
  "machine list")
    [ "\${FIXTURES:-}" = 1 ] && { cat "$FIXTURE_DIR/machine-list.json"; exit 0; }
    [ "\${EMPTY_FIXTURE:-}" = 1 ] && { cat "$FIXTURE_DIR/machine-list-empty.json"; exit 0; }
    [ "\${GARBAGE_LIST:-}" = 1 ] && { echo '[{"name":"coder-x"}]'; exit 0; }
    want="\${args[3]#coder-workspace-id=}"
    first=1
    echo "["
    while IFS='|' read -r name id labels; do
      [ "$(label_of "$labels")" = "$want" ] || continue
      [ "$first" = 1 ] || echo "  },"
      first=0
      printf '  {\\n    "name": "%s",\\n    "status": "running",\\n    "labels": {\\n      "name": "nested",\\n      "coder-workspace-id": "%s"\\n    },\\n    "vcpu": 2\\n' "$name" "$want"
    done < "$FAKE/machines"
    [ "$first" = 1 ] || echo "  }"
    echo "]";;
  "machine get")
    [ "\${FIXTURES:-}" = 1 ] && { cat "$FIXTURE_DIR/machine-get.json"; exit 0; }
    line=$(grep "^\${args[2]}|" "$FAKE/machines") || { echo "error: no machine \\"\${args[2]}\\" in nyc" >&2; exit 1; }
    ws=$(label_of "$(echo "$line" | cut -d'|' -f3)")
    [ "\${WRONG_LABEL:-}" = 1 ] && ws="$OTHER_WS"
    printf '{\\n  "name": "%s",\\n  "network": {\\n    "id": "nested-id"\\n  },\\n  "id": "%s",\\n  "labels": {\\n    "coder-workspace-id": "%s"\\n  },\\n  "vcpu": 2\\n}\\n' "\${args[2]}" "$(echo "$line" | cut -d'|' -f2)" "$ws";;
  "machine new")
    labels=$(printf '%s\\n' "\${args[@]}" | grep -A1 -- '^--label$' | grep -v -- '^--label$' | grep -v -- '^--$' | paste -sd, -)
    [ "\${FAIL_NEW:-}" = 1 ] && { echo "error: quota" >&2; exit 1; }
    echo "\${args[2]}|id-\${args[2]}|$labels" >> "$FAKE/machines"
    [ "\${FAIL_NEW_AFTER_CREATE:-}" = 1 ] && { echo "error: timed out" >&2; exit 124; }
    printf '{\\n  "boot": "7ms",\\n  "id": "id-%s",\\n  "name": "%s"\\n}\\n' "\${args[2]}" "\${args[2]}";;
  "machine exec")
    last="\${args[\${#args[@]}-1]}"
    if [ "$last" = "true" ]; then exit 0; fi
    if [ "$last" = "-s" ]; then
      cat > "$FAKE/stdin"
      bash -n "$FAKE/stdin" || { echo "syntax error" >&2; exit 2; }
      [ "\${NO_MARKER:-}" = 1 ] && exit 0
      grep -q 'echo coder-agent-started' "$FAKE/stdin" && echo coder-agent-started
      exit 0
    fi
    [ "\${FAIL_EXEC:-}" = 1 ] && exit 1
    exit 0;;
  "machine hibernate")
    [ "\${FAIL_HIBERNATE:-}" = 1 ] && { echo "error: busy" >&2; exit 1; }
    echo '{"status":"hibernating"}';;
  "machine wake"|"machine remove")
    echo '{"status":"ok"}';;
  *) echo "unexpected: $*" >&2; exit 2;;
esac
`;

// Fake curl: answers the token exchange and records how it was called.
const fakeCurl = `#!/usr/bin/env bash
echo "$*" >> "$FAKE/curl_args"
cat >> "$FAKE/curl_stdin"
if [ "\${AUTH_CODE:-200}" = 200 ]; then
  printf '{"token":"jwt-abc"}\\n200'
else
  printf '{"error":"invalid API key"}\\n%s' "$AUTH_CODE"
fi
`;

let fake: string;

function write(path: string, body: string) {
  writeFileSync(path, body);
  chmodSync(path, 0o755);
}

beforeEach(() => {
  fake = mkdtempSync(join(tmpdir(), "boxd-template-test-"));
  writeFileSync(join(fake, "machines"), "");
  write(join(fake, "boxd"), fakeBoxd);
  write(join(fake, "curl"), fakeCurl);
});

function run(script: string, env: Record<string, string> = {}) {
  const result = spawnSync("bash", [join(scripts, script)], {
    encoding: "utf8",
    env: {
      PATH: `${fake}:${process.env.PATH}`,
      HOME: fake,
      XDG_CACHE_HOME: join(fake, "cache"),
      FAKE: fake,
      FIXTURE_DIR: fixtures,
      OTHER_WS: otherWorkspace,
      BOXD_CLI: join(fake, "boxd"),
      BOXD_API_KEY: apiKey,
      BOXD_REGION: "nyc",
      WORKSPACE_ID: workspaceId,
      ...env,
    },
  });
  return { ...result, calls: read("calls").split("\n").filter(Boolean) };
}

function read(name: string) {
  const path = join(fake, name);
  return existsSync(path) ? readFileSync(path, "utf8") : "";
}

function addMachine(name: string, wsId = workspaceId) {
  writeFileSync(
    join(fake, "machines"),
    `${read("machines")}${name}|id-${name}|coder-workspace-id=${wsId}\n`,
  );
}

const machineCount = () => read("machines").split("\n").filter(Boolean).length;

const createEnv = {
  NEW_MACHINE_NAME: "coder-0a1b2c3d4e5f",
  VCPU: "2",
  MEMORY: "8G",
  ISOLATED: "true",
  AUTO_HIBERNATE: "3600",
  LABELS: `coder-owner=tester,coder-workspace-id=${workspaceId}`,
};

describe("machine_create.sh", () => {
  test("creates an isolated machine with the workspace label and the idle settings", () => {
    const r = run("machine_create.sh", createEnv);
    expect(r.status).toBe(0);
    expect(r.calls.find((c) => c.includes("machine new"))).toBe(
      `--region nyc machine new coder-0a1b2c3d4e5f --json --vcpu 2 --memory 8G --auto-suspend-timeout 0 --auto-hibernate-timeout 3600 --idle-ignore-outbound=off --isolated --label coder-owner=tester --label coder-workspace-id=${workspaceId}`,
    );
    expect(r.stderr).toContain(
      "created machine coder-0a1b2c3d4e5f (id-coder-0a1b2c3d4e5f)",
    );
  });

  test("leaves isolation off when asked", () => {
    const r = run("machine_create.sh", { ...createEnv, ISOLATED: "false" });
    expect(r.status).toBe(0);
    expect(r.calls.find((c) => c.includes("machine new"))).not.toContain(
      "--isolated",
    );
  });

  test("adopts the workspace's machine on a retried build", () => {
    addMachine("coder-old-name");
    const r = run("machine_create.sh", createEnv);
    expect(r.status).toBe(0);
    expect(r.calls.some((c) => c.includes("machine new"))).toBe(false);
    expect(r.stderr).toContain(
      "coder-old-name (id-coder-old-name) already exists",
    );
  });

  test("ignores machines of other workspaces", () => {
    addMachine("coder-other", otherWorkspace);
    const r = run("machine_create.sh", createEnv);
    expect(r.status).toBe(0);
    expect(r.calls.some((c) => c.includes("machine new"))).toBe(true);
  });

  test("refuses to pick when two machines carry the label", () => {
    addMachine("coder-a");
    addMachine("coder-b");
    const r = run("machine_create.sh", createEnv);
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("2 machines carry");
  });

  test("adopts a machine whose create call failed after making it", () => {
    const r = run("machine_create.sh", {
      ...createEnv,
      FAIL_NEW_AFTER_CREATE: "1",
      BOXD_POLL_INTERVAL: "0",
    });
    expect(r.status).toBe(0);
    expect(r.stderr).toContain("exists, using it");
    expect(machineCount()).toBe(1);
  });

  test("fails the build when no machine was made", () => {
    const r = run("machine_create.sh", {
      ...createEnv,
      FAIL_NEW: "1",
      BOXD_POLL_INTERVAL: "0",
    });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("could not create machine coder-0a1b2c3d4e5f");
    expect(machineCount()).toBe(0);
  });
});

describe("auth", () => {
  test("sends the API key on stdin, never in arguments, and hides it from the CLI", () => {
    const r = run("machine_create.sh", createEnv);
    expect(r.status).toBe(0);
    expect(read("curl_stdin")).toContain(apiKey);
    expect(read("curl_args")).not.toContain(apiKey);
    expect(read("calls")).not.toContain(apiKey);
    expect(read("saw_key")).toBe("");
  });

  test("a refused key fails with a clear message and creates nothing", () => {
    const r = run("machine_create.sh", { ...createEnv, AUTH_CODE: "401" });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("the boxd API key was refused (HTTP 401)");
    expect(r.calls).toEqual([]);
  });

  test("an empty key fails before any call", () => {
    const r = run("machine_create.sh", { ...createEnv, BOXD_API_KEY: "" });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("boxd_api_key is empty");
    expect(read("curl_args")).toBe("");
  });

  test("a missing boxd_cli_path fails clearly", () => {
    const r = run("machine_create.sh", {
      ...createEnv,
      BOXD_CLI: join(fake, "nope"),
    });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("is not an executable file");
  });
});

describe("machine lookup", () => {
  test("reads the output the real CLI prints", () => {
    const r = run("machine_destroy.sh", { FIXTURES: "1" });
    expect(r.status).toBe(0);
    expect(r.calls).toContain(
      "--region nyc machine remove 11111111-2222-4333-8444-555555555555 --confirm --json",
    );
  });

  test("reads the real CLI's empty list as no machine", () => {
    const r = run("machine_destroy.sh", { EMPTY_FIXTURE: "1" });
    expect(r.status).toBe(0);
    expect(r.stderr).toContain("nothing to delete");
  });

  test("takes the top-level id, not a nested one", () => {
    addMachine("coder-ws");
    const r = run("machine_destroy.sh");
    expect(r.status).toBe(0);
    expect(r.calls.join("\n")).not.toContain("nested-id");
  });

  test("stops on a machine list it cannot read instead of reporting no machine", () => {
    const r = run("machine_destroy.sh", { GARBAGE_LIST: "1" });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("could not read the machine list");
    expect(r.calls.some((c) => c.includes("remove"))).toBe(false);
  });

  test("never touches a machine whose details lack the workspace label", () => {
    addMachine("coder-ws");
    const r = run("machine_destroy.sh", { WRONG_LABEL: "1" });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("not touching it");
    expect(r.calls.some((c) => c.includes("remove"))).toBe(false);
  });
});

describe("agent_start.sh", () => {
  const env = {
    CODER_INIT_SCRIPT_B64: Buffer.from("echo init").toString("base64"),
    CODER_AGENT_TOKEN: agentToken,
  };

  test("wakes the machine by id and passes the agent token on stdin only", () => {
    addMachine("coder-ws");
    const r = run("agent_start.sh", env);
    expect(r.status).toBe(0);
    expect(r.calls).toContain("--region nyc machine wake id-coder-ws --json");
    expect(r.calls).toContain(
      "--region nyc machine exec id-coder-ws --timeout 10 -- true",
    );
    expect(r.calls).toContain(
      "--region nyc machine exec id-coder-ws -- sudo bash -s",
    );
    expect(r.calls.some((c) => c.includes("hibernate"))).toBe(false);
    expect(read("calls")).not.toContain(agentToken);
    const stdin = read("stdin");
    expect(stdin).toContain(`'${agentToken}' > /etc/coder-agent.env`);
    expect(stdin).toContain("User=boxd");
    expect(stdin).toContain("systemctl restart coder-agent");
    expect(stdin.trimEnd().endsWith("main")).toBe(true);
  });

  test("hibernates the machine again when the setup does not finish", () => {
    addMachine("coder-ws");
    const r = run("agent_start.sh", { ...env, NO_MARKER: "1" });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("did not finish");
    expect(r.calls).toContain(
      "--region nyc machine hibernate id-coder-ws --json",
    );
  });

  test("fails when the workspace has no machine", () => {
    const r = run("agent_start.sh", env);
    expect(r.status).toBe(1);
    expect(r.stderr).toContain(`no machine for workspace ${workspaceId}`);
  });
});

describe("agent_stop.sh", () => {
  test("stops the agent, then hibernates the machine by id", () => {
    addMachine("coder-ws");
    const r = run("agent_stop.sh");
    expect(r.status).toBe(0);
    const stop = r.calls.indexOf(
      "--region nyc machine exec id-coder-ws --timeout 30 -- sudo systemctl stop coder-agent",
    );
    const hibernate = r.calls.indexOf(
      "--region nyc machine hibernate id-coder-ws --json",
    );
    expect(stop).toBeGreaterThan(-1);
    expect(hibernate).toBeGreaterThan(stop);
  });

  test("still hibernates when stopping the agent fails", () => {
    addMachine("coder-ws");
    const r = run("agent_stop.sh", { FAIL_EXEC: "1" });
    expect(r.status).toBe(0);
    expect(r.stderr).toContain("hibernating anyway");
    expect(r.calls).toContain(
      "--region nyc machine hibernate id-coder-ws --json",
    );
  });

  test("fails the build when the hibernate fails", () => {
    addMachine("coder-ws");
    const r = run("agent_stop.sh", { FAIL_HIBERNATE: "1" });
    expect(r.status).toBe(1);
    expect(r.stderr).toContain("could not hibernate");
  });

  test("succeeds when the machine is already gone", () => {
    const r = run("agent_stop.sh");
    expect(r.status).toBe(0);
    expect(r.calls.some((c) => c.includes("hibernate"))).toBe(false);
  });
});

describe("machine_destroy.sh", () => {
  test("deletes only the workspace's machine, by id", () => {
    addMachine("coder-other", otherWorkspace);
    addMachine("coder-ws");
    const r = run("machine_destroy.sh");
    expect(r.status).toBe(0);
    const removes = r.calls.filter((c) => c.includes("machine remove"));
    expect(removes).toEqual([
      "--region nyc machine remove id-coder-ws --confirm --json",
    ]);
  });

  test("succeeds when there is nothing to delete", () => {
    addMachine("coder-other", otherWorkspace);
    const r = run("machine_destroy.sh");
    expect(r.status).toBe(0);
    expect(r.calls.some((c) => c.includes("machine remove"))).toBe(false);
  });
});
