import { describe, expect, it } from "bun:test";
import { readableStreamToText, spawn } from "bun";
import { chmod, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  runTerraformApply,
  runTerraformInit,
  testRequiredVariables,
} from "~test";

const allowedDesktopEnvs = ["xfce", "kde", "gnome", "lxde", "lxqt"] as const;
type AllowedDesktopEnv = (typeof allowedDesktopEnvs)[number];

type TestVariables = Readonly<{
  agent_id: string;
  desktop_environment: AllowedDesktopEnv;
  port?: string;
  kasm_version?: string;
}>;

type Platform = Readonly<{
  distro: string;
  codename?: string;
  distroVersion?: string;
  arch: string;
  fedoraCodename?: string;
}>;

type PackageNameCase = Readonly<{
  label: string;
  platform: Platform;
  version: string;
  expected: string;
}>;

/**
 * Extracts a block from run.sh, which is a Terraform template: `$${VAR}`
 * escapes a shell expansion, and `${VAR}` is substituted at plan time. Failing
 * loudly here is intentional, so a refactor of run.sh cannot silently stop
 * these assertions from covering the naming logic.
 */
const extractFromRunScript = (
  source: string,
  pattern: RegExp,
  optional = false,
): string => {
  const match = source.match(pattern);
  if (!match) {
    if (optional) {
      return "";
    }
    throw new Error(
      `Could not find ${pattern} in run.sh. Update this test if run.sh was restructured.`,
    );
  }
  return match[0];
};

/**
 * Renders run.sh the way `templatefile` does: `${VAR}` is substituted at plan
 * time and `$${VAR}` is an escaped shell expansion. Substituting the version
 * instead of exporting it keeps the harness honest: any runtime `$KASM_VERSION`
 * reference left behind by mistake then fails under `set -u`, which is exactly
 * the class of bug these cases are meant to catch.
 */
const renderRunScript = (source: string, version: string): string =>
  source.replace(/(?<!\$)\$\{KASM_VERSION\}/g, version).replaceAll("$${", "${");

/**
 * Runs the release package naming block from run.sh for the given platform and
 * version, and returns the asset name it would download. The install functions
 * are stubbed, so nothing is downloaded and nothing is installed.
 */
const packageNameFor = async (
  platform: Platform,
  version: string,
): Promise<{ name: string; exitCode: number; stderr: string }> => {
  const source = renderRunScript(
    await readFile(`${import.meta.dir}/run.sh`, "utf8"),
    version,
  );
  const harness = [
    "set -euo pipefail",
    'error() { printf "%s\\n" "$*" >&2; exit 1; }',
    extractFromRunScript(
      source,
      /^version_ge\(\) \{[\s\S]*?^\}$/m,
      // Older revisions of run.sh had no comparator at all; the naming block
      // still runs, so the assertions report the names it would have used.
      true,
    ),
    'install_deb() { echo "${1##*/}"; }',
    'install_rpm() { echo "${1##*/}"; }',
    'install_apk() { echo "${1##*/}"; }',
    'install_alpine() { echo "${1##*/}"; }',
    `base_url="https://example.invalid/v${version}"`,
    extractFromRunScript(source, /^ {2}case \$distro in\n[\s\S]*?^ {2}esac$/m),
  ].join("\n");

  // The rendered script must not rely on a runtime KASM_VERSION at all (it is a
  // Terraform plan-time value), so drop any inherited one rather than letting a
  // developer's shell mask the regression these cases exist to catch.
  const env: Record<string, string | undefined> = {
    ...process.env,
    distro: platform.distro,
    codename: platform.codename ?? "",
    distro_version: platform.distroVersion ?? "",
    arch: platform.arch,
    fedora_codename: platform.fedoraCodename ?? "",
  };
  delete env.KASM_VERSION;

  const proc = spawn(["bash", "-c", harness], {
    env,
    stderr: "pipe",
    stdout: "pipe",
  });
  const [stdout, stderr] = await Promise.all([
    readableStreamToText(proc.stdout),
    readableStreamToText(proc.stderr),
  ]);
  return { name: stdout.trim(), exitCode: await proc.exited, stderr };
};

