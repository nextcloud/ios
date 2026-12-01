// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

// Helpers shared by the issue triage workflows (issue-triage.md and issue-triage-verify.md), loaded through
// actions/github-script with `require('./.github/scripts/issue-triage.cjs')`.

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

// Issues a human escalated, the agent already closed, or that are kept for new contributors are never touched.
const blockingLabels = ['human escalated', 'closed by agent', 'good first issue'];

const sleep = seconds => new Promise(resolve => setTimeout(resolve, seconds * 1000));

// GitHub's secondary rate limit answers 403 with a retry-after header; wait and try again.
const retrying = async (core, request) => {
  for (let attempt = 1; ; attempt += 1) {
    try {
      return await request();
    } catch (error) {
      if (error.status !== 403 || !/secondary rate limit/i.test(error.message) || attempt === 5) throw error;

      const wait = Number(error.response?.headers?.['retry-after']) || 60;

      core.warning(`Secondary rate limit; retrying in ${wait} seconds`);
      await sleep(wait);
    }
  }
};

// Findings of earlier runs, kept in the newest "issue-triage-state" artifact; both workflows read and write it.
// Only runs on this repository's master count: other branches and forks could upload an artifact of that name.
const loadState = async ({ github, core, owner, repo, dir }) => {
  const { data: { artifacts } } = await retrying(core, () => github.rest.actions.listArtifactsForRepo({ owner, repo, name: 'issue-triage-state', per_page: 100 }));

  const latest = artifacts
    .filter(artifact => !artifact.expired && artifact.workflow_run?.head_branch === 'master' && artifact.workflow_run.head_repository_id === artifact.workflow_run.repository_id)
    .sort((a, b) => Date.parse(b.created_at) - Date.parse(a.created_at))[0];

  if (!latest) {
    if (artifacts.length) core.warning('Earlier findings have expired; every issue is checked again.');

    return {};
  }

  const { data } = await retrying(core, () => github.rest.actions.downloadArtifact({ owner, repo, artifact_id: latest.id, archive_format: 'zip' }));
  const zip = path.join(dir, 'state.zip');

  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(zip, Buffer.from(data));
  execFileSync('unzip', ['-o', zip, 'state.json', '-d', dir]);

  return JSON.parse(fs.readFileSync(path.join(dir, 'state.json'), 'utf8'));
};

// Issue text for the agents: markup stripped and whitespace collapsed.
const clean = text => (text ?? '')
  .replace(/\r/g, '')
  .replace(/<!--[\s\S]*?-->/g, '')
  .replace(/!\[[^\]]*\]\([^)]*\)|<img\b[^>]*>/gi, '[image]')
  // Only the scripts may write these markers.
  .replace(/\[(team|reporter)\]/gi, '($1)')
  .replace(/[ \t]+/g, ' ')
  .replace(/ ?\n ?/g, '\n')
  .replace(/\n{3,}/g, '\n\n')
  .trim();

// Never splits an emoji: jq rejects the whole file on a lone surrogate.
const cut = (text, length) => text.length > length ? `${text.slice(0, length).toWellFormed()}…` : text;

const trusted = url => /^https:\/\/github\.com\/nextcloud\//.test(url);

// Comments derive from untrusted issue content: keep only links into the nextcloud org, drop images and all HTML.
const sanitize = text => String(text ?? '')
  // An unclosed comment would hide everything after it, the footer included.
  .replace(/<!--[\s\S]*?(?:-->|$)/g, '')
  .replace(/<\/?[A-Za-z][^>]*>/g, '')
  .replace(/!\[[^\]]*\]\([^)]*\)/g, '')
  // Link targets such as `//host` or entity-encoded URLs are not caught by the plain URL rule below.
  .replace(/\]\(\s*<?([^)\s>]*)[^)]*\)/g, (link, target) => (trusted(target) ? link : '] (link removed)'))
  .replace(/^[ \t]*\[[^\]]+\]:[ \t]*<?(\S*?)>?(?:[ \t].*)?$/gm, (definition, target) => (trusted(target) ? definition : ''))
  .replace(/(?:https?:\/\/|www\.)[^\s)\]>]+/gi, url => (trusted(url) ? url : '(link removed)'))
  .replace(/@(?=[A-Za-z0-9])/g, '@​')
  .trim()
  .slice(0, 4000);

