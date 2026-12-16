// Labels open pull requests with whose turn it is, and closes PRs that wait
// on their author for too long.
//
// A PR is waiting on its author when the latest comment or review from someone
// other than the author is newer than the author's latest comment, review,
// push, or move between draft and ready for review. Only feedback from users
// with triage access or higher counts, so drive-by comments cannot start the
// clock. Bots, automation accounts such as
// coder-workflows, and slash commands such as
// /scorecard are ignored, and an approval does not count as waiting on the
// author.
//
// Every open PR gets at most one of these labels:
//
// - on-hold: set by a person. The bot removes the other labels and leaves the
//   PR alone until on-hold is removed.
// - Draft PRs get no turn label.
// - waiting-for-author: a reviewer is waiting on the author.
// - waiting-for-maintainer: everything else, such as a new PR, a PR where the
//   author replied or pushed, or an approved PR that is not merged.
//
// - Waiting on the author for DAYS_BEFORE_STALE days: also add stale.
// - Drafts, and PRs from authors with triage access or higher, also get stale
//   after DAYS_BEFORE_STALE days without author activity, even when waiting
//   on a maintainer: only the author can move a draft forward, and
//   maintainers can move their own PRs forward.
// - Still stale DAYS_BEFORE_CLOSE days after that: comment and close.
// - The author comments, reviews, pushes, or moves the PR between draft and
//   ready for review: remove stale.
//
// Bot PRs are skipped. Set PR_NUMBER to check one PR, or PR_HEAD_SHA to check
// the open PR whose head is that commit, or leave both empty to
// check all open PRs, oldest first. At most OPERATIONS_PER_RUN label, comment,
// or close actions are taken per run. Set DRY_RUN=true to only log actions.

const DAY_MS = 24 * 60 * 60 * 1000;

// Automation that posts as a regular user account. Its comments are not
// feedback the author has to answer.
const AUTOMATION_USERS = new Set(["coder-workflows"]);

const isBot = (user) =>
  !user ||
  user.type === "Bot" ||
  user.login.endsWith("[bot]") ||
  AUTOMATION_USERS.has(user.login.toLowerCase());

const toTime = (value) => (value ? Date.parse(value) : 0);

const isSlashCommand = (body) => (body ?? "").trimStart().startsWith("/");

// Returns whether a user has triage access or higher, caching results across
// PRs. Users without a repository role get read access on public repositories.
async function canTriage({ github, owner, repo, login, cache }) {
  if (!cache.has(login)) {
    cache.set(
      login,
      github.rest.repos
        .getCollaboratorPermissionLevel({ owner, repo, username: login })
        .then(({ data }) => data.user?.permissions?.triage === true)
        .catch((error) => {
          if (error.status === 404) {
            return false;
          }
          throw error;
        }),
    );
  }
  return cache.get(login);
}

