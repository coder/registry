<!--
Use this template when the PR changes what a module does: main.tf,
scripts, inputs, outputs, or the default version of the tool it installs.
For README, icon, example or test changes only, use module-update.md.

Open this PR as a draft. Mark it "Ready for review" only when every box
below is checked. Maintainers review PRs that are ready for review.
-->

## Module change

**Path:** `registry/[namespace]/modules/[module-name]`
**Version:** `vX.Y.Z` → `vX.Y.Z`
**Breaking change:** [ ] Yes [ ] No

### What changed and why

<!-- What the module does differently now, and why. -->

### Related issues

<!-- Link the issue or write "None". -->

### Checklist

- [ ] I bumped the version with `.github/scripts/version-bump.sh patch|minor|major` (major for a breaking change)
- [ ] New inputs have defaults, so existing templates keep working
- [ ] Tests cover the change, including a plan with only the default inputs
- [ ] `terraform test` passes in the module directory
- [ ] `bun run fmt` and `bun run check` pass
- [ ] An agent ran the [`module-scorecard`](https://github.com/coder/registry/blob/main/.agents/skills/module-scorecard/SKILL.md) skill on this module, and its report is below
- [ ] I used the changed module in a real Coder workspace and attached a screenshot, video or log below

### Scorecard

<!-- Paste the report from the module-scorecard skill. The exact score matters less than the loop: what it found, what you fixed, and what is left. -->

### Proof it works

<!-- Screenshot, video or log from a Coder workspace. -->

### AI assistance

<!-- Did you use AI tools to write this PR? If yes, which ones and for what? -->
