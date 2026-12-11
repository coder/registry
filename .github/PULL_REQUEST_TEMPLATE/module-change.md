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
- [ ] I ran the scorecard (`bun run scorecard [namespace]/[module-name]`) and pasted the summary below
- [ ] I used the changed module in a real Coder workspace and attached a screenshot, video or log below

### Scorecard

<details><summary>Scorecard summary</summary>

<!-- Paste the summary table and the overall score. -->

</details>

### Proof it works

<!-- Screenshot, video or log from a Coder workspace. -->

### AI assistance

<!-- Did you use AI tools to write this PR? If yes, which ones and for what? -->
