/**
 * Posts Salesforce Code Analyzer results to a pull request.
 * Called from .github/workflows/salesforce-code-review.yml via actions/github-script.
 *
 * - Inline review comments: findings at or above SFCA_INLINE_MAX_SEVERITY that sit on a
 *   line the PR adds. Comments already posted on earlier pushes are not repeated.
 * - One summary comment, updated in place on each push: counts plus every finding that
 *   was not posted inline (lower severity, or on lines the PR didn't add).
 *
 * Advisory only: errors are logged as warnings and never fail the job.
 */
"use strict";

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const SUMMARY_MARKER = "<!-- salesforce-code-review:summary -->";
const FINGERPRINT_RE = /<!-- salesforce-code-review:fp=([a-f0-9]+) -->/;
const MAX_COMMENT_CHARS = 60000; // GitHub limit is 65536
const MAX_SUMMARY_ROWS = 150;

const SEVERITY = {
  1: { label: "Critical", icon: "🔴" },
  2: { label: "High", icon: "🟠" },
  3: { label: "Moderate", icon: "🟡" },
  4: { label: "Low", icon: "🔵" },
  5: { label: "Info", icon: "⚪" }
};

function intEnv(name, fallback) {
  const n = Number.parseInt(process.env[name] ?? "", 10);
  return Number.isNaN(n) ? fallback : n;
}

/** Code Analyzer paths are relative to the workspace, with OS separators. Normalise to repo paths. */
function toRepoPath(file, workspace) {
  const abs = path.resolve(workspace, file);
  return path.relative(workspace, abs).split(path.sep).join("/");
}

/** Line numbers (new side) that a unified-diff patch adds. */
function addedLines(patch) {
  const added = new Set();
  if (!patch) return added; // binary or very large files have no patch
  let line = 0;
  for (const text of patch.split("\n")) {
    const hunk = /^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@/.exec(text);
    if (hunk) {
      line = Number(hunk[1]);
      continue;
    }
    if (line === 0 || text === "" || text.startsWith("\\")) continue;
    if (text.startsWith("-")) continue;
    if (text.startsWith("+")) added.add(line);
    line++;
  }
  return added;
}

/** Tool problems (e.g. an engine failing to start) are reported as violations; separate them out. */
function isToolError(v) {
  return /EngineError$/.test(v.rule);
}

function normalise(v, workspace) {
  const loc =
    v.locations?.[v.primaryLocationIndex ?? 0] ?? v.locations?.[0] ?? {};
  return {
    rule: v.rule,
    engine: v.engine,
    severity: v.severity,
    message: (v.message || "").trim(),
    url: v.resources?.[0],
    path: loc.file ? toRepoPath(loc.file, workspace) : undefined,
    line: loc.startLine
  };
}

/** Stable across pushes even when line numbers shift: based on file, rule, message and the line's text. */
function fingerprint(f, workspace) {
  let source = "";
  try {
    source =
      fs.readFileSync(path.join(workspace, f.path), "utf8").split(/\r?\n/)[
        f.line - 1
      ] ?? "";
  } catch {
    // file unreadable: fall back to line number
    source = String(f.line);
  }
  return crypto
    .createHash("sha1")
    .update([f.path, f.engine, f.rule, f.message, source.trim()].join("\u0000"))
    .digest("hex")
    .slice(0, 16);
}

function ruleLabel(f) {
  return f.url
    ? `[\`${f.engine}/${f.rule}\`](${f.url})`
    : `\`${f.engine}/${f.rule}\``;
}

function inlineBody(f) {
  const s = SEVERITY[f.severity] ?? {
    label: `Severity ${f.severity}`,
    icon: "•"
  };
  return [
    `${s.icon} **${s.label}** · ${ruleLabel(f)}`,
    "",
    f.message,
    "",
    "<sub>Salesforce Code Analyzer · advisory, does not block merge</sub>",
    `<!-- salesforce-code-review:fp=${f.fp} -->`
  ].join("\n");
}

function escapeCell(text) {
  return String(text).replace(/\|/g, "\\|").replace(/\r?\n/g, " ");
}

