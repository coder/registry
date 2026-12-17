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
  "https://github.com/After-Certainty/rc-pade/releases/download/v0.1.0";
const MODULE_DIR = "/root/.coder-modules/after-certainty/rc-pade";
const SYNC_NAME = "after-certainty-rc-pade-install";
const RC_PADE_BIN = "/root/.local/bin/rc-pade";
const AMD64_SHA =
  "ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b";
const ARM64_SHA =
  "ed96d66d2eda461ba7cc178d55d5e46749580ff6ad3e75352aba641c3afb3e46";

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
for version in v0.1.0 v0.0.9; do
  for arch in amd64 arm64; do
    dir="/build/$version/$arch"
    mkdir -p "$dir"
    cat > "$dir/rc-pade" <<'EOF'
#!/bin/sh
echo "$@" >> /tmp/rc-pade.log
if [ "$1" = "bind" ] && [ "$2" = "--help" ]; then
  echo "Usage of bind:"
  exit 0
fi
echo "rc-pade __TEST_RC_PADE_VERSION__"
EOF
    sed -i "s/__TEST_RC_PADE_VERSION__/$version/g" "$dir/rc-pade"
    chmod 0755 "$dir/rc-pade"
    tar -czf "/fixtures/rc-pade-"$version"-linux-"$arch".tar.gz" -C "$dir" .
  done
