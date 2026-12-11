<!--
Open this PR as a draft. Mark it "Ready for review" only when every box
below is checked. Maintainers review PRs that are ready for review.
-->

## New template

**Path:** `registry/[namespace]/templates/[template-name]`

### What it does

<!-- The platform the template targets and what a workspace includes. -->

### Related issues

<!-- Link the issue or write "None". -->

### Checklist

- [ ] I searched the registry and open PRs, and no template already does this
- [ ] The template has `main.tf` and `README.md` with frontmatter
- [ ] Modules from the registry are pinned to a version
- [ ] The template has no hardcoded secrets, and secret inputs are `sensitive = true`
- [ ] The README icon exists, and a new namespace has an avatar in `.images/`
- [ ] `bun run fmt` passes
- [ ] I pushed the template with `coder templates push`, created a workspace from it, and attached a screenshot or video below

### Proof it works

<!-- Screenshot or video of a workspace built from the template. -->

### AI assistance

<!-- Did you use AI tools to write this PR? If yes, which ones and for what? -->
