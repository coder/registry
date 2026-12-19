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
  extractCoderEnvVars,
  findResourceInstance,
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
  "https://github.com/Paymos-labs/paymos-cli/releases/download/v1.0.0";
const SYNC_NAME = "paymos-labs-paymos-cli-install";
const PAYMOS_BIN = "/root/.local/bin/paymos";
const MODULE_DIR = "/root/.coder-modules/paymos-labs/paymos-cli";
const AMD64_SHA =
  "1884d2839e55fa5ca98319ebc7335200bb54670014ac850d32a086328f92323e";
const ARM64_SHA =
  "b4f6819ef548f2664a3a5b6a626920ab4fa223be0cb3afdc5fb63a039c22594f";

const requiredVars = {
  agent_id: "test-agent-id",
};

const CODER_STUB = `#!/bin/sh
[ "$1 $2" = "exp sync" ] || exit 1
case "$3" in start|complete) ;; *) exit 1 ;; esac
[ "$4" = "${SYNC_NAME}" ] || exit 1
echo "$@" >> /tmp/coder.log
`;

const CURL_STUB = `#!/bin/sh
out=""
url=""
while [ $# -gt 0 ]; do
  case "$1" in
    --) shift; url="$1"; break ;;
    -o) out="$2"; shift 2 ;;
    --retry|--connect-timeout|--max-time|--proto|--proto-redir) shift 2 ;;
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

const buildFixtureScript = (version: string) => `mkdir -p /fixtures
for arch in amd64 arm64; do
  dir="/build/${version}/$arch"
  mkdir -p "$dir"
  cat > "$dir/paymos" <<'EOF'
#!/bin/sh
if [ "$1" = "--version" ] || [ "$1" = "version" ]; then
  echo "paymos ${version}"
  exit 0
fi
echo "paymos mock usage"
EOF
  chmod 0755 "$dir/paymos"
  tar -czf "/fixtures/paymos-cli_${version}_linux_$arch.tar.gz" -C "$dir" paymos
done
cd /fixtures && sha256sum paymos-cli_*.tar.gz > SHA256SUMS.txt
`;

const parseFixtureSums = (sumsText: string, version: string) => {
  const map: Record<string, string> = {};
  for (const line of sumsText.trim().split("\n")) {
    const parts = line.trim().split(/\s+/);
    if (parts.length >= 2) {
      map[parts[1]] = parts[0];
    }
  }
  return {
    amd64: map[`paymos-cli_${version}_linux_amd64.tar.gz`] ?? "",
    arm64: map[`paymos-cli_${version}_linux_arm64.tar.gz`] ?? "",
  };
};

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
  options: {
    realNetwork?: boolean;
    fixtureVersion?: string;
    autoPinFixtures?: boolean;
  } = {},
) => {
  const id = await runContainer(IMAGE);
  cleanupFunctions.push(() => removeContainer(id));

  const writeFile = (filePath: string, content: string, mode: string) =>
    `echo '${Buffer.from(content).toString("base64")}' | base64 -d > ${filePath} && chmod ${mode} ${filePath}`;

  const sh = (cmd: string) => execContainer(id, ["sh", "-c", cmd]);

  const prepCommands = [
    "mkdir -p /stubs",
    writeFile("/stubs/coder", CODER_STUB, "0755"),
  ];

  const fixtureVersion = options.fixtureVersion ?? "1.2.3";
  if (!options.realNetwork) {
    prepCommands.push(
      writeFile("/stubs/curl", CURL_STUB, "0755"),
      writeFile("/stubs/uname", UNAME_STUB, "0755"),
      buildFixtureScript(fixtureVersion),
    );
  }

  const prep = await sh(prepCommands.join(" && "));
  expect(prep.exitCode).toBe(0);

  const resolvedVars: Record<string, string> = { ...requiredVars, ...vars };
  if (!options.realNetwork && options.autoPinFixtures) {
    const sumsRes = await sh("cat /fixtures/SHA256SUMS.txt");
    expect(sumsRes.exitCode).toBe(0);
    const sums = parseFixtureSums(sumsRes.stdout, fixtureVersion);
    if (!resolvedVars["sha256_linux_amd64"]) {
      resolvedVars["sha256_linux_amd64"] = sums.amd64;
    }
    if (!resolvedVars["sha256_linux_arm64"]) {
      resolvedVars["sha256_linux_arm64"] = sums.arm64;
    }
  }

  const state = await runTerraformApply(import.meta.dir, resolvedVars);
  const instance = findResourceInstance(state, "coder_script", "paymos_cli");
  const coderEnvVars = extractCoderEnvVars(state);

  const installScriptRes = await sh(
    writeFile("/tmp/run.sh", instance.script, "0755"),
  );
  expect(installScriptRes.exitCode).toBe(0);

  const run = (env: Record<string, string> = {}) => {
    const prefix = Object.entries(env)
      .map(([k, v]) => `${k}='${v.replace(/'/g, "'\\''")}'`)
      .join(" ");
    const pathValue = options.realNetwork
      ? "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/stubs"
      : STUB_PATH;
    return sh(`PATH='${pathValue}' ${prefix} /tmp/run.sh`);
  };

  return { id, state, instance, coderEnvVars, sh, run };
};

