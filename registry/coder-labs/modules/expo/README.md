---
display_name: Expo
description: Run Expo's Metro dev server in a workspace and test the app on phones, the web, and Expo Simulators cloud devices.
icon: ../../../../.icons/expo.svg
verified: false
tags: [expo, react-native, mobile, ios, android, eas]
---

# Expo

Develop [Expo](https://expo.dev) and React Native apps in a Coder workspace.
The module serves Metro through a Coder app URL, so Expo Go on a phone, a development build, or an [Expo Simulators](https://docs.expo.dev/eas/simulators/introduction/) cloud iOS Simulator or Android Emulator can load the app from the workspace.
It also installs [EAS CLI](https://docs.expo.dev/eas/cli/), the `coder-expo` helper, and Expo's agent skills, so AI agents in the workspace can drive a cloud simulator.

![A cloud iOS Simulator running an Expo app from a Coder workspace](../../.images/expo-simulator.png)

```tf
module "expo" {
  source   = "registry.coder.com/coder-labs/expo/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id
  workdir  = "/home/coder/app"
}
```

Prerequisites:

- Node.js and npm in the workspace image.
- A [wildcard access URL](https://coder.com/docs/admin/setup#wildcard-access-url) on the deployment for the default `coder` connection. Without one, use the `tunnel` connection.
- For [Expo Simulators](#expo-simulators) only: a paid [EAS plan](https://expo.dev/pricing), an [Expo access token](https://docs.expo.dev/accounts/programmatic-access/), and a project linked to EAS with [`eas init`](https://docs.expo.dev/eas/cli/#eas-init).

## How devices reach Metro

Metro runs inside the workspace, but a phone or a cloud simulator fetches the JavaScript bundle over the internet.
`metro_connection` picks the route:

- `coder` (default) points Expo at the module's Coder app URL, for example `https://expo--main--myws--alice.coder.example.com`.
  This requires a [wildcard access URL](https://coder.com/docs/admin/setup#wildcard-access-url).
  Traffic stays on your Coder deployment, and the app's `share` level controls who can load the bundle.
- `tunnel` uses Expo's tunnel (`expo start --tunnel`). In Expo SDK 58 and later, this needs an Expo login or `EXPO_TOKEN`.
  The tunnel URL is public and unauthenticated while it runs.
- `local` leaves Metro on `localhost`. Use it with `coder port-forward` and a simulator on your own computer.

Expo Go and cloud simulators fetch the bundle without a Coder session, so they need `share = "public"` with the `coder` connection.
With `owner` or `authenticated`, only browsers signed in to Coder can open the app URL, which is enough for the web preview.

```tf
module "expo" {
  source      = "registry.coder.com/coder-labs/expo/coder"
  version     = "0.1.0"
  agent_id    = coder_agent.main.id
  workdir     = "/home/coder/app"
  share       = "public"
  start_metro = true
}
```

> [!WARNING]
> A public Metro URL exposes the whole Metro dev server, not only the JavaScript bundle, to anyone who has the URL. That includes source maps with your source code and Metro's debugging endpoints.
> Use `share = "public"` for projects without secrets in the bundle or the workspace, and see [Sandbox agents](https://coder.com/docs/templates/extending-templates/sandbox-agents) to isolate a workspace's network access and secrets.

To keep Metro private and load the app in a simulator on your own computer, use the `local` connection and forward Metro's port with `coder port-forward <workspace> --tcp 8081`:

```tf
module "expo" {
  source           = "registry.coder.com/coder-labs/expo/coder"
  version          = "0.1.0"
  agent_id         = coder_agent.main.id
  workdir          = "/home/coder/app"
  metro_connection = "local"
}
```

The **Expo** button on the workspace page opens a terminal that runs `coder-expo connect`:

- When Metro is running, it shows QR codes for Expo Go and, if the project uses `expo-dev-client`, for development builds. Then it follows the Metro log.
- When Metro is not running, it starts Metro in that terminal with Expo's interactive interface and QR code.

With `start_metro = true`, Metro starts in the background when the workspace starts, and its log is at `~/.coder-modules/coder-labs/expo/logs/metro.log`. The start script waits up to 5 minutes for the project's `package.json`, but not for its dependencies: if `expo` is not installed in `node_modules` by then, install the dependencies and run `coder-expo start`.
Devices load the app through a hidden Coder app with the slug `expo`, because Metro answers browsers with its raw manifest.

On a deployment without a wildcard access URL, or when devices can't reach your Coder deployment, use Expo's tunnel and give the workspace an Expo token:

```tf
module "expo" {
  source           = "registry.coder.com/coder-labs/expo/coder"
  version          = "0.1.0"
  agent_id         = coder_agent.main.id
  workdir          = "/home/coder/app"
  metro_connection = "tunnel"
  expo_token       = var.expo_token
}
```

## The coder-expo helper

`coder-expo` wraps `npx expo start` with the right port and connection, and prints the URLs that clients need:

```sh
coder-expo start          # start Metro for the configured connection
coder-expo connect        # show QR codes for devices and follow the Metro log
coder-expo url            # https://expo--main--myws--alice.coder.example.com
coder-expo expo-go-url    # exps://expo--main--myws--alice.coder.example.com
coder-expo dev-client-url # myapp://expo-development-client/?url=https%3A%2F%2Fexpo--...
eval "$(coder-expo env)"  # export EXPO_PACKAGER_PROXY_URL for your own expo commands
```

## Expo Simulators

[Expo Simulators](https://expo.dev/services/simulators) runs iOS Simulators and Android Emulators in Expo's cloud and streams them to a browser, so you can test iOS apps from a Linux workspace.
It requires a paid EAS plan.

Pass an [Expo access token](https://expo.dev/settings/access-tokens) so `eas` works without a browser login:

```tf
variable "expo_token" {
  type      = string
  sensitive = true
}

module "expo" {
  source     = "registry.coder.com/coder-labs/expo/coder"
  version    = "0.1.0"
  agent_id   = coder_agent.main.id
  workdir    = "/home/coder/app"
  expo_token = var.expo_token
}
```

You can also leave `expo_token` empty and store the token as a [user secret](https://coder.com/docs/workspaces/user-secrets) with the `EXPO_TOKEN` environment variable.

### Simulator buttons

Set `simulators` to add **iOS Simulator** and **Android Simulator** buttons to the workspace page:

![The Expo, iOS Simulator, and Android Simulator buttons on the workspace page](../../.images/expo-workspace-apps.png)

```tf
module "expo" {
  source      = "registry.coder.com/coder-labs/expo/coder"
  version     = "0.1.0"
  agent_id    = coder_agent.main.id
  workdir     = "/home/coder/app"
  share       = "public"
  start_metro = true
  expo_token  = var.expo_token
  simulators  = ["ios", "android"]
}
```

A button starts an Expo Simulators session, opens the project in Expo Go, and shows the live device in the page.
Opening the button again returns to the running session.
The page has **Stop** and **Restart** controls. Reloading the page never starts a new session.

Sessions use the EAS plan's simulator minutes until they stop, so the module stops a session when:

- No simulator page has been open for `simulator_unviewed_timeout_minutes` (2), for example after you close its tab. A page in a background tab still counts as open.
- The workspace stops. Stop scripts only run when the template gives the workspace time to shut down, for example `destroy_grace_seconds = 120` on a `docker_container` or `termination_grace_period_seconds` on a Kubernetes pod. Without it, sessions run until one of the other limits.
- Expo Simulators sees no activity for `simulator_max_idle_minutes` (10), or the session reaches `simulator_max_duration_minutes` (30).

The module tags each session with the workspace ID and agent name. When the workspace starts, it stops tagged sessions it no longer tracks, such as sessions left running after the home directory was reset.

Before it starts a session, the page checks that Metro is running and that devices can reach it without signing in to Coder, and explains what to change when they can't.
The project in `workdir` must be linked to an EAS project. Run `eas init` once to add `extra.eas.projectId` to the app config.
The buttons are always private to the workspace owner, because the embedded preview controls the device.

### From the command line

For a project without custom native code, open it in Expo Go on a cloud iOS Simulator:

```sh
eas simulator:start --platform ios --expo-go \
  --open-url "$(coder-expo expo-go-url)" --max-duration-minutes 30
```

To load a development build instead, open the dev client link. `BUILD_ID` is the ID of an iOS simulator build with `developmentClient: true`:

```sh
eas simulator:start --platform ios --build-id "$BUILD_ID" \
  --open-url "$(coder-expo dev-client-url)"
```

The simulator runs in Expo's cloud, so it must reach Metro over the internet.
With the `coder` connection, that requires `share = "public"` and a Coder deployment that is reachable from the internet.
Otherwise, use the `tunnel` connection.

The module installs the `eas-simulator` skill from [expo/skills](https://github.com/expo/skills) for Coder Agents (`~/.coder/skills`), Claude Code (`~/.claude/skills`), and agents that read `~/.agents/skills`.
With the skill, an agent can start a session, drive the app, and return screenshots.
Set `agent_skills` to install other Expo skills, or to `[]` to skip them.

By default, the module installs the latest `eas-cli` from npm and the skills from the `main` branch of `expo/skills`, so a change upstream changes what the agents run and what the skills tell them to do.
To review updates before they reach workspaces, pin a version of EAS CLI and a commit of the skills:

```tf
module "expo" {
  source                   = "registry.coder.com/coder-labs/expo/coder"
  version                  = "0.1.0"
  agent_id                 = coder_agent.main.id
  workdir                  = "/home/coder/app"
  eas_cli_version          = "28.5.0"
  agent_skills_archive_url = "https://codeload.github.com/expo/skills/tar.gz/759923e0f388dbdab41d014a47fbf87a74bf6621"
}
```

The `eas` CLI writes the session token to `.env.eas-simulator` in the project, so the module adds that file to the repository's `.git/info/exclude`.

## Restricted networks

The module runs as the workspace user and needs no root access.
When npm's global prefix isn't writable, it installs EAS CLI under `~/.coder-modules/coder-labs/expo/npm-global` and links `eas` onto the agent's `PATH`.

The module and the tools it starts contact these endpoints:

- At install: the npm registry for `eas-cli` (`registry.npmjs.org`, or `npm_registry`), and `codeload.github.com` for the skills archive (or `agent_skills_archive_url`).
- At runtime: `npx expo start` may fetch the `expo` package from npm when the project has none installed, `eas` calls `api.expo.dev`, and the `tunnel` connection uses Expo's tunnel service.
- For Expo Simulators: `eas` calls `api.expo.dev` to start and stop sessions, and the browser streams the device from `*.simulator.exposession.com`.

For an air-gapped deployment, bake EAS CLI into the image and set `install_eas_cli = false`, set `agent_skills = []` or point `agent_skills_archive_url` at an internal copy, and use the `coder` or `local` connection.
Expo Simulators and Expo's tunnel need internet access.

```tf
module "expo" {
  source                   = "registry.coder.com/coder-labs/expo/coder"
  version                  = "0.1.0"
  agent_id                 = coder_agent.main.id
  workdir                  = "/home/coder/app"
  install_eas_cli          = false
  agent_skills_archive_url = "https://artifacts.example.com/expo/skills-main.tar.gz"
}
```

## Troubleshooting

Install and start logs are in `~/.coder-modules/coder-labs/expo/logs/`.

- `coder-expo url` fails with "needs a wildcard access URL": the deployment has no wildcard access URL. Set one, or use `metro_connection = "tunnel"`.
- Expo Go can't load the app: set `share = "public"`, and check that the phone can reach your Coder deployment.
