import { afterAll, beforeAll, describe, expect, it } from "bun:test";
import {
  lstat,
  mkdir,
  mkdtemp,
  readFile,
  readdir,
  readlink,
  rm,
  symlink,
  writeFile,
} from "node:fs/promises";
import { existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { runTerraformApply, runTerraformInit } from "~test";

let root: string;
let libraryPath: string;
let base: string;
let server: ReturnType<typeof Bun.serve>;
const hits: Record<string, number> = {};

const nodeArch = process.arch === "arm64" ? "arm64" : "x64";
const nodeName = `node-v1.0.0-linux-${nodeArch}`;

const which = (name: string) => {
  const path = Bun.which(name);
  if (!path) throw new Error(`${name} is required to run these tests`);
  return path;
};

// Every function must behave the same in POSIX sh (dash on Ubuntu), bash,
// bash with the strict mode most module scripts enable, and BusyBox sh (Alpine)
// when it is installed.
const busybox = Bun.which("busybox");
const SHELLS: [string, string[]][] = [
  ["sh", [which("sh")]],
  ["bash", [which("bash")]],
  ["bash -euo pipefail", [which("bash"), "-euo", "pipefail"]],
  ...(busybox ? [["busybox sh", [busybox, "sh"]] as [string, string[]]] : []),
];

interface Result {
  exitCode: number;
  stdout: string;
  stderr: string;
}

const run = async (
  shell: string[],
  body: string,
  env: Record<string, string> = {},
): Promise<Result> => {
  const proc = Bun.spawn([...shell, "-c", `. "${libraryPath}"\n${body}`], {
    env: { ...process.env, BASE: base, ...env },
    stdout: "pipe",
    stderr: "pipe",
  });
  const [stdout, stderr, exitCode] = await Promise.all([
    new Response(proc.stdout).text(),
    new Response(proc.stderr).text(),
    proc.exited,
  ]);
  return { exitCode, stdout, stderr };
};

// Appends the exit status of cmd as "rc=<n>" so failures can be asserted
// without tripping `set -e`.
const rc = (cmd: string) => `${cmd} && echo rc=0 || echo "rc=$?"`;

const tempDir = (prefix: string) => mkdtemp(join(root, `${prefix}-`));

// Creates a directory of executable stubs (`#!/bin/sh` bodies) plus symlinks
// to real binaries, for use as or in front of PATH.
const stubDir = async (
  stubs: Record<string, string>,
  links: string[] = [],
): Promise<string> => {
  const dir = await tempDir("bin");
  for (const [name, body] of Object.entries(stubs)) {
    await writeFile(join(dir, name), `#!/bin/sh\n${body}\n`, { mode: 0o755 });
  }
  for (const name of links) {
    await symlink(which(name), join(dir, name));
  }
  return dir;
};

const UNAME_STUB = `case "$1" in
  -m) echo "$UNAME_M" ;;
  -s) echo "$UNAME_S" ;;
esac`;

// Fails with $2 and status $3 for the first $1 calls, then prints "ok". Each
// call appends a line to $COUNTER.
const FLAKY = `echo attempt >> "$COUNTER"
if [ "$(wc -l < "$COUNTER")" -le "$1" ]; then
  echo "$2" >&2
  exit "$3"
fi
echo ok`;

const countLines = async (path: string) =>
  existsSync(path)
    ? (await readFile(path, "utf8")).split("\n").filter(Boolean).length
    : 0;

beforeAll(async () => {
  await runTerraformInit(import.meta.dir);
  const state = await runTerraformApply(import.meta.dir, {});
  root = await mkdtemp(join(tmpdir(), "shell-utils-"));
  libraryPath = join(root, "library.sh");
  await writeFile(libraryPath, String(state.outputs.library.value));

  const build = join(root, "node-build");
  await mkdir(join(build, nodeName, "bin"), { recursive: true });
  await writeFile(
    join(build, nodeName, "bin", "node"),
    "#!/bin/sh\necho v1.0.0\n",
    { mode: 0o755 },
  );
  const tarball = join(root, "node.tar.gz");
  const tar = Bun.spawnSync(["tar", "-czf", tarball, "-C", build, nodeName]);
  if (tar.exitCode !== 0) throw new Error(tar.stderr.toString());
  const tarBytes = await readFile(tarball);
  const sha = new Bun.CryptoHasher("sha256").update(tarBytes).digest("hex");

  const routes: Record<string, (hit: number) => Response> = {
    "/hello": () => new Response("hello\n"),
    "/installer.sh": () =>
      new Response(
        '#!/bin/sh\necho "installed args=$* version=${VERSION:-unset}"\n',
      ),
    "/broken.sh": () => new Response("if then (\n"),
    "/gh/repos/o/r/releases/latest": () =>
      new Response(
        '{\n  "url": "https://example.com",\n  "tag_name": "v1.2.3",\n  "name": "Release 1.2.3"\n}\n',
      ),
    [`/node/v1.0.0/${nodeName}.tar.gz`]: () => new Response(tarBytes),
    "/node/v1.0.0/SHASUMS256.txt": () =>
      new Response(`${sha}  ${nodeName}.tar.gz\n`),
    [`/badnode/v1.0.0/${nodeName}.tar.gz`]: () => new Response(tarBytes),
    "/badnode/v1.0.0/SHASUMS256.txt": () =>
      new Response(`${"0".repeat(64)}  ${nodeName}.tar.gz\n`),
  };

  server = Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    fetch(req) {
      const { pathname } = new URL(req.url);
      const hit = (hits[pathname] = (hits[pathname] ?? 0) + 1);
      if (pathname.startsWith("/ready/")) {
        return new Response("", { status: hit >= 3 ? 200 : 503 });
      }
      const route = routes[pathname];
      return route ? route(hit) : new Response("not found\n", { status: 404 });
    },
  });
  base = `http://127.0.0.1:${server.port}`;
});

