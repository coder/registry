<!--
Use this template when the PR does not change what a module does: README,
docs, icons, examples or tests only. If you edit main.tf or a script, use
module-change.md instead.

Open this PR as a draft. Mark it "Ready for review" only when every box
below is checked. Maintainers review PRs that are ready for review.
-->

## Module update

**Path:** `registry/[namespace]/modules/[module-name]`
**Version:** `vX.Y.Z` → `vX.Y.Z`

### What changed and why

<!-- For example: fixed README examples, added a screenshot, new test case. -->

### Related issues

<!-- Link the issue or write "None". -->

### Checklist

- [ ] The PR does not change `main.tf` or any script
- [ ] I bumped the patch version with `.github/scripts/version-bump.sh patch`
- [ ] README examples match the module's current inputs
- [ ] `bun run fmt` passes
- [ ] An agent ran the [`module-scorecard`](https://github.com/coder/registry/blob/main/.agents/skills/module-scorecard/SKILL.md) skill on this module, and its report is below

### Scorecard

<!-- Paste the report from the module-scorecard skill. The exact score matters less than the loop: what it found, what you fixed, and what is left. -->
