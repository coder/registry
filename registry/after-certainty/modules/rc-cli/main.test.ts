import { readFile } from "node:fs/promises";
import {
  afterEach,
  beforeAll,
  describe,
  expect,
  it,
  setDefaultTimeout,
} from "bun:test";
import {
  execContainer,
  findResourceInstance,
  readFileContainer,
  removeContainer,
  runContainer,
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
} from "~test";

setDefaultTimeout(180_000);

const IMAGE = "debian:bookworm-slim";
const STUB_PATH =
  "/stubs:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
const RELEASE_URL =
  "https://github.com/runtimeconditions/rc-cli/releases/download/v0.6.3";
const MODULE_DIR = "/root/.coder-modules/after-certainty/rc-cli";
const SYNC_NAME = "after-certainty-rc-cli-install";
const RC_BIN = "/root/.local/bin/rc";
const AMD64_SHA =
  "87d00b966e67b2440a6fe9f154253b06e96d42d5363986895d0dda29f42342d1";
const ARM64_SHA =
  "b21bb511499c0fbc86f3bf6908e2aaf3954140228d6e8d6593146f2919ec62a7";

const requiredVars = {
  agent_id: "foo",
};

const CODER_STUB = `#!/bin/sh
[ "$1 $2" = "exp sync" ] || exit 1
case "$3" in start|complete) ;; *) exit 1 ;; esac
[ "$4" = "${SYNC_NAME}" ] || exit 1
echo "$@" >> /tmp/coder.log
`;

const renderedInstaller = (script: string) => {
  const encoded = script.match(
    /echo -n '([^']+)' \| base64 -d > .*\/scripts\/install\.sh/,
  );
  expect(encoded).not.toBeNull();
  return Buffer.from(encoded![1], "base64").toString();
};

const CURL_STUB = `#!/bin/sh
out=""
url=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    --retry|--connect-timeout|--max-time) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
echo "$url" >> /tmp/curl.log
src="/fixtures/$(basename "$url")"
[ -f "$src" ] || { echo "curl: (22) not found: $url" >&2; exit 22; }
cp "$src" "$out"
`;

const UNAME_STUB = `#!/bin/sh
case "$1" in
  -s) echo "\${FAKE_UNAME_S:-Linux}" ;;
  -m) echo "\${FAKE_UNAME_M:-x86_64}" ;;
  *) exec /usr/bin/uname "$@" ;;
esac
`;

const FIXTURES = `mkdir -p /fixtures
for version in 0.6.3 0.6.2; do
  for arch in amd64 arm64; do
    dir="/build/$version/$arch"
    mkdir -p "$dir/bin"
    cat > "$dir/bin/rc" <<'EOF'
#!/bin/sh
echo "$@" >> /tmp/rc.log
echo "rc version __TEST_RC_VERSION__"
EOF
    sed -i "s/__TEST_RC_VERSION__/v$version/g" "$dir/bin/rc"
    chmod 0755 "$dir/bin/rc"
    tar -czf "/fixtures/rc-cli_"$version"_linux_"$arch".tar.gz" -C "$dir" .
  done
done
cd /fixtures && sha256sum rc-cli_*.tar.gz > SHA256SUMS
`;

let cleanupFunctions: (() => Promise<void>)[] = [];
afterEach(async () => {
  const cleanups = cleanupFunctions.reverse();
  cleanupFunctions = [];
  for (const cleanup of cleanups) {
    await cleanup();
  }
});

const setup = async (
  vars: Record<string, string> = {},
  options: { realNetwork?: boolean } = {},
) => {
  const state = await runTerraformApply(import.meta.dir, {
    ...requiredVars,
    ...vars,
  });
  const instance = findResourceInstance(state, "coder_script", "install");
  const id = await runContainer(IMAGE);
  cleanupFunctions.push(() => removeContainer(id));

  const writeFile = (path: string, content: string, mode: string) =>
    `echo '${Buffer.from(content).toString("base64")}' | base64 -d > ${path} && chmod ${mode} ${path}`;

  const bootstrapParts = [
    "set -eu",
    "mkdir -p /stubs",
    writeFile("/stubs/uname", UNAME_STUB, "0755"),
    writeFile("/stubs/coder", CODER_STUB, "0755"),
    writeFile("/tmp/run.sh", instance.script, "0755"),
  ];
  if (options.realNetwork) {
    bootstrapParts.push(
      "export DEBIAN_FRONTEND=noninteractive",
      "apt-get update -qq >/dev/null 2>&1",
      "apt-get install -y -qq ca-certificates curl >/dev/null 2>&1",
    );
  } else {
    bootstrapParts.push(writeFile("/stubs/curl", CURL_STUB, "0755"), FIXTURES);
  }
  const bootstrap = await execContainer(id, [
    "sh",
    "-c",
    bootstrapParts.join("\n"),
  ]);
  expect(bootstrap.exitCode).toBe(0);
  if (!options.realNetwork) {
    expect(bootstrap.stderr).toBe("");
  }

  const path = options.realNetwork
    ? `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/stubs`
    : STUB_PATH;
  const run = (env: Record<string, string> = {}) =>
    execContainer(
      id,
      ["bash", "/tmp/run.sh"],
      [
        "-e",
        `PATH=${path}`,
        ...Object.entries(env).flatMap(([k, v]) => ["-e", `${k}=${v}`]),
      ],
    );
  const sh = (command: string) => execContainer(id, ["sh", "-c", command]);

  return { state, instance, id, run, sh };
};