function findingsTable(findings, repoUrl, sha) {
  const sorted = [...findings].sort(
    (a, b) =>
      a.severity - b.severity || a.path.localeCompare(b.path) || a.line - b.line
  );
  const rows = sorted.slice(0, MAX_SUMMARY_ROWS).map((f) => {
    const s = SEVERITY[f.severity] ?? { label: String(f.severity), icon: "" };
    const where = `[${f.path}:${f.line}](${repoUrl}/blob/${sha}/${encodeURI(f.path)}#L${f.line})`;
    return `| ${s.icon} ${s.label} | ${where} | ${f.onAddedLine ? "yes" : ""} | ${ruleLabel(f)} | ${escapeCell(f.message)} |`;
  });
  const out = [
    "| Severity | Location | Added in this PR | Rule | Message |",
    "|---|---|---|---|---|",
    ...rows
  ];
  if (sorted.length > MAX_SUMMARY_ROWS) {
    out.push(
      "",
      `…and ${sorted.length - MAX_SUMMARY_ROWS} more. Download the \`code-analyzer-results\` artifact from the workflow run for the full list.`
    );
  }
  return out.join("\n");
}

function buildSummary({
  all,
  inlineNew,
  inlineExisting,
  inlineOverflow,
  others,
  toolErrors,
  outcome,
  runUrl,
  repoUrl,
  sha,
  inlineMax
}) {
  const lines = [SUMMARY_MARKER, "## Salesforce Code Analyzer", ""];

  if (outcome && outcome !== "success") {
    lines.push(
      `> ⚠️ The analyzer step finished with outcome \`${outcome}\`, so results may be incomplete. See the [workflow run](${runUrl}).`,
      ""
    );
  }

  if (all.length === 0) {
    lines.push("✅ No findings in the changed files.");
  } else {
    const counts = Object.keys(SEVERITY).map(
      (k) => all.filter((f) => f.severity === Number(k)).length
    );
    lines.push(
      `**${all.length}** finding(s) in the files this PR changes.`,
      "",
      "| " +
        Object.values(SEVERITY)
          .map((s) => `${s.icon} ${s.label}`)
          .join(" | ") +
        " |",
      "|" + "---|".repeat(counts.length),
      "| " + counts.join(" | ") + " |",
      "",
      `- **Inline comments:** ${inlineNew.length} new, ${inlineExisting.length} already posted on earlier pushes` +
        (inlineOverflow.length
          ? `, ${inlineOverflow.length} more not posted (limit reached; listed below)`
          : "") +
        ".",
      `- Inline comments cover ${Object.entries(SEVERITY)
        .filter(([k]) => Number(k) <= inlineMax)
        .map(([, s]) => s.label)
        .join(
          "/"
        )} findings on lines this PR adds. Everything else is listed below.`
    );
    const rest = [...inlineOverflow, ...others];
    if (rest.length) {
      lines.push(
        "",
        `<details><summary>Other findings (${rest.length})</summary>`,
        "",
        findingsTable(rest, repoUrl, sha),
        "",
        "</details>"
      );
    }
  }

  if (toolErrors.length) {
    lines.push("", "<details><summary>⚠️ Analyzer warnings</summary>", "");
    // First line only: engine errors include full stack traces.
    for (const e of toolErrors)
      lines.push(
        `- \`${e.engine}/${e.rule}\`: ${escapeCell(e.message.split(/\r?\n/)[0].slice(0, 300))}`
      );
    lines.push("", "</details>");
  }

  lines.push(
    "",
    `<sub>Advisory only. This check never blocks merging. [Workflow run](${runUrl}) · commit ${sha.slice(0, 7)}</sub>`
  );

  let body = lines.join("\n");
  if (body.length > MAX_COMMENT_CHARS) {
    body =
      body.slice(0, MAX_COMMENT_CHARS) +
      `\n\n…truncated. See the [workflow run](${runUrl}) for the full results.`;
  }
  return body;
}

async function upsertSummary({ github, owner, repo, issue_number, body }) {
  const comments = await github.paginate(github.rest.issues.listComments, {
    owner,
    repo,
    issue_number,
    per_page: 100
  });
  const existing = comments.find((c) => c.body?.includes(SUMMARY_MARKER));
  if (existing) {
    await github.rest.issues.updateComment({
      owner,
      repo,
      comment_id: existing.id,
      body
    });
  } else {
    await github.rest.issues.createComment({ owner, repo, issue_number, body });
  }
}

async function postInline({
  github,
  core,
  owner,
  repo,
  pull_number,
  commit_id,
  comments
}) {
  if (!comments.length) return;
  try {
    await github.rest.pulls.createReview({
      owner,
      repo,
      pull_number,
      commit_id,
      event: "COMMENT",
      comments
    });
  } catch (err) {
    // One bad comment makes the whole review fail; retry one by one so the rest still post.
    core.warning(
      `Batch review failed (${err.message}); posting comments individually.`
    );
    for (const c of comments) {
      try {
        await github.rest.pulls.createReviewComment({
          owner,
          repo,
          pull_number,
          commit_id,
          ...c
        });
      } catch (e) {
        core.warning(`Could not comment on ${c.path}:${c.line}: ${e.message}`);
      }
    }
  }
}