async function getActivity({
  github,
  owner,
  repo,
  pr,
  staleLabel,
  permissionCache,
}) {
  const author = pr.user.login;
  const activity = {
    lastAuthorAt: 0,
    lastOtherAt: 0,
    lastOtherIsApproval: false,
    staleLabeledAt: 0,
  };

  // Feedback from anyone other than the author, filtered by access below.
  const others = [];
  const record = (user, time, isApproval = false) => {
    const at = toTime(time);
    if (!at || isBot(user)) {
      return;
    }
    if (user.login === author) {
      activity.lastAuthorAt = Math.max(activity.lastAuthorAt, at);
    } else {
      others.push({ login: user.login, at, isApproval });
    }
  };

  const timeline = await github.paginate(
    github.rest.issues.listEventsForTimeline,
    { owner, repo, issue_number: pr.number, per_page: 100 },
  );
  for (const event of timeline) {
    switch (event.event) {
      case "commented":
        if (!isSlashCommand(event.body)) {
          record(event.user ?? event.actor, event.created_at);
        }
        break;
      case "reviewed": {
        const state = (event.state ?? "").toLowerCase();
        if (state !== "pending") {
          record(event.user, event.submitted_at, state === "approved");
        }
        break;
      }
      case "line-commented":
        for (const comment of event.comments ?? []) {
          record(comment.user, comment.created_at);
        }
        break;
      // Force pushes and moves between draft and ready for review count only
      // when the author does them.
      case "head_ref_force_pushed":
      case "convert_to_draft":
      case "ready_for_review":
        if (event.actor?.login === author) {
          record(event.actor, event.created_at);
        }
        break;
      case "labeled":
        if (event.label?.name === staleLabel) {
          activity.staleLabeledAt = Math.max(
            activity.staleLabeledAt,
            toTime(event.created_at),
          );
        }
        break;
    }
  }

  // The latest feedback from a user with triage access or higher decides
  // whether the PR is waiting on its author.
  others.sort((a, b) => b.at - a.at);
  for (const other of others) {
    const login = other.login;
    if (
      await canTriage({ github, owner, repo, login, cache: permissionCache })
    ) {
      activity.lastOtherAt = other.at;
      activity.lastOtherIsApproval = other.isApproval;
      break;
    }
  }

  // Pushes count as author activity. Merge commits from "Update branch" are
  // attributed to whoever clicked it, so they only count for the author.
  const commits = await github.paginate(github.rest.pulls.listCommits, {
    owner,
    repo,
    pull_number: pr.number,
    per_page: 100,
  });
  const authorCommits = commits.filter(
    (commit) =>
      commit.author?.login === author || commit.committer?.login === author,
  );
  const lastAuthorCommit = authorCommits.at(-1);
  if (lastAuthorCommit) {
    // The commit date is when the commit was made, not when it was pushed, so
    // an old local commit pushed today would look old. A push creates check
    // suites for its head commit, so use the earliest one as the push time.
    const { data } = await github.rest.checks.listSuitesForRef({
      owner,
      repo,
      ref: lastAuthorCommit.sha,
      per_page: 100,
    });
    const suiteTimes = data.check_suites
      .map((suite) => toTime(suite.created_at))
      .filter(Boolean);
    const pushedAt = suiteTimes.length
      ? Math.min(...suiteTimes)
      : toTime(lastAuthorCommit.commit?.committer?.date);
    activity.lastAuthorAt = Math.max(activity.lastAuthorAt, pushedAt);
  }

  return activity;
}

const LABELS = {
  stale: {
    color: "ededed",
    description: "Waiting on the author; closes automatically if no reply",
  },
  waitingForAuthor: {
    color: "fbca04",
    description: "A reviewer is waiting on the PR author",
  },
  waitingForMaintainer: {
    color: "0e8a16",
    description: "The PR author is waiting on a maintainer",
  },
  onHold: {
    color: "5319e7",
    description: "Paused on purpose; turn labels and stale checks are skipped",
  },
};

async function ensureLabel({ github, owner, repo, name, spec, dryRun, core }) {
  try {
    await github.rest.issues.getLabel({ owner, repo, name });
  } catch (error) {
    if (error.status !== 404) {
      throw error;
    }
    const verb = dryRun ? "[dry run] Would create" : "Creating";
    core.info(`${verb} label "${name}"`);
    if (!dryRun) {
      await github.rest.issues.createLabel({ owner, repo, name, ...spec });
    }
  }
}

