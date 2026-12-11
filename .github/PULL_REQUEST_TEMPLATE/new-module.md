<!--
Open this PR as a draft. Mark it "Ready for review" only when every box
below is checked. Maintainers review PRs that are ready for review.
-->

## New module

**Path:** `registry/[namespace]/modules/[module-name]`

### What it does

<!-- What the module installs or runs, and who it is for. -->

### Related issues

<!-- Link the issue or write "None". -->

### Checklist

- [ ] I searched the registry and open PRs, and no module already does this
- [ ] The module has `main.tf`, `README.md` with frontmatter, and at least one `.tftest.hcl` file
- [ ] If the module runs scripts, it has a `main.test.ts` that runs them
- [ ] Scripts use [`coder-utils`](https://github.com/coder/registry/tree/main/registry/coder/modules/coder-utils) and the data layout in [AGENTS.md](https://github.com/coder/registry/blob/main/AGENTS.md)
- [ ] Inputs that hold secrets have `sensitive = true`
- [ ] The README icon exists, and a new namespace has an avatar in `.images/`
- [ ] `terraform test` passes in the module directory
- [ ] `bun run fmt` and `bun run check` pass
- [ ] An agent ran the [`module-scorecard`](https://github.com/coder/registry/blob/main/.agents/skills/module-scorecard/SKILL.md) skill on this module, and its report is below
- [ ] I used the module in a real Coder workspace and attached a screenshot or video below

### Scorecard

<!-- Paste the report from the module-scorecard skill. The exact score matters less than the loop: what it found, what you fixed, and what is left. -->

### Proof it works

<!-- Screenshot or video of the module running in a Coder workspace. -->

### AI assistance

<!-- Did you use AI tools to write this PR? If yes, which ones and for what? -->
