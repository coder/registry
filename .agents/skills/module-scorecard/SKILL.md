---
name: module-scorecard
description: Scores a Coder Registry module against SCORECARD.md in this skill, fixes the gaps it can, scores again, and writes a report for the PR. Use before marking any module PR (new module or module update) ready for review.
---

# Module Scorecard

The [scorecard](SCORECARD.md) grades a module's docs, inputs, credential handling, restricted-environment readiness and tests. Run this loop on every module you add or change, before the PR is marked ready for review.

The exact score matters less than the loop: score, fix, score again, and say what is left. Maintainers may score the module again in CI.

Use a model with at least Claude Haiku 5.5 capabilities.

## Steps

1. **Read the rubric.** Read [`SCORECARD.md`](SCORECARD.md) and [`scoring-rules.md`](scoring-rules.md) in full. The rubric defines the criteria, points and tracks; the rules are the calibration and output format the CI scorer uses, so a local score matches it.
2. **Read the module.** Read every file in `registry/<namespace>/modules/<module-name>/`: `main.tf`, `README.md`, scripts, templates and tests. Check that images the README references exist.
3. **Pick the track.** Agent, IDE or Utility, as the rubric defines. Skip modules whose README says not to use them directly.
4. **Score it.** Give each criterion 0, half or full points, with one line of evidence (a file and what it shows). Leave out criteria marked _if applicable_ when they do not apply, and normalize as the rubric says. Use the rubric's output format: the summary table, then the per-criterion tables.
5. **Fix the gaps.** Fix every gap that fits the scope of the PR. Most gaps are docs: an example for each configuration mode, a section that lists the endpoints the module contacts, `sensitive = true` on secret inputs, a way to skip the download when the tool is already in the image. Do not add features the PR is not about only to raise the score. Run the module's tests again after any change to `main.tf` or a script.
6. **Score it again.** Repeat steps 4 and 5 until the gaps that are left are out of scope or cannot be fixed.
7. **Write the report.** Put it in the PR's "Scorecard results" section:

```md
**Model:** <model name>
**Track:** <track>
**Overall:** <first score> → <final score> / 100

**Fixed:**

- <criterion>: <what you changed>

**Not fixed:**

- <criterion>: <why>

<details><summary>Final scorecard</summary>

<summary table and per-criterion tables>

</details>
```

## Rules

- Score only from the files. Do not give points for behavior the README does not document.
- Be strict. The rubric is calibrated so that half points mean partial or under-documented support.
- Do not edit `SCORECARD.md`, `scoring-rules.md` or the scoring scripts in a module PR. Change them in their own PR.