// GitHub answers a deleted, transferred or converted issue with a NOT_FOUND error.
const notFound = error => (error?.errors ?? []).some(item => item.type === 'NOT_FOUND');

// Logins with triage access or more; a failed lookup counts as no access.
const maintainers = async ({ github, core, owner, repo, logins }) => {
  const team = new Set();

  for (const login of logins) {
    try {
      const { data } = await retrying(core, () => github.rest.repos.getCollaboratorPermissionLevel({ owner, repo, username: login }));

      if (['admin', 'maintain', 'write', 'triage'].includes(data.role_name) || ['admin', 'write'].includes(data.permission)) {
        team.add(login);
      }
    } catch {
      // Treated as not a maintainer.
    }
  }

  return team;
};

const issueQuery = `query($owner: String!, $repo: String!, $number: Int!) {
  repository(owner: $owner, name: $repo) {
    issueOrPullRequest(number: $number) {
      __typename
      ... on Issue {
        state
        labels(first: 30) { nodes { name } }
        reopenedEvents: timelineItems(itemTypes: [REOPENED_EVENT]) { totalCount }
        comments(last: 20) { nodes { createdAt body author { login __typename } } }
      }
    }
  }
}`;

const askMarker = 'Posted by the [issue triage agent]';

// Checks right before posting `body` on an issue. Returns null when it may be posted, otherwise why not:
// `lookup` (try again later), `blocked` (never post), `asked` (an ask was posted before), `commented` (a person
// replied after `since`) or `link`.
const checkIssue = async ({ github, core, owner, repo, number, body, since, action }) => {
  let issue;

  try {
    const result = await retrying(core, () => github.graphql(issueQuery, { owner, repo, number }));

    issue = result.repository.issueOrPullRequest;
  } catch (error) {
    if (notFound(error)) return { kind: 'blocked', reason: 'the issue no longer exists here' };

    core.warning(`Looking up #${number} failed: ${error.message}`);

    return { kind: 'lookup', reason: 'lookup failed' };
  }

  const blocked = issue?.__typename !== 'Issue' ||
    issue.state !== 'OPEN' ||
    issue.reopenedEvents.totalCount > 0 ||
    issue.labels.nodes.some(label => blockingLabels.includes(label.name.toLowerCase()));

  if (blocked) return { kind: 'blocked', reason: 'escalated, reopened before, or no longer open' };

  // Also catches asks whose record was lost with an expired findings artifact.
  if (action === 'ask' && issue.comments.nodes.some(comment => comment.author?.login === 'github-actions' && comment.body.includes(askMarker))) {
    return { kind: 'asked', reason: 'the reporter was asked before' };
  }

  const commentedSince = issue.comments.nodes.some(comment =>
    comment.author?.__typename !== 'Bot' && Date.parse(comment.createdAt) > Date.parse(since));

  if (commentedSince) return { kind: 'commented', reason: 'new comment since the check' };

  // A mistyped hash or number would link nowhere.
  for (const [, kind, ref] of body.matchAll(/https:\/\/github\.com\/nextcloud\/ios\/(commit|pull)\/(\w+)/g)) {
    const exists = await (kind === 'commit'
      ? github.rest.repos.getCommit({ owner, repo, ref })
      : github.rest.pulls.get({ owner, repo, pull_number: Number(ref) })).then(() => true, () => false);

    if (!exists) return { kind: 'link', reason: `the ${kind} link ${ref} does not exist` };
  }

  return null;
};

// Appended to every comment the agents post.
const footer = ({ action, runUrl, models }) => [
  '',
  '---',
  ...(action === 'close'
    ? [
      `🤖 Closed by the [issue triage agent](${runUrl}) on behalf of the Nextcloud iOS maintainers.`,
      'If you think this issue or feature request is not completed, reply here and a human maintainer will look at it again. If it is fixed for you, no reply is needed.',
    ]
    : [
      `🤖 ${askMarker}(${runUrl}) on behalf of the Nextcloud iOS maintainers.`,
      'If it works for you now, you can close this issue. If it still happens, reply here with what you see in the latest version.',
    ]),
  '',
  `Assisted-by: GitHub Copilot:${models.join(', ')}`,
  '<!-- gh-aw-workflow-id: issue-triage -->',
].join('\n');

module.exports = { blockingLabels, retrying, loadState, clean, cut, sanitize, notFound, maintainers, checkIssue, footer };