describe("paymos-cli", () => {
  beforeAll(async () => {
    await runTerraformInit(import.meta.dir);
  });

  testRequiredVariables(import.meta.dir, requiredVars);

  it("exports PAYMOS_BASE_URL defaulting to https://api.paymos.io", async () => {
    const state = await runTerraformApply(import.meta.dir, requiredVars);
    const envVars = extractCoderEnvVars(state);
    expect(envVars["PAYMOS_BASE_URL"]).toBe("https://api.paymos.io");
  });

  it("installs a checksum-verified release and reuses cache", async () => {
    const { run, sh } = await setup(
      {
        paymos_cli_version: "1.2.3",
        download_base_url: "https://mirror.internal.example.com/paymos",
      },
      { autoPinFixtures: true },
    );

    const first = await run();
    expect(first.exitCode).toBe(0);
    expect(first.stdout).toContain("verified SHA-256");
    expect(first.stdout).toContain("version_output=paymos 1.2.3");
    expect((await sh(`"${PAYMOS_BIN}" --version`)).stdout.trim()).toBe(
      "paymos 1.2.3",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
    expect((await sh(`test -s ${MODULE_DIR}/logs/install.log`)).exitCode).toBe(
      0,
    );

    await sh("rm -f /tmp/curl.log /tmp/coder.log");
    const second = await run();
    expect(second.exitCode).toBe(0);
    expect(second.stdout).toContain("already installed from verified cache");
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
  });

  it("supports aarch64 workspaces and tilde install_dir paths", async () => {
    const { run, sh } = await setup(
      {
        paymos_cli_version: "1.2.3",
        install_dir: "~/.local/bin",
        download_base_url: "https://mirror.internal.example.com/paymos",
      },
      { autoPinFixtures: true },
    );

    const res = await run({ FAKE_UNAME_M: "aarch64" });
    expect(res.exitCode).toBe(0);
    expect(res.stdout).toContain("linux/arm64");
    expect((await sh("cat /tmp/curl.log")).stdout).toContain(
      "paymos-cli_1.2.3_linux_arm64.tar.gz",
    );
    expect((await sh("cat /root/.profile")).stdout).toContain(
      'export PATH="$HOME/.local/bin:$PATH"',
    );
  });

  it("reinstalls when a cached binary is tampered on disk", async () => {
    const { run, sh } = await setup(
      {
        paymos_cli_version: "1.2.3",
      },
      { autoPinFixtures: true },
    );

    expect((await run()).exitCode).toBe(0);
    await sh(
      `printf '# tampered\\n' >> ${MODULE_DIR}/releases/paymos-cli-1.2.3/paymos && rm -f /tmp/curl.log /tmp/coder.log`,
    );

    const recovered = await run();
    expect(recovered.exitCode).toBe(0);
    expect(recovered.stdout).toContain("cached install invalid or damaged");
    expect(recovered.stdout).toContain("verified SHA-256");
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("fails closed when no pinned SHA-256 digest is configured", async () => {
    const { run, sh } = await setup({
      paymos_cli_version: "1.2.3",
    });

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "no pinned SHA-256 digest configured",
    );
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
  });

  it("fails closed on SHA-256 checksum mismatch", async () => {
    const { run, sh } = await setup(
      {
        paymos_cli_version: "1.2.3",
      },
      { autoPinFixtures: true },
    );

    await sh(
      "printf 'tampered' >> /fixtures/paymos-cli_1.2.3_linux_amd64.tar.gz",
    );

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "SHA-256 checksum mismatch",
    );
    expect(failed.stdout + failed.stderr).toContain(
      "sync_complete_skipped_after_failure",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
    expect((await sh(`test -e ${PAYMOS_BIN}`)).exitCode).not.toBe(0);
  });

  it("fails closed when SHA256SUMS.txt disagrees with pinned digest", async () => {
    const { run, sh } = await setup({
      paymos_cli_version: "1.2.3",
      sha256_linux_amd64:
        "0000000000000000000000000000000000000000000000000000000000000000",
    });

    const failed = await run();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "does not match pinned digest",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
  });

  it("fails closed when staged binary reports wrong version", async () => {
    const id = await runContainer(IMAGE);
    cleanupFunctions.push(() => removeContainer(id));
    const sh = (cmd: string) => execContainer(id, ["sh", "-c", cmd]);

    const writeFile = (filePath: string, content: string, mode: string) =>
      `echo '${Buffer.from(content).toString("base64")}' | base64 -d > ${filePath} && chmod ${mode} ${filePath}`;

    const prep = await sh(
      [
        "mkdir -p /stubs /fixtures /build/bad",
        writeFile("/stubs/coder", CODER_STUB, "0755"),
        writeFile("/stubs/curl", CURL_STUB, "0755"),
        writeFile("/stubs/uname", UNAME_STUB, "0755"),
        `cat > /build/bad/paymos <<'EOF'
#!/bin/sh
echo "paymos 1.2.30"
EOF`,
        "chmod 0755 /build/bad/paymos",
        "tar -czf /fixtures/paymos-cli_1.2.3_linux_amd64.tar.gz -C /build/bad paymos",
        "cd /fixtures && sha256sum paymos-cli_*.tar.gz > SHA256SUMS.txt",
      ].join(" && "),
    );
    expect(prep.exitCode).toBe(0);

    const sumsRes = await sh("cat /fixtures/SHA256SUMS.txt");
    const badSha = parseFixtureSums(sumsRes.stdout, "1.2.3").amd64;
    const state = await runTerraformApply(import.meta.dir, {
      ...requiredVars,
      paymos_cli_version: "1.2.3",
      sha256_linux_amd64: badSha,
    });
    const instance = findResourceInstance(state, "coder_script", "paymos_cli");
    await sh(writeFile("/tmp/run.sh", instance.script, "0755"));

    const failed = await sh(`PATH='${STUB_PATH}' /tmp/run.sh`);
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "staged paymos version mismatch",
    );
    expect((await sh("cat /tmp/coder.log")).stdout.trim()).toBe(
      `exp sync start ${SYNC_NAME}`,
    );
  });

  it("rejects unsupported architectures before downloading", async () => {
    const { run, sh } = await setup(
      {
        paymos_cli_version: "1.2.3",
      },
      { autoPinFixtures: true },
    );

    const failed = await run({ FAKE_UNAME_M: "riscv64" });
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stdout + failed.stderr).toContain(
      "unsupported workspace architecture: riscv64",
    );
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
  });

  it("supports bring-your-own binary mode without downloading", async () => {
    const { run, sh } = await setup({
      install_paymos: "false",
      paymos_bin: "/opt/paymos/bin/paymos",
    });

    await sh(`mkdir -p /opt/paymos/bin
cat > /opt/paymos/bin/paymos <<'EOF'
#!/bin/sh
echo "paymos 1.0.0"
EOF
chmod 0755 /opt/paymos/bin/paymos`);

    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("bring-your-own binary mode");
    expect((await sh("test -e /tmp/curl.log")).exitCode).not.toBe(0);
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("installs the live v1.0.0 release and verifies digests", async () => {
    const sums = await (await fetch(`${RELEASE_URL}/SHA256SUMS.txt`)).text();
    expect(sums).toContain(`${AMD64_SHA}  paymos-cli_1.0.0_linux_amd64.tar.gz`);
    expect(sums).toContain(`${ARM64_SHA}  paymos-cli_1.0.0_linux_arm64.tar.gz`);

    const { run, sh } = await setup({}, { realNetwork: true });
    const installTools = await sh(
      "DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null 2>&1 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ca-certificates curl >/dev/null 2>&1",
    );
    expect(installTools.exitCode).toBe(0);

    const result = await run();
    expect(result.exitCode).toBe(0);
    expect(result.stdout).toContain("verified SHA-256");
    expect((await sh(`"${PAYMOS_BIN}" --version`)).stdout.trim()).toBe(
      "paymos 1.0.0",
    );
    expect((await sh(`"${PAYMOS_BIN}" --help`)).exitCode).toBe(0);
    expect((await sh("cat /tmp/coder.log")).stdout.trim().split("\n")).toEqual([
      `exp sync start ${SYNC_NAME}`,
      `exp sync complete ${SYNC_NAME}`,
    ]);
  });

  it("keeps credential material out of state and installer script", async () => {
    const state = await runTerraformApply(import.meta.dir, requiredVars);
    const instance = findResourceInstance(state, "coder_script", "paymos_cli");
    const credentialPattern =
      /PAYMOS_API_KEY|PAYMOS_API_SECRET|PAYMOS_WEBHOOK_SECRET|pk_live_|sk_live_|whsec_/i;
    expect(instance.script).not.toMatch(credentialPattern);

    const checkValues = (value: unknown): void => {
      if (typeof value === "string") {
        expect(value).not.toMatch(credentialPattern);
      } else if (Array.isArray(value)) {
        value.forEach(checkValues);
      } else if (value && typeof value === "object") {
        Object.values(value).forEach(checkValues);
      }
    };

    for (const resource of state.resources) {
      for (const inst of resource.instances) {
        checkValues(inst.attributes);
      }
    }
    checkValues(state.outputs);
  });
});