describe("rc-cli", () => {
  beforeAll(async () => {
    await runTerraformInit(import.meta.dir);
  });

  testRequiredVariables(import.meta.dir, requiredVars);

  it("uses a root coder_script with fail-closed sync", async () => {
    const { state, instance, id, run, sh } = await setup();
    const scripts = state.resources.filter(
      (resource) => resource.type === "coder_script",
    );
    expect(scripts).toHaveLength(1);
    expect(scripts[0].name).toBe("install");
    expect(scripts[0].module).toBeUndefined();
    expect(instance.agent_id).toBe(requiredVars.agent_id);
    expect(state.outputs.scripts.value).toEqual([SYNC_NAME]);
    expect(state.outputs.executable_path.value).toBe("~/.local/bin/rc");
    expect(state.outputs.rc_version.value).toBe("v0.6.3");

    const attributes = scripts[0].instances[0].attributes;
    expect(attributes.display_name).toBe("RC CLI Install");
    expect(attributes.run_on_start).toBe(true);
    expect(attributes.start_blocks_login).toBe(false);

    const template = await readFile(
      `${import.meta.dir}/scripts/install.sh.tftpl`,
      "utf8",
    );
    expect(renderedInstaller(instance.script)).toBe(
      template
        .replace("${RC_VERSION_RAW}", "0.6.3")
        .replace("${RC_VERSION}", "v0.6.3")
        .replaceAll("$${", "${"),
    );

    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(
      await readFileContainer(id, `${MODULE_DIR}/scripts/install.sh`),
    ).toBe(renderedInstaller(instance.script));
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("installs the amd64 release and validates the executable", async () => {
    const { run, sh } = await setup();
    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("installing rc-cli v0.6.3");
    expect(result.stdout).toContain("rc version v0.6.3");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-cli_0.6.3_linux_amd64.tar.gz`,
    ]);

    const mode = await sh(`stat -c %a "$(readlink -f ${RC_BIN})"`);
    expect(mode.stdout.trim()).toBe("755");
  });

  it("selects the arm64 release on aarch64", async () => {
    const { run, sh } = await setup();
    const result = await run({ FAKE_UNAME_M: "aarch64" });
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("(linux/arm64)");
    expect((await sh("cat /tmp/curl.log")).stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-cli_0.6.3_linux_arm64.tar.gz`,
    ]);
  });

  it("skips re-download on restart when the artifact digest matches", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh("rm -f /tmp/curl.log /tmp/rc.log");
    const second = await run();
    expect(second.exitCode).toBe(0);
    expect(second.stdout).toContain("already installed");
    expect((await sh("cat /tmp/curl.log")).stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
    ]);
  });

  it("does not complete sync when installation fails", async () => {
    const { run, sh } = await setup();
    await sh(
      "sed -i 's/^[0-9a-f]*\\(  rc-cli_0.6.3_linux_amd64\\)/0000000000000000000000000000000000000000000000000000000000000000\\1/' /fixtures/SHA256SUMS",
    );
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect((await sh(`test -e ${RC_BIN}`)).exitCode).not.toBe(0);
  });

  it("rejects a valid-checksum wrong-version candidate before promotion", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    const goodVersion = (
      await sh(`"$(readlink -f ${RC_BIN})" --version`)
    ).stdout.trim();

    await sh(`mkdir -p /build/bad/bin
cat > /build/bad/bin/rc <<'EOF'
#!/bin/sh
echo "rc version v9.9.9"
EOF
chmod 0755 /build/bad/bin/rc
tar -czf /fixtures/rc-cli_0.6.3_linux_amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-cli_*.tar.gz > SHA256SUMS
rm -f /tmp/curl.log /tmp/coder.log`);

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "staged rc version mismatch",
    );
    expect(failed.stdout + failed.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect(
      (await sh(`"$(readlink -f ${RC_BIN})" --version`)).stdout.trim(),
    ).toBe(goodVersion);
  });

  it("rejects a staged candidate that prints the expected version but exits nonzero", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    const goodVersion = (
      await sh(`"$(readlink -f ${RC_BIN})" --version`)
    ).stdout.trim();

    await sh(`mkdir -p /build/bad/bin
cat > /build/bad/bin/rc <<'EOF'
#!/bin/sh
echo "rc version v0.6.3"
exit 1
EOF
chmod 0755 /build/bad/bin/rc
tar -czf /fixtures/rc-cli_0.6.3_linux_amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-cli_*.tar.gz > SHA256SUMS
rm -f /tmp/curl.log /tmp/coder.log`);

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "staged rc version mismatch",
    );
    expect(failed.stdout + failed.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect(
      (await sh(`"$(readlink -f ${RC_BIN})" --version`)).stdout.trim(),
    ).toBe(goodVersion);
  });

  it("rejects prefix and prerelease version strings that contain the expected release", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    const goodVersion = (
      await sh(`"$(readlink -f ${RC_BIN})" --version`)
    ).stdout.trim();

    for (const bogus of ["v0.6.30", "v0.6.3-rc.1"]) {
      await sh(`mkdir -p /build/bad/bin
cat > /build/bad/bin/rc <<EOF
#!/bin/sh
echo "rc version ${bogus}"
EOF
chmod 0755 /build/bad/bin/rc
tar -czf /fixtures/rc-cli_0.6.3_linux_amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-cli_*.tar.gz > SHA256SUMS
rm -f /tmp/curl.log /tmp/coder.log`);

      const failed = await run();
      expect(failed.exitCode).not.toBe(0);
      expect(failed.stdout + failed.stderr).toContain(
        "staged rc version mismatch",
      );
      expect(failed.stdout + failed.stderr).toContain(
        "sync_complete_skipped_after_failure",
      );
      expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
        `exp sync start ${SYNC_NAME}`,
      );
      expect(
        (await sh(`"$(readlink -f ${RC_BIN})" --version`)).stdout.trim(),
      ).toBe(goodVersion);
    }
  });

  it("reinstalls when a cached binary is damaged", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh(`printf '#!/bin/sh\\necho broken\\n' > /root/.local/share/coder-modules/after-certainty/rc-cli/releases/rc-cli-0.6.3/bin/rc
chmod 0755 /root/.local/share/coder-modules/after-certainty/rc-cli/releases/rc-cli-0.6.3/bin/rc
rm -f /tmp/curl.log /tmp/coder.log`);
    const recovered = await run();
    expect(recovered.exitCode).toBe(0);
    expect(recovered.stdout).toContain("cached install invalid or damaged");
    expect(recovered.stdout).toContain("installing rc-cli v0.6.3");
    expect((await sh(`"${RC_BIN}" --version`)).stdout.trim()).toContain(
      "v0.6.3",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("reinstalls when a cached binary prints the expected version but exits nonzero", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh(`cat > /root/.local/share/coder-modules/after-certainty/rc-cli/releases/rc-cli-0.6.3/bin/rc <<'EOF'
#!/bin/sh
echo "rc version v0.6.3"
exit 1
EOF
chmod 0755 /root/.local/share/coder-modules/after-certainty/rc-cli/releases/rc-cli-0.6.3/bin/rc
rm -f /tmp/curl.log /tmp/coder.log`);
    const recovered = await run();
    expect(recovered.exitCode).toBe(0);
    expect(recovered.stdout).toContain("cached install invalid or damaged");
    expect(recovered.stdout).toContain("installing rc-cli v0.6.3");
    const version = await sh(`"${RC_BIN}" --version`);
    expect(version.exitCode).toBe(0);
    expect(version.stdout.trim()).toContain("v0.6.3");
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("rejects unsupported architectures before downloading", async () => {
    const { run, sh } = await setup();
    const result = await run({ FAKE_UNAME_M: "riscv64" });
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain(
      "unsupported workspace architecture: riscv64",
    );
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
  });

  it("installs the published Linux amd64 release and verifies arm64 digests", async () => {
    const sums = await (await fetch(`${RELEASE_URL}/SHA256SUMS`)).text();
    expect(sums).toContain(`${AMD64_SHA}  rc-cli_0.6.3_linux_amd64.tar.gz`);
    expect(sums).toContain(`${ARM64_SHA}  rc-cli_0.6.3_linux_arm64.tar.gz`);

    const { run, sh } = await setup({}, { realNetwork: true });
    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("installing rc-cli v0.6.3");
    const version = (await sh(`"${RC_BIN}" --version`)).stdout.trim();
    expect(version).toMatch(/0\.6\.3/);
    expect((await sh(`test -x ${RC_BIN}`)).exitCode).toBe(0);
  });

  it("keeps credential material out of state and the installer", async () => {
    const { state, instance } = await setup();
    const credentialPattern =
      /token|secret|password|private key|ghp_|github_pat_|gho_|ghs_/i;
    const installer = renderedInstaller(instance.script);
    expect(instance.script).not.toMatch(credentialPattern);
    expect(installer).not.toMatch(credentialPattern);
    const checkValues = (value: unknown): void => {
      if (typeof value === "string")
        expect(value).not.toMatch(credentialPattern);
      else if (Array.isArray(value)) value.forEach(checkValues);
      else if (value && typeof value === "object")
        Object.values(value).forEach(checkValues);
    };
    for (const resource of state.resources) {
      for (const instance of resource.instances) {
        checkValues(instance.attributes);
      }
    }
    checkValues(state.outputs);
  });
});