module.exports = async ({ github, context, core }) => {
  const { owner, repo } = context.repo;
  const names = {
    stale: process.env.STALE_LABEL || "stale",
    waitingForAuthor:
      process.env.WAITING_FOR_AUTHOR_LABEL || "waiting-for-author",
    waitingForMaintainer:
      process.env.WAITING_FOR_MAINTAINER_LABEL || "waiting-for-maintainer",
    onHold: process.env.ON_HOLD_LABEL || "on-hold",
  };
  const daysBeforeStale = Number(process.env.DAYS_BEFORE_STALE || 7);
  const daysBeforeClose = Number(process.env.DAYS_BEFORE_CLOSE || 3);
  const operationsPerRun = Number(process.env.OPERATIONS_PER_RUN || 60);
  const prNumber = Number(process.env.PR_NUMBER || 0);
  const prHeadSha = process.env.PR_HEAD_SHA || "";
  const dryRun = process.env.DRY_RUN === "true";
  const now = Date.now();
  let operations = 0;
  const permissionCache = new Map();

  const act = async (description, fn) => {
    operations++;
    core.info(`${dryRun ? "[dry run] Would " : ""}${description}`);
    if (!dryRun) {
      await fn();
    }
  };

  for (const [key, spec] of Object.entries(LABELS)) {
    await ensureLabel({
      github,
      owner,
      repo,
      name: names[key],
      spec,
      dryRun,
      core,
    });
  }

  let prs;
  if (prNumber) {
    const { data } = await github.rest.pulls.get({
      owner,
      repo,
      pull_number: prNumber,
    });
    prs = data.state === "open" ? [data] : [];
  } else {
    prs = await github.paginate(github.rest.pulls.list, {
      owner,
      repo,
      state: "open",
      sort: "created",
      direction: "asc",
      per_page: 100,
    });
    // A workflow_run event names the PR's head commit, not the PR: GitHub
    // leaves its pull_requests list empty for fork PRs.
    if (prHeadSha) {
      prs = prs.filter((pr) => pr.head.sha === prHeadSha);
    }
  }
  core.info(`Checking ${prs.length} open PRs`);

  for (const pr of prs) {
    if (operations >= operationsPerRun) {
      core.info(`Reached ${operationsPerRun} operations; stopping early`);
      break;
    }

    // Bot PRs, such as Dependabot or Blink, have no author to wait on.
    if (isBot(pr.user)) {
      continue;
    }

    const issue = { owner, repo, issue_number: pr.number };
    const current = new Set(pr.labels.map((label) => label.name));
    // Labels this script manages that the PR should have. on-hold is set by
    // people, so it is never added or removed here.
    const managed = [
      names.stale,
      names.waitingForAuthor,
      names.waitingForMaintainer,
    ];
    const wanted = new Set();
    let close = false;

    // Maintainers can move their own PRs forward, and only the author can move
    // a draft forward, so these go stale when the author has been inactive,
    // whoever's turn it is.
    const byMaintainer =
      !current.has(names.onHold) &&
      (await canTriage({
        github,
        owner,
        repo,
        login: pr.user.login,
        cache: permissionCache,
      }));

    if (current.has(names.onHold)) {
      // Paused: no turn label and no stale clock.
    } else {
      const activity = await getActivity({
        github,
        owner,
        repo,
        pr,
        staleLabel: names.stale,
        permissionCache,
      });
      const waitingOnAuthor =
        activity.lastOtherAt > activity.lastAuthorAt &&
        !activity.lastOtherIsApproval;
      // Drafts are not ready for review, so they get no turn label.
      if (!pr.draft) {
        wanted.add(
          waitingOnAuthor ? names.waitingForAuthor : names.waitingForMaintainer,
        );
      }

      // The stale clock starts when a reviewer starts waiting on the author,
      // or at the author's last activity for drafts and maintainer PRs.
      let staleSince = 0;
      if (waitingOnAuthor) {
        staleSince = activity.lastOtherAt;
      } else if (byMaintainer || pr.draft) {
        staleSince = Math.max(activity.lastAuthorAt, toTime(pr.created_at));
      }

      if (staleSince) {
        // If the label event is missing, never close based on unknown timing.
        const labeledAt = activity.staleLabeledAt || now;
        if (current.has(names.stale) && activity.lastAuthorAt <= labeledAt) {
          wanted.add(names.stale);
          if (now - labeledAt >= daysBeforeClose * DAY_MS) {
            close = true;
          }
        } else if (now - staleSince >= daysBeforeStale * DAY_MS) {
          wanted.add(names.stale);
        }
      }
    }

    if (close) {
      const days = daysBeforeStale + daysBeforeClose;
      await act(`comment on and close #${pr.number}`, async () => {
        await github.rest.issues.createComment({
          ...issue,
          body: `Closing because this PR had no activity from its author for ${days} days. Push or reply, then reopen it.`,
        });
        await github.rest.pulls.update({
          owner,
          repo,
          pull_number: pr.number,
          state: "closed",
        });
      });
      continue;
    }

    const toAdd = managed.filter(
      (name) => wanted.has(name) && !current.has(name),
    );
    if (toAdd.length) {
      await act(`add ${toAdd.join(", ")} to #${pr.number}`, () =>
        github.rest.issues.addLabels({ ...issue, labels: toAdd }),
      );
    }
    for (const name of managed) {
      if (current.has(name) && !wanted.has(name)) {
        await act(`remove ${name} from #${pr.number}`, () =>
          github.rest.issues.removeLabel({ ...issue, name }),
        );
      }
    }
  }

  core.info(`Done after ${operations} operations`);
};