/**
 * Runs the distro detection block from run.sh against the given os-release
 * contents, under the same `set -u` the real script uses.
 */
const detectPlatform = async (
  osRelease: string,
): Promise<{ stdout: string; exitCode: number; stderr: string }> => {
  const source = renderRunScript(
    await readFile(`${import.meta.dir}/run.sh`, "utf8"),
    "1.5.2",
  );
  const dir = await mkdtemp(join(tmpdir(), "kasmvnc-os-release-"));
  const osReleasePath = join(dir, "os-release");
  await writeFile(osReleasePath, osRelease);
  try {
    const harness = [
      "set -eo pipefail",
      `source "${osReleasePath}"`,
      extractFromRunScript(
        source,
        /^set -u$[\s\S]*?^echo "Detected Architecture: \$arch"$/m,
      ),
    ].join("\n");
    const proc = spawn(["bash", "-c", harness], {
      stderr: "pipe",
      stdout: "pipe",
    });
    const [stdout, stderr] = await Promise.all([
      readableStreamToText(proc.stdout),
      readableStreamToText(proc.stderr),
    ]);
    return { stdout, exitCode: await proc.exited, stderr };
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
};

/**
 * Runs check_installed and kasm_server_command from run.sh with a PATH that
 * holds only stubs for the given commands, to mimic what each KasmVNC package
 * installs.
 */
const detectInstall = async (
  commands: ReadonlyArray<string>,
): Promise<{ installed: boolean; server: string }> => {
  const source = await readFile(`${import.meta.dir}/run.sh`, "utf8");
  const dir = await mkdtemp(join(tmpdir(), "kasmvnc-path-"));
  try {
    for (const command of commands) {
      const stub = join(dir, command);
      await writeFile(stub, "#!/bin/sh\n");
      await chmod(stub, 0o755);
    }
    const harness = [
      extractFromRunScript(source, /^check_installed\(\) \{[\s\S]*?^\}$/m),
      extractFromRunScript(source, /^kasm_server_command\(\) \{[\s\S]*?^\}$/m),
      "if check_installed > /dev/null; then echo installed; else echo missing; fi",
      "kasm_server_command",
    ].join("\n");
    const bash = Bun.which("bash");
    if (!bash) {
      throw new Error("bash is required to run these tests");
    }
    const proc = spawn([bash, "-c", harness], {
      env: { PATH: dir },
      stdout: "pipe",
    });
    const [installed, server] = (await readableStreamToText(proc.stdout))
      .trim()
      .split("\n");
    await proc.exited;
    return { installed: installed === "installed", server };
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
};

/**
 * Runs install_rpm from run.sh with dnf, sudo and the download stubbed, and
 * returns the package manager command it would run.
 */
const rpmInstallCommand = async (): Promise<string> => {
  const source = renderRunScript(
    await readFile(`${import.meta.dir}/run.sh`, "utf8"),
    "1.5.2",
  );
  const dir = await mkdtemp(join(tmpdir(), "kasmvnc-dnf-"));
  try {
    const dnf = join(dir, "dnf");
    await writeFile(dnf, "#!/bin/sh\n");
    await chmod(dnf, 0o755);
    const harness = [
      extractFromRunScript(source, /^install_rpm\(\) \{[\s\S]*?^\}$/m),
      "download_file() { :; }",
      'sudo() { echo "$*"; }',
      "rm() { :; }",
      "install_rpm https://example.invalid/kasmvncserver.rpm",
    ].join("\n");
    const bash = Bun.which("bash");
    if (!bash) {
      throw new Error("bash is required to run these tests");
    }
    const proc = spawn([bash, "-c", harness], {
      env: { PATH: dir },
      stdout: "pipe",
    });
    const stdout = await readableStreamToText(proc.stdout);
    await proc.exited;
    return stdout.trim();
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
};

// KasmVNC has renamed its release assets twice since this module was written:
// the distro prefix was added to deb assets in 1.5.1, Fedora switched from
// release names (fedora_forty) to major versions (fedora_42) in 1.5.0, and
// Alpine replaced its tarball with an apk package in 1.4.0. Every row below is
// a name that exists on the releases page, so a failure here means a workspace
// would 404 while installing.
const packageNameCases: ReadonlyArray<PackageNameCase> = [
  {
    label: "ubuntu deb before the 1.5.1 rename",
    platform: {
      distro: "ubuntu",
      codename: "noble",
      distroVersion: "24.04",
      arch: "amd64",
    },
    version: "1.5.0",
    expected: "kasmvncserver_noble_1.5.0_amd64.deb",
  },
  {
    label: "ubuntu deb after the 1.5.1 rename",
    platform: {
      distro: "ubuntu",
      codename: "noble",
      distroVersion: "24.04",
      arch: "amd64",
    },
    version: "1.5.1",
    expected: "kasmvncserver_ubuntu_noble_1.5.1_amd64.deb",
  },
  {
    label: "debian deb on arm64",
    platform: {
      distro: "debian",
      codename: "bookworm",
      distroVersion: "12",
      arch: "arm64",
    },
    version: "1.5.2",
    expected: "kasmvncserver_debian_bookworm_1.5.2_arm64.deb",
  },
  {
    label: "kali deb keeps the distro in its codename",
    platform: {
      distro: "kali",
      codename: "kali-rolling",
      distroVersion: "2025.1",
      arch: "amd64",
    },
    version: "1.5.2",
    expected: "kasmvncserver_kali_kali-rolling_1.5.2_amd64.deb",
  },
  {
    label: "oracle rpm uses the major version",
    platform: { distro: "oracle", distroVersion: "8.9", arch: "x86_64" },
    version: "1.5.2",
    expected: "kasmvncserver_oracle_8_1.5.2_x86_64.rpm",
  },
  {
    label: "opensuse leap rpm uses the major version",
    platform: { distro: "opensuse", distroVersion: "15.6", arch: "x86_64" },
    version: "1.5.2",
    expected: "kasmvncserver_opensuse_15_1.5.2_x86_64.rpm",
  },
  {
    label: "fedora rpm before 1.5.0 uses the release name",
    platform: {
      distro: "fedora",
      distroVersion: "40",
      arch: "x86_64",
      fedoraCodename: "forty",
    },
    version: "1.4.0",
    expected: "kasmvncserver_fedora_forty_1.4.0_x86_64.rpm",
  },
  {
    label: "fedora rpm from 1.5.0 uses the major version",
    platform: {
      distro: "fedora",
      distroVersion: "42",
      arch: "x86_64",
      fedoraCodename: "fortytwo",
    },
    version: "1.5.0",
    expected: "kasmvncserver_fedora_42_1.5.0_x86_64.rpm",
  },
  {
    label: "alpine 3.20 tarball before 1.4.0",
    platform: { distro: "alpine", distroVersion: "3.20.0", arch: "x86_64" },
    version: "1.3.2",
    expected: "kasmvnc.alpine_320_x86_64.tgz",
  },
  {
    label: "alpine apk from 1.4.0",
    platform: { distro: "alpine", distroVersion: "3.21.0", arch: "x86_64" },
    version: "1.4.0",
    expected: "kasmvncserver_alpine_321_1.4.0_x86_64.apk",
  },
  {
    label: "alpine apk on 3.22 arm64",
    platform: { distro: "alpine", distroVersion: "3.22.1", arch: "aarch64" },
    version: "1.5.2",
    expected: "kasmvncserver_alpine_322_1.5.2_aarch64.apk",
  },
];

describe("Kasm VNC", async () => {
  await runTerraformInit(import.meta.dir);
  testRequiredVariables<TestVariables>(import.meta.dir, {
    agent_id: "foo",
    desktop_environment: "gnome",
  });

  it("Successfully installs for all expected Kasm desktop versions", async () => {
    for (const v of allowedDesktopEnvs) {
      const applyWithEnv = () => {
        runTerraformApply<TestVariables>(import.meta.dir, {
          agent_id: "foo",
          desktop_environment: v,
        });
      };

      expect(applyWithEnv).not.toThrow();
    }
  });

  describe("release package name", () => {
    for (const testCase of packageNameCases) {
      it(testCase.label, async () => {
        const result = await packageNameFor(
          testCase.platform,
          testCase.version,
        );

        // A non-zero exit means the rendered script references something that
        // only exists as a Terraform placeholder (e.g. an unset KASM_VERSION
        // under `set -u`), so the assertion below would be meaningless.
        if (result.exitCode !== 0) {
          throw new Error(
            `run.sh exited ${result.exitCode} for ${testCase.label}: ${result.stderr.trim()}`,
          );
        }

        expect(result.name).toBe(testCase.expected);
      });
    }

    it("rejects a kasm_version that is not X.Y.Z", async () => {
      const result = await packageNameFor(
        {
          distro: "ubuntu",
          codename: "noble",
          distroVersion: "24.04",
          arch: "amd64",
        },
        "1.5",
      );

      expect(result.exitCode).not.toBe(0);
      expect(result.stderr).toContain("Unsupported kasm_version");
    });
  });

  describe("distro detection", () => {
    it("tolerates an os-release without VERSION_CODENAME", async () => {
      const result = await detectPlatform(
        'NAME="Oracle Linux Server"\nID="ol"\nID_LIKE="fedora"\nVERSION_ID="9.5"\n',
      );

      expect(result.stderr).toBe("");
      expect(result.exitCode).toBe(0);
      expect(result.stdout).toContain("Detected Distribution: oracle");
      expect(result.stdout).toMatch(/^Detected Version: 9$/m);
    });

    it("reads VERSION_CODENAME when it is defined", async () => {
      const result = await detectPlatform(
        'NAME="Ubuntu"\nID=ubuntu\nVERSION_ID="24.04"\nVERSION_CODENAME=noble\n',
      );

      expect(result.exitCode).toBe(0);
      expect(result.stdout).toContain("Detected Codename: noble");
    });

    // ID and ID_LIKE as each distro ships them in /etc/os-release.
    const rhelFamily = [
      { name: "RHEL 9", id: "rhel", like: "fedora", version: "9.5" },
      {
        name: "Rocky Linux 9",
        id: "rocky",
        like: "rhel centos fedora",
        version: "9.5",
      },
      {
        name: "AlmaLinux 9",
        id: "almalinux",
        like: "rhel centos fedora",
        version: "9.5",
      },
      {
        name: "CentOS Stream 9",
        id: "centos",
        like: "rhel fedora",
        version: "9",
      },
      {
        name: "Rocky Linux 8",
        id: "rocky",
        like: "rhel centos fedora",
        version: "8.10",
      },
    ];
    for (const os of rhelFamily) {
      it(`uses the Oracle Linux package on ${os.name}`, async () => {
        const result = await detectPlatform(
          `ID="${os.id}"\nID_LIKE="${os.like}"\nVERSION_ID="${os.version}"\n`,
        );

        expect(result.exitCode).toBe(0);
        expect(result.stdout).toContain("Detected Distribution: oracle");
        expect(result.stdout).toMatch(
          new RegExp(`^Detected Version: ${os.version.split(".")[0]}$`, "m"),
        );
      });
    }
  });

  describe("installed KasmVNC", () => {
    it("starts kasmvncserver from a deb or apk install", async () => {
      expect(
        await detectInstall(["kasmvncserver", "kasmvncpasswd", "vncserver"]),
      ).toEqual({ installed: true, server: "kasmvncserver" });
    });

    it("starts vncserver from an rpm install", async () => {
      expect(await detectInstall(["vncserver", "kasmvncpasswd"])).toEqual({
        installed: true,
        server: "vncserver",
      });
    });

    it("does not mistake another VNC server for KasmVNC", async () => {
      expect((await detectInstall(["vncserver", "vncpasswd"])).installed).toBe(
        false,
      );
    });

    it("installs the rpm with a dnf command that dnf5 accepts", async () => {
      expect(await rpmInstallCommand()).toBe(
        "dnf install -y /tmp/kasmvncserver.rpm",
      );
    });
  });
});
