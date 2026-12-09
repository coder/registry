This repository holds Terraform modules and templates for Coder. Users add them to their templates, and the scripts run inside every workspace that uses them. Also check for these issues:

- Secrets in variables, outputs, or logs: a token, password, or key that has no `sensitive = true`, is printed by a script, or is written to a file other users can read.
- Shell injection in `coder_script`, `coder_app`, and `templatefile` scripts: a Terraform variable or a user parameter put into a shell command without quotes or escaping.
- Unsafe installs: `curl | sh` or a download over plain HTTP, or a binary or script downloaded with no checksum or signature check when the upstream publishes one.
- Network exposure: an app or port shared with `share = "public"`, or a service that listens on `0.0.0.0` with no authentication.
- Too much privilege: `sudo`, a privileged container, or a mounted Docker socket that the module does not need.
- Changes to `.github/workflows`: new secrets, wider `permissions`, `pull_request_target`, or PR text (title, body, branch name) used directly in a `run:` step.