afterAll(async () => {
  server?.stop(true);
  await rm(root, { recursive: true, force: true });
});

describe.each(SHELLS)("shell-utils (%s)", (_name, shell) => {
  describe("core", () => {
    it("command_exists", async () => {
      const r = await run(
        shell,
        `command_exists sh && echo yes; ${rc("command_exists definitely-not-a-command")}`,
      );
      expect(r.stdout).toBe("yes\nrc=1\n");
    });

    it("log helpers write to the expected streams", async () => {
      const r = await run(
        shell,
        "log_info hello world; log_warn careful; log_error broken",
      );
      expect(r.stdout).toBe("hello world\n");
      expect(r.stderr).toBe("WARNING: careful\nERROR: broken\n");
    });

    it("die exits the script", async () => {
      const r = await run(shell, "die boom; echo after");
      expect(r.exitCode).toBe(1);
      expect(r.stdout).toBe("");
      expect(r.stderr).toBe("ERROR: boom\n");
    });

    it("as_root runs directly as root", async () => {
      const bin = await stubDir({ id: "echo 0" });
      const r = await run(shell, "as_root echo hi", { PATH: bin });
      expect(r.stdout).toBe("hi\n");
    });

    it("as_root uses passwordless sudo", async () => {
      const bin = await stubDir({
        id: "echo 1000",
        sudo: 'if [ "$1" = -n ] && [ "$2" = true ]; then exit 0; fi\necho "sudo:$*"',
      });
      const r = await run(shell, "has_root_access && as_root echo hi", {
        PATH: bin,
      });
      expect(r.stdout).toBe("sudo:-n echo hi\n");
    });

    it("as_root fails without root or sudo", async () => {
      const bin = await stubDir({ id: "echo 1000" });
      const r = await run(
        shell,
        `${rc("has_root_access")}; ${rc("as_root echo hi")}`,
        { PATH: bin },
      );
      expect(r.stdout).toBe("rc=1\nrc=1\n");
      expect(r.stderr).toContain("root or passwordless sudo is required");
    });
  });

  describe("platform", () => {
    it.each([
      ["x86_64", "amd64 x64 x86_64"],
      ["amd64", "amd64 x64 x86_64"],
      ["aarch64", "arm64 arm64 aarch64"],
      ["arm64", "arm64 arm64 aarch64"],
    ])("detect_arch maps %s", async (machine, expected) => {
      const bin = await stubDir({ uname: UNAME_STUB });
      const r = await run(
        shell,
        'echo "$(detect_arch) $(detect_arch node) $(detect_arch uname)"',
        { PATH: `${bin}:${process.env.PATH}`, UNAME_M: machine },
      );
      expect(r.stdout).toBe(`${expected}\n`);
    });

    it("detect_arch rejects unknown architectures and styles", async () => {
      const bin = await stubDir({ uname: UNAME_STUB });
      const env = { PATH: `${bin}:${process.env.PATH}`, UNAME_M: "armv7l" };
      const r = await run(shell, rc("detect_arch"), env);
      expect(r.stdout).toBe("rc=1\n");
      expect(r.stderr).toContain("unsupported architecture: armv7l");
      const style = await run(shell, rc("detect_arch rust"), {
        ...env,
        UNAME_M: "x86_64",
      });
      expect(style.stdout).toBe("rc=2\n");
    });

    it.each([
      ["Linux", "linux"],
      ["Darwin", "darwin"],
      ["MINGW64_NT-10.0", "windows"],
      ["FreeBSD", "rc=1"],
    ])("detect_os maps %s", async (kernel, expected) => {
      const bin = await stubDir({ uname: UNAME_STUB });
      const r = await run(shell, rc("detect_os"), {
        PATH: `${bin}:${process.env.PATH}`,
        UNAME_S: kernel,
      });
      expect(r.stdout.split("\n")[0]).toBe(expected);
    });

    it("is_alpine", async () => {
      const r = await run(shell, rc("is_alpine"));
      const alpine =
        existsSync("/etc/alpine-release") ||
        (existsSync("/etc/os-release") &&
          /^ID=alpine$/m.test(await readFile("/etc/os-release", "utf8")));
      expect(r.stdout).toBe(alpine ? "rc=0\n" : "rc=1\n");
    });

    it("detect_pkg_manager", async () => {
      const dnf = await stubDir({ dnf: "exit 0", yum: "exit 0" });
      expect(
        (await run(shell, "detect_pkg_manager", { PATH: dnf })).stdout,
      ).toBe("dnf\n");
      const none = await stubDir({});
      expect(
        (await run(shell, rc("detect_pkg_manager"), { PATH: none })).stdout,
      ).toBe("rc=1\n");
    });

    it("pkg_install uses apt-get and tolerates a failed update", async () => {
      const log = join(await tempDir("log"), "calls");
      const bin = await stubDir(
        {
          id: "echo 0",
          "apt-get": `echo "apt-get $*" >> "${log}"\n[ "$1" = update ] && exit 1\nexit 0`,
        },
        ["env"],
      );
      const r = await run(shell, rc("pkg_install tmux git"), { PATH: bin });
      expect(r.stdout).toBe("rc=0\n");
      expect(r.stderr).toContain("apt-get update failed");
      expect(await readFile(log, "utf8")).toBe(
        "apt-get update -qq\napt-get install -y -qq tmux git\n",
      );
    });

    it("pkg_install uses dnf", async () => {
      const log = join(await tempDir("log"), "calls");
      const bin = await stubDir({
        id: "echo 0",
        dnf: `echo "dnf $*" >> "${log}"`,
      });
      const r = await run(shell, rc("pkg_install tmux"), { PATH: bin });
      expect(r.stdout).toBe("rc=0\n");
      expect(await readFile(log, "utf8")).toBe("dnf install -y -q tmux\n");
    });

    it("pkg_install fails without a package manager or packages", async () => {
      const bin = await stubDir({ id: "echo 0" });
      const r = await run(
        shell,
        `${rc("pkg_install tmux")}; ${rc("pkg_install")}`,
        { PATH: bin },
      );
      expect(r.stdout).toBe("rc=1\nrc=2\n");
    });
  });

  describe("download", () => {
    it("downloads to stdout and to a file", async () => {
      const dir = await tempDir("dl");
      const r = await run(
        shell,
        'download "$BASE/hello"; download "$BASE/hello" "$DIR/out"',
        { DIR: dir },
      );
      expect(r.exitCode).toBe(0);
      expect(r.stdout).toBe("hello\n");
      expect(await readFile(join(dir, "out"), "utf8")).toBe("hello\n");
    });

    it("fails on HTTP errors without leaving files behind", async () => {
      const dir = await tempDir("dl");
      const r = await run(shell, rc('download "$BASE/missing" "$DIR/out"'), {
        DIR: dir,
      });
      expect(r.stdout).toBe("rc=1\n");
      expect(await readdir(dir)).toEqual([]);
    });

    it("falls back to wget", async () => {
      const dir = await tempDir("dl");
      const bin = await stubDir({}, ["wget", "mv", "rm"]);
      const r = await run(shell, rc('download "$BASE/hello" "$DIR/out"'), {
        DIR: dir,
        PATH: bin,
      });
      expect(r.stdout).toBe("rc=0\n");
      expect(await readFile(join(dir, "out"), "utf8")).toBe("hello\n");
    });

    it("verify_sha256", async () => {
      const dir = await tempDir("sha");
      await writeFile(join(dir, "f"), "abc");
      const sha =
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
      const r = await run(
        shell,
        [
          rc(`verify_sha256 "$DIR/f" ${sha.toUpperCase()}`),
          rc(`verify_sha256 "$DIR/f" ${"0".repeat(64)}`),
          rc(`verify_sha256 "$DIR/missing" ${sha}`),
        ].join("; "),
        { DIR: dir },
      );
      expect(r.stdout).toBe("rc=0\nrc=1\nrc=1\n");
      expect(r.stderr).toContain("checksum mismatch");
    });

    it("github_latest_release", async () => {
      const env = { GITHUB_API_URL: `${base}/gh` };
      const r = await run(
        shell,
        `github_latest_release o/r; github_latest_release o/r --strip-v; ${rc("github_latest_release o/none")}`,
        env,
      );
      expect(r.stdout).toBe("v1.2.3\n1.2.3\nrc=1\n");
    });

    it("run_remote_installer runs a valid installer with args and env", async () => {
      const r = await run(
        shell,
        'VERSION=9 run_remote_installer "$BASE/installer.sh" a b; run_remote_installer -i bash "$BASE/installer.sh"',
      );
      expect(r.exitCode).toBe(0);
      expect(r.stdout).toBe(
        "installed args=a b version=9\ninstalled args= version=unset\n",
      );
    });

    it("run_remote_installer refuses invalid or missing installers", async () => {
      const r = await run(
        shell,
        `${rc('run_remote_installer "$BASE/broken.sh"')}; ${rc('run_remote_installer "$BASE/missing"')}`,
      );
      expect(r.stdout).toBe("rc=1\nrc=1\n");
      expect(r.stderr).toContain("is not a valid sh script");
      expect(r.stderr).toContain("could not be downloaded");
    });
  });

  describe("path", () => {
    it("expand_home", async () => {
      const inputs = [
        "~",
        "~/a/b",
        "$HOME",
        "$HOME/a",
        "${HOME}",
        "${HOME}/a",
        "/abs/~x",
        "rel",
      ];
      const body = inputs.map((p) => `expand_home '${p}'`).join("; ");
      const r = await run(shell, body, { HOME: "/home/test" });
      expect(r.stdout.trim().split("\n")).toEqual([
        "/home/test",
        "/home/test/a/b",
        "/home/test",
        "/home/test/a",
        "/home/test",
        "/home/test/a",
        "/abs/~x",
        "rel",
      ]);
    });

    it("link_to_script_bin is a no-op without CODER_SCRIPT_BIN_DIR", async () => {
      const r = await run(
        shell,
        "unset CODER_SCRIPT_BIN_DIR; link_to_script_bin tool /usr/bin/true && echo ok",
      );
      expect(r.stdout).toBe("ok\n");
    });

    it("link_to_script_bin creates and replaces symlinks but not files", async () => {
      const dir = await tempDir("scriptbin");
      await symlink("/nonexistent/tool", join(dir, "dangling"));
      await writeFile(join(dir, "file"), "keep");
      const r = await run(
        shell,
        "link_to_script_bin fresh /usr/bin/true; link_to_script_bin dangling /usr/bin/true; link_to_script_bin file /usr/bin/true",
        { CODER_SCRIPT_BIN_DIR: dir },
      );
      expect(r.exitCode).toBe(0);
      expect(await readlink(join(dir, "fresh"))).toBe("/usr/bin/true");
      expect(await readlink(join(dir, "dangling"))).toBe("/usr/bin/true");
      expect((await lstat(join(dir, "file"))).isSymbolicLink()).toBe(false);
      expect(await readFile(join(dir, "file"), "utf8")).toBe("keep");
      expect(r.stderr).toContain("is not a symlink");
    });

    it("add_path_to_shell_profiles appends once to existing profiles", async () => {
      const home = await tempDir("home");
      await writeFile(join(home, ".bashrc"), "# rc\n");
      await mkdir(join(home, ".config", "fish"), { recursive: true });
      await writeFile(join(home, ".config", "fish", "config.fish"), "");
      const r = await run(
        shell,
        "add_path_to_shell_profiles /opt/tool/bin; add_path_to_shell_profiles /opt/tool/bin",
        { HOME: home },
      );
      expect(r.exitCode).toBe(0);
      expect(await readFile(join(home, ".bashrc"), "utf8")).toBe(
        '# rc\nexport PATH="$PATH:/opt/tool/bin"\n',
      );
      expect(
        await readFile(join(home, ".config", "fish", "config.fish"), "utf8"),
      ).toBe("fish_add_path --append /opt/tool/bin\n");
      expect(existsSync(join(home, ".zshrc"))).toBe(false);
    });

    it("add_path_to_shell_profiles --prepend", async () => {
      const home = await tempDir("home");
      await writeFile(join(home, ".zshrc"), "");
      await run(shell, "add_path_to_shell_profiles /opt/tool/bin --prepend", {
        HOME: home,
      });
      expect(await readFile(join(home, ".zshrc"), "utf8")).toBe(
        'export PATH="/opt/tool/bin:$PATH"\n',
      );
    });
  });

  describe("wait", () => {
    it("wait_for succeeds once the command does", async () => {
      const dir = await tempDir("wait");
      const r = await run(
        shell,
        `( sleep 1; : > "$DIR/flag" ) & ${rc('wait_for 10 0.2 -- test -e "$DIR/flag"')}`,
        { DIR: dir },
      );
      expect(r.stdout).toBe("rc=0\n");
    });

    it("wait_for times out", async () => {
      const start = Date.now();
      const r = await run(shell, rc("wait_for 1 0.2 -- false"));
      expect(r.stdout).toBe("rc=1\n");
      expect(Date.now() - start).toBeLessThan(5000);
    });

    it("wait_for rejects invalid usage", async () => {
      const r = await run(
        shell,
        `${rc("wait_for x 1 true")}; ${rc("wait_for 1 1")}`,
      );
      expect(r.stdout).toBe("rc=2\nrc=2\n");
    });

    it("wait_for_file", async () => {
      const dir = await tempDir("wait");
      const r = await run(
        shell,
        `( sleep 1; : > "$DIR/flag" ) & ${rc('wait_for_file "$DIR/flag" 10')}; ${rc('wait_for_file "$DIR/never" 1')}`,
        { DIR: dir },
      );
      expect(r.stdout).toBe("rc=0\nrc=1\n");
    });

    it("wait_for_http waits for a successful response", async () => {
      const path = `/ready/${crypto.randomUUID()}`;
      const r = await run(shell, rc(`wait_for_http "$BASE${path}" 15`));
      expect(r.stdout).toBe("rc=0\n");
      expect(hits[path]).toBe(3);
    }, 20000);

    it("wait_for_http times out and stops when the process exits", async () => {
      const r = await run(
        shell,
        `${rc('wait_for_http "$BASE/missing" 1')}; sh -c 'exit 0' & pid=$!; wait "$pid"; ${rc('wait_for_http "$BASE/missing" 30 "$pid"')}`,
      );
      expect(r.stdout).toBe("rc=1\nrc=2\n");
      expect(r.stderr).toContain("exited before");
    }, 20000);
  });

  describe("json", () => {
    it("strip_jsonc makes JSONC parseable", async () => {
      const dir = await tempDir("json");
      await writeFile(
        join(dir, "extensions.json"),
        `{
  // Recommended extensions
  "recommendations": [
    "ms-python.python", // Python
    /* linting - see https://open-vsx.org */
    "dbaeumer.vscode-eslint",
    /*
     * Formatting
     */
    "esbenp.prettier-vscode",
  ],
  "proxy": "http://proxy:8080",
}`,
      );
      const r = await run(
        shell,
        'strip_jsonc "$DIR/extensions.json" | jq -c .',
        { DIR: dir },
      );
      expect(JSON.parse(r.stdout)).toEqual({
        recommendations: [
          "ms-python.python",
          "dbaeumer.vscode-eslint",
          "esbenp.prettier-vscode",
        ],
        proxy: "http://proxy:8080",
      });
    });

    it("json_merge_file creates and deep-merges files", async () => {
      const dir = await tempDir("json");
      await writeFile(join(dir, "existing.json"), '{"a":{"x":1,"y":2},"b":1}');
      const r = await run(
        shell,
        `json_merge_file "$DIR/new/settings.json" '{"k":1}' && json_merge_file "$DIR/existing.json" '{"a":{"y":3},"c":true}'`,
        { DIR: dir },
      );
      expect(r.exitCode).toBe(0);
      expect(
        JSON.parse(await readFile(join(dir, "new", "settings.json"), "utf8")),
      ).toEqual({ k: 1 });
      expect(
        JSON.parse(await readFile(join(dir, "existing.json"), "utf8")),
      ).toEqual({ a: { x: 1, y: 3 }, b: 1, c: true });
    });

    it("json_merge_file falls back to python3", async () => {
      const dir = await tempDir("json");
      await writeFile(join(dir, "existing.json"), '{"a":{"x":1}}');
      const bin = await stubDir({ jq: "exit 1" });
      const r = await run(
        shell,
        `json_merge_file "$DIR/existing.json" '{"a":{"y":2}}'`,
        { DIR: dir, PATH: `${bin}:${process.env.PATH}` },
      );
      expect(r.exitCode).toBe(0);
      expect(
        JSON.parse(await readFile(join(dir, "existing.json"), "utf8")),
      ).toEqual({ a: { x: 1, y: 2 } });
    });

    it("json_merge_file leaves the file unchanged on invalid JSON", async () => {
      const dir = await tempDir("json");
      await writeFile(join(dir, "existing.json"), '{"a":1}');
      const r = await run(
        shell,
        rc(`json_merge_file "$DIR/existing.json" '{"a":'`),
        { DIR: dir },
      );
      expect(r.stdout).toBe("rc=1\n");
      expect(await readFile(join(dir, "existing.json"), "utf8")).toBe(
        '{"a":1}',
      );
    });
  });

  describe("vscode", () => {
    const cliStub = (log: string, counter: string) => `echo "$*" >> "${log}"
case "$*" in
  *bad.ext*) echo "Extension 'bad.ext' not found." >&2; exit 1 ;;
  *limited.ext*)
    echo x >> "${counter}"
    if [ "$(wc -l < "${counter}")" -le 1 ]; then echo "Server returned 429" >&2; exit 1; fi ;;
esac
echo "installed"`;

    it("install_vscode_extensions passes the extensions dir and skips empty IDs", async () => {
      const dir = await tempDir("vscode");
      const bin = await stubDir({
        code: cliStub(join(dir, "log"), join(dir, "count")),
      });
      const r = await run(
        shell,
        `install_vscode_extensions -d "$DIR/ext" "${bin}/code" a.b "" c.d; install_vscode_extensions "${bin}/code" e.f`,
        { DIR: dir },
      );
      expect(r.exitCode).toBe(0);
      expect(await readFile(join(dir, "log"), "utf8")).toBe(
        [
          `--extensions-dir=${dir}/ext --force --install-extension a.b`,
          `--extensions-dir=${dir}/ext --force --install-extension c.d`,
          "--force --install-extension e.f",
          "",
        ].join("\n"),
      );
    });

    it("install_vscode_extensions continues after a failure and reports it", async () => {
      const dir = await tempDir("vscode");
      const bin = await stubDir({
        code: cliStub(join(dir, "log"), join(dir, "count")),
      });
      const r = await run(
        shell,
        rc(`install_vscode_extensions "${bin}/code" bad.ext a.b`),
      );
      expect(r.stdout).toContain("rc=1");
      expect(r.stderr).toContain("failed to install extension bad.ext");
      expect(await countLines(join(dir, "log"))).toBe(2);
    });

    it("install_vscode_extensions retries rate-limited installs", async () => {
      const dir = await tempDir("vscode");
      const bin = await stubDir({
        code: cliStub(join(dir, "log"), join(dir, "count")),
      });
      const r = await run(
        shell,
        rc(`install_vscode_extensions "${bin}/code" limited.ext`),
      );
      expect(r.stdout).toContain("rc=0");
      expect(r.stderr).toContain("retrying in 5s");
      expect(await countLines(join(dir, "count"))).toBe(2);
    }, 20000);

    it("vscode_recommendations reads extensions.json and .code-workspace", async () => {
      const dir = await tempDir("vscode");
      await writeFile(
        join(dir, "extensions.json"),
        '{\n  // c\n  "recommendations": ["a.b", "c.d",],\n}',
      );
      await writeFile(
        join(dir, "x.code-workspace"),
        '{"folders": [], "extensions": {"recommendations": ["e.f"]}}',
      );
      const r = await run(
        shell,
        'vscode_recommendations "$DIR/extensions.json"; vscode_recommendations "$DIR/x.code-workspace"',
        { DIR: dir },
      );
      expect(r.stdout).toBe("a.b\nc.d\ne.f\n");
    });
  });

  describe("node", () => {
    it("ensure_node downloads, verifies and reuses Node.js", async () => {
      const dir = await tempDir("node");
      const tarball = `/node/v1.0.0/${nodeName}.tar.gz`;
      const before = hits[tarball] ?? 0;
      const env = { DIR: dir, NODE_DIST_URL: `${base}/node` };
      const r = await run(
        shell,
        'bin=$(ensure_node v1.0.0 "$DIR/node") && echo "$bin" && "$bin/node"',
        env,
      );
      expect(r.exitCode).toBe(0);
      expect(r.stdout).toBe(`${dir}/node/${nodeName}/bin\nv1.0.0\n`);
      expect(hits[tarball]).toBe(before + 1);

      const again = await run(shell, 'ensure_node 1.0.0 "$DIR/node"', env);
      expect(again.stdout).toBe(`${dir}/node/${nodeName}/bin\n`);
      expect(hits[tarball]).toBe(before + 1);
    });

    it("ensure_node rejects a checksum mismatch", async () => {
      const dir = await tempDir("node");
      const r = await run(shell, rc('ensure_node 1.0.0 "$DIR/node"'), {
        DIR: dir,
        NODE_DIST_URL: `${base}/badnode`,
      });
      expect(r.stdout).toBe("rc=1\n");
      expect(r.stderr).toContain("checksum mismatch");
      expect(existsSync(join(dir, "node", nodeName))).toBe(false);
    });
  });

  describe("retry_with_backoff", () => {
    const flaky = async () => {
      const dir = await tempDir("retry");
      await writeFile(join(dir, "flaky"), `#!/bin/sh\n${FLAKY}\n`, {
        mode: 0o755,
      });
      return {
        dir,
        env: { FLAKY: join(dir, "flaky"), COUNTER: join(dir, "count") },
        attempts: () => countLines(join(dir, "count")),
      };
    };

    it("does not retry a command that succeeds", async () => {
      const f = await flaky();
      const r = await run(
        shell,
        'retry_with_backoff -d 0 -- "$FLAKY" 0 err 1',
        f.env,
      );
      expect(r.exitCode).toBe(0);
      expect(r.stdout).toBe("ok\n");
      expect(r.stderr).toBe("");
      expect(await f.attempts()).toBe(1);
    });

    it("retries until the command succeeds", async () => {
      const f = await flaky();
      const r = await run(
        shell,
        'retry_with_backoff -n 5 -d 0 -- "$FLAKY" 2 boom 1',
        f.env,
      );
      expect(r.exitCode).toBe(0);
      expect(r.stdout).toBe("ok\n");
      expect(r.stderr).toContain("Attempt 1/5 of");
      expect(r.stderr).toContain("Attempt 2/5 of");
      expect(await f.attempts()).toBe(3);
    });

    it("returns the last exit status after the final attempt", async () => {
      const f = await flaky();
      const r = await run(
        shell,
        rc('retry_with_backoff -n 3 -d 0 -- "$FLAKY" 99 boom 7'),
        f.env,
      );
      expect(r.stdout).toBe("rc=7\n");
      expect(await f.attempts()).toBe(3);
      expect(r.stderr).not.toContain("Attempt 3/3");
    });

    it("only retries failures whose output matches -r", async () => {
      const matching = await flaky();
      const m = await run(
        shell,
        `retry_with_backoff -n 3 -d 0 -r 'too many requests' -- "$FLAKY" 1 'HTTP 429 Too Many Requests' 1`,
        matching.env,
      );
      expect(m.exitCode).toBe(0);
      expect(m.stdout).toBe("HTTP 429 Too Many Requests\nok\n");
      expect(await matching.attempts()).toBe(2);

      const other = await flaky();
      const o = await run(
        shell,
        rc(
          `retry_with_backoff -n 3 -d 0 -r 'too many requests' -- "$FLAKY" 1 'not found' 4`,
        ),
        other.env,
      );
      expect(o.stdout).toBe("not found\nrc=4\n");
      expect(await other.attempts()).toBe(1);
    });

    it("doubles the delay and caps it at -m", async () => {
      const f = await flaky();
      const r = await run(
        shell,
        rc('retry_with_backoff -n 4 -d 1 -m 2 -- "$FLAKY" 99 boom 1'),
        f.env,
      );
      expect(r.stdout).toBe("rc=1\n");
      expect(await f.attempts()).toBe(4);
      const delays = [...r.stderr.matchAll(/retrying in (\d+)s/g)].map(
        (m) => m[1],
      );
      expect(delays).toEqual(["1", "2", "2"]);
    }, 15000);

    it("rejects invalid usage", async () => {
      const r = await run(
        shell,
        [
          rc("retry_with_backoff -n 3"),
          rc("retry_with_backoff -n x -- true"),
          rc("retry_with_backoff -n 0 -- true"),
          rc("retry_with_backoff -d"),
        ].join("; "),
      );
      expect(r.stdout).toBe("rc=2\nrc=2\nrc=2\nrc=2\n");
    });

    it("does not leak variables into the caller", async () => {
      const r = await run(
        shell,
        'attempts=keep; retry_with_backoff -n 2 -d 0 -- true; echo "$attempts"',
      );
      expect(r.stdout).toBe("keep\n");
    });
  });
});