done
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS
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
  options: { realNetwork?: boolean; fixturePin?: "amd64" | "arm64" } = {},
) => {
  const id = await runContainer(IMAGE);
  cleanupFunctions.push(() => removeContainer(id));

  const writeFile = (path: string, content: string, mode: string) =>
    `echo '${Buffer.from(content).toString("base64")}' | base64 -d > ${path} && chmod ${mode} ${path}`;

  const bootstrapParts = [
    "set -eu",
    "mkdir -p /stubs",
    writeFile("/stubs/uname", UNAME_STUB, "0755"),
    writeFile("/stubs/coder", CODER_STUB, "0755"),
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

  let archiveVars = {};
  if (options.fixturePin) {
    const digest = await execContainer(id, [
      "sh",
      "-c",
      `sha256sum /fixtures/rc-pade-v0.1.0-linux-${options.fixturePin}.tar.gz | awk '{print $1}'`,
    ]);
    expect(digest.exitCode).toBe(0);
    archiveVars = { rc_pade_archive_sha256: digest.stdout.trim() };
  } else if (options.realNetwork) {
    const result = await execContainer(id, ["uname", "-m"]);
    expect(result.exitCode).toBe(0);
    const arch = result.stdout.trim();
    if (!["x86_64", "aarch64"].includes(arch)) {
      throw new Error(`unsupported smoke-test container architecture: ${arch}`);
    }
    archiveVars = {
      rc_pade_archive_sha256: arch === "aarch64" ? ARM64_SHA : AMD64_SHA,
    };
  }
  const state = await runTerraformApply(import.meta.dir, {
    ...requiredVars,
    ...archiveVars,
    ...vars,
  });
  const instance = findResourceInstance(state, "coder_script", "install");
  const wrapper = await execContainer(id, [
    "sh",
    "-c",
    writeFile("/tmp/run.sh", instance.script, "0755"),
  ]);
  expect(wrapper.exitCode).toBe(0);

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

describe("rc-pade", () => {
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
    expect(state.outputs.executable_path.value).toBe("~/.local/bin/rc-pade");
    expect(state.outputs.rc_pade_command.value).toBe("~/.local/bin/rc-pade");
    expect(state.outputs.rc_pade_version.value).toBe("v0.1.0");

    const attributes = scripts[0].instances[0].attributes;
    expect(attributes.display_name).toBe("rc-pade Install");
    expect(attributes.run_on_start).toBe(true);
    expect(attributes.start_blocks_login).toBe(false);

    const template = await readFile(
      `${import.meta.dir}/scripts/install.sh.tftpl`,
      "utf8",
    );
    expect(renderedInstaller(instance.script)).toBe(
      template
        .replace("${RC_PADE_VERSION}", "v0.1.0")
        .replace("${RC_PADE_ARCHIVE_SHA256}", "")
        .replaceAll("$${", () => "${"),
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
    await sh("printf '# workspace profile\\n' > /root/.profile");
    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("installing rc-pade v0.1.0");
    expect(result.stdout).toContain("rc-pade v0.1.0");
    expect(result.stdout).toContain("rc_pade_help_bind=");

    const requested = await sh("cat /tmp/curl.log");
    expect(requested.stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-pade-v0.1.0-linux-amd64.tar.gz`,
    ]);

    const mode = await sh(`stat -c %a "$(readlink -f ${RC_PADE_BIN})"`);
    expect(mode.stdout.trim()).toBe("755");
    expect((await sh(`readlink ${RC_PADE_BIN}`)).stdout.trim()).toBe(
      `${MODULE_DIR}/releases/rc-pade-v0.1.0/rc-pade`,
    );
    expect((await sh("cat /root/.profile")).stdout).toBe(
      "# workspace profile\n",
    );
  });

  it("selects the arm64 release on aarch64", async () => {
    const { run, sh } = await setup();
    const result = await run({ FAKE_UNAME_M: "aarch64" });
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("(linux/arm64)");
    expect((await sh("cat /tmp/curl.log")).stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
      `${RELEASE_URL}/rc-pade-v0.1.0-linux-arm64.tar.gz`,
    ]);
  });

  it("skips re-download on restart when the artifact digest matches", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh("rm -f /tmp/curl.log /tmp/rc-pade.log");
    const second = await run();
    expect(second.exitCode).toBe(0);
    expect(second.stdout).toContain("already installed");
    expect((await sh("cat /tmp/curl.log")).stdout.trim().split("\n")).toEqual([
      `${RELEASE_URL}/SHA256SUMS`,
    ]);
  });

  it("requires the release manifest on unpinned restarts", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh("rm /fixtures/SHA256SUMS /tmp/coder.log");
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout).toContain("could not fetch release checksums");
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect((await sh(`test -x ${RC_PADE_BIN}`)).exitCode).toBe(0);
  });

  it("uses the pinned archive checksum without consulting SHA256SUMS", async () => {
    const { run, sh } = await setup({}, { fixturePin: "amd64" });
    await sh("rm /fixtures/SHA256SUMS");
    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("using independently pinned checksum");
    expect((await sh("cat /tmp/curl.log")).stdout.trim()).toBe(
      `${RELEASE_URL}/rc-pade-v0.1.0-linux-amd64.tar.gz`,
    );
    await sh("rm -f /tmp/curl.log /tmp/coder.log");
    const restarted = await run();
    expect(restarted.exitCode).toBe(0);
    expect(restarted.stdout).toContain("already installed");
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
  });

  it("rejects a replaced archive even when the publisher updates SHA256SUMS", async () => {
    const { run, sh } = await setup({}, { fixturePin: "amd64" });
    await sh(`printf 'changed' >> /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS`);
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain("FAILED");
    expect((await sh("test -e /tmp/rc-pade.log")).exitCode).not.toBe(0);
    expect((await sh(`test -e ${RC_PADE_BIN}`)).exitCode).not.toBe(0);
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
  });

  it("does not accept a cached release whose recorded digest differs from the pin", async () => {
    const { run, sh } = await setup({}, { fixturePin: "amd64" });
    expect((await run()).exitCode).toBe(0);
    await sh(`printf '%064d\\n' 0 > ${MODULE_DIR}/releases/rc-pade-v0.1.0/.artifact-sha256
printf 'changed' >> /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS
rm -f /tmp/coder.log /tmp/rc-pade.log`);
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout).toContain("cached install invalid or damaged");
    expect((await sh("test -e /tmp/rc-pade.log")).exitCode).not.toBe(0);
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect((await sh(`test -x ${RC_PADE_BIN}`)).exitCode).toBe(0);
  });

  it("does not complete sync when version validation fails", async () => {
    const { run, sh } = await setup();
    await sh(`mkdir -p /build/bad
cat > /build/bad/rc-pade <<'EOF'
#!/bin/sh
echo "$@" >> /tmp/rc-pade.log
if [ "$1" = "bind" ] && [ "$2" = "--help" ]; then
  echo "Usage of bind:"
  exit 0
fi
echo "rc-pade v9.9.9"
EOF
chmod 0755 /build/bad/rc-pade
tar -czf /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS`);
    const result = await run();
    expect(result.exitCode).not.toBe(0);
    expect(result.stdout + result.stderr).toContain(
      "staged rc-pade validation failed",
    );
    expect(result.stdout + result.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
  });

  it("rejects a valid-checksum wrong-version candidate before promotion", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    const goodVersion = (
      await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)
    ).stdout.trim();

    await sh(`mkdir -p /build/bad
cat > /build/bad/rc-pade <<'EOF'
#!/bin/sh
echo "rc-pade v9.9.9"
EOF
chmod 0755 /build/bad/rc-pade
tar -czf /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS
rm -f /tmp/curl.log /tmp/coder.log`);

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "staged rc-pade validation failed",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect(
      (await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)).stdout.trim(),
    ).toBe(goodVersion);
  });

  it("rejects a staged candidate that prints the expected version but exits nonzero", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    const goodVersion = (
      await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)
    ).stdout.trim();

    await sh(`mkdir -p /build/bad
cat > /build/bad/rc-pade <<'EOF'
#!/bin/sh
if [ "$1" = "bind" ] && [ "$2" = "--help" ]; then
  echo "Usage of bind:"
  exit 0
fi
echo "rc-pade v0.1.0"
exit 1
EOF
chmod 0755 /build/bad/rc-pade
tar -czf /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS
rm -f /tmp/curl.log /tmp/coder.log`);

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "staged rc-pade validation failed",
    );
    expect(failed.stdout + failed.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect(
      (await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)).stdout.trim(),
    ).toBe(goodVersion);
  });

  it.each([
    ["Usage of bind:", 1],
    ["error: no such subcommand bind", 0],
  ])("rejects invalid bind help %s (exit %i)", async (help, status) => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    const goodVersion = (
      await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)
    ).stdout.trim();

    await sh(`mkdir -p /build/bad
cat > /build/bad/rc-pade <<'EOF'
#!/bin/sh
if [ "$1" = "bind" ] && [ "$2" = "--help" ]; then
  echo "${help}"
  exit ${status}
fi
echo "rc-pade v0.1.0"
EOF
chmod 0755 /build/bad/rc-pade
tar -czf /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS
rm -f /tmp/curl.log /tmp/coder.log`);

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "staged rc-pade validation failed",
    );
    expect(failed.stdout + failed.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect(
      (await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)).stdout.trim(),
    ).toBe(goodVersion);
  });

  it("rejects prefix and prerelease version strings that contain the expected release", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    const goodVersion = (
      await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)
    ).stdout.trim();

    for (const bogus of ["v0.1.00", "v0.1.0-rc.1"]) {
      await sh(`mkdir -p /build/bad
cat > /build/bad/rc-pade <<EOF
#!/bin/sh
if [ "\$1" = "bind" ] && [ "\$2" = "--help" ]; then
  echo "Usage of bind:"
  exit 0
fi
echo "rc-pade ${bogus}"
EOF
chmod 0755 /build/bad/rc-pade
tar -czf /fixtures/rc-pade-v0.1.0-linux-amd64.tar.gz -C /build/bad .
cd /fixtures && sha256sum rc-pade-*.tar.gz > SHA256SUMS
rm -f /tmp/curl.log /tmp/coder.log`);

      const failed = await run();
      expect(failed.exitCode).not.toBe(0);
      expect(failed.stdout + failed.stderr).toContain(
        "staged rc-pade validation failed",
      );
      expect(failed.stdout + failed.stderr).toContain(
        "sync_complete_skipped_after_failure",
      );
      expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
        `exp sync start ${SYNC_NAME}`,
      );
      expect(
        (await sh(`"$(readlink -f ${RC_PADE_BIN})" --version`)).stdout.trim(),
      ).toBe(goodVersion);
    }
  });

  it("reinstalls when a cached binary is damaged", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh(`printf '#!/bin/sh\\necho broken\\n' > ${MODULE_DIR}/releases/rc-pade-v0.1.0/rc-pade
chmod 0755 ${MODULE_DIR}/releases/rc-pade-v0.1.0/rc-pade
rm -f /tmp/curl.log /tmp/coder.log`);
    const recovered = await run();
    expect(recovered.exitCode).toBe(0);
    expect(recovered.stdout).toContain("cached install invalid or damaged");
    expect(recovered.stdout).toContain("installing rc-pade v0.1.0");
    expect((await sh(`"${RC_PADE_BIN}" --version`)).stdout.trim()).toContain(
      "v0.1.0",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("reinstalls when a cached binary prints the expected version but exits nonzero", async () => {
    const { run, sh } = await setup();
    expect((await run()).exitCode).toBe(0);
    await sh(`cat > ${MODULE_DIR}/releases/rc-pade-v0.1.0/rc-pade <<'EOF'
#!/bin/sh
if [ "$1" = "bind" ] && [ "$2" = "--help" ]; then
  echo "Usage of bind:"
  exit 0
fi
echo "rc-pade v0.1.0"
exit 1
EOF
chmod 0755 ${MODULE_DIR}/releases/rc-pade-v0.1.0/rc-pade
rm -f /tmp/curl.log /tmp/coder.log`);
    const recovered = await run();
    expect(recovered.exitCode).toBe(0);
    expect(recovered.stdout).toContain("cached install invalid or damaged");
    expect(recovered.stdout).toContain("installing rc-pade v0.1.0");
    const version = await sh(`"${RC_PADE_BIN}" --version`);
    expect(version.exitCode).toBe(0);
    expect(version.stdout.trim()).toContain("v0.1.0");
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("exposes outputs compatible with rc-pade-bindings inputs", async () => {
    const { state } = await setup();
    const scripts = state.outputs.scripts.value as string[];
    const command = state.outputs.rc_pade_command.value as string;
    expect(scripts.length).toBeGreaterThan(0);
    expect(scripts.every((name) => /^[A-Za-z0-9._-]+$/.test(name))).toBe(true);
    expect(command).toMatch(/^(~\/|\/)/);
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

  it("installs the published release for the container architecture", async () => {
    const response = await fetch(`${RELEASE_URL}/SHA256SUMS`);
    expect(response.ok).toBe(true);
    const sums = await response.text();
    expect(sums).toContain(`${AMD64_SHA}  rc-pade-v0.1.0-linux-amd64.tar.gz`);
    expect(sums).toContain(`${ARM64_SHA}  rc-pade-v0.1.0-linux-arm64.tar.gz`);

    const { run, sh } = await setup({}, { realNetwork: true });
    const result = await run();
    if (result.exitCode !== 0) {
      throw new Error(
        `published install failed (${result.exitCode}):\n${result.stdout}${result.stderr}`,
      );
    }
    expect(result.stdout).toContain("installing rc-pade v0.1.0");
    expect(result.stdout).toContain("rc_pade_help_bind=");
    const version = (await sh(`"${RC_PADE_BIN}" --version`)).stdout.trim();
    expect(version).toMatch(/v0\.1\.0/);
    expect((await sh(`"${RC_PADE_BIN}" bind --help`)).exitCode).toBe(0);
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