async function main({ github, context, core }) {
  const workspace = process.env.GITHUB_WORKSPACE || process.cwd();
  const resultsFile = process.env.SFCA_RESULTS_FILE;
  const outcome = process.env.SFCA_ANALYZER_OUTCOME;
  const inlineMax = intEnv("SFCA_INLINE_MAX_SEVERITY", 3);
  const maxInline = intEnv("SFCA_MAX_INLINE_COMMENTS", 40);

  const pr = context.payload.pull_request;
  const { owner, repo } = context.repo;
  const pull_number = pr.number;
  const sha = pr.head.sha;
  const repoUrl = `${context.serverUrl}/${owner}/${repo}`;
  const runUrl = `${repoUrl}/actions/runs/${context.runId}`;

  let raw = [];
  if (resultsFile && fs.existsSync(resultsFile)) {
    raw = JSON.parse(fs.readFileSync(resultsFile, "utf8")).violations ?? [];
  } else {
    core.warning(`Results file not found: ${resultsFile}`);
  }

  const toolErrors = raw
    .filter(isToolError)
    .map((v) => normalise(v, workspace));
  const all = raw
    .filter((v) => !isToolError(v))
    .map((v) => normalise(v, workspace))
    .filter((f) => f.path && f.line);
  for (const f of all) f.fp = fingerprint(f, workspace);

  // Which lines does the PR add, per file?
  const prFiles = await github.paginate(github.rest.pulls.listFiles, {
    owner,
    repo,
    pull_number,
    per_page: 100
  });
  const added = new Map(prFiles.map((f) => [f.filename, addedLines(f.patch)]));

  const inlineCandidates = [];
  const others = [];
  for (const f of all) {
    f.onAddedLine = Boolean(added.get(f.path)?.has(f.line));
    if (f.severity <= inlineMax && f.onAddedLine) inlineCandidates.push(f);
    else others.push(f);
  }

  // Skip anything already commented on an earlier push.
  const reviewComments = await github.paginate(
    github.rest.pulls.listReviewComments,
    { owner, repo, pull_number, per_page: 100 }
  );
  const posted = new Set(
    reviewComments
      .map((c) => FINGERPRINT_RE.exec(c.body || "")?.[1])
      .filter(Boolean)
  );
  const inlineExisting = inlineCandidates.filter((f) => posted.has(f.fp));
  const fresh = inlineCandidates
    .filter((f) => !posted.has(f.fp))
    .sort(
      (a, b) =>
        a.severity - b.severity ||
        a.path.localeCompare(b.path) ||
        a.line - b.line
    );
  // Same finding twice on one line (e.g. two rules report identically) -> one comment.
  const seen = new Set();
  const unique = fresh.filter((f) => (seen.has(f.fp) ? false : seen.add(f.fp)));
  const inlineNew = unique.slice(0, maxInline);
  const inlineOverflow = unique.slice(maxInline);

  await postInline({
    github,
    core,
    owner,
    repo,
    pull_number,
    commit_id: sha,
    comments: inlineNew.map((f) => ({
      path: f.path,
      line: f.line,
      side: "RIGHT",
      body: inlineBody(f)
    }))
  });

  const body = buildSummary({
    all,
    inlineNew,
    inlineExisting,
    inlineOverflow,
    others,
    toolErrors,
    outcome,
    runUrl,
    repoUrl,
    sha,
    inlineMax
  });
  await upsertSummary({ github, owner, repo, issue_number: pull_number, body });
  await core.summary.addRaw(body.replace(SUMMARY_MARKER, "")).write();

  core.info(
    `Findings: ${all.length}; inline new: ${inlineNew.length}; already posted: ${inlineExisting.length}; overflow: ${inlineOverflow.length}; summary-only: ${others.length}`
  );
}

module.exports = async function run(args) {
  try {
    await main(args);
  } catch (err) {
    // Most common cause: PRs from forks get a read-only token and can't be commented on.
    args.core.warning(
      `Salesforce code review could not post results: ${err.message}`
    );
  }
};

// Exposed for local testing.
module.exports._internal = {
  addedLines,
  toRepoPath,
  normalise,
  fingerprint,
  buildSummary,
  isToolError,
  main
};
