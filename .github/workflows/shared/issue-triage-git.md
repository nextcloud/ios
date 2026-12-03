---
# SPDX-FileCopyrightText: Nextcloud GmbH
# SPDX-FileCopyrightText: 2026 Milen Pivchev
# SPDX-License-Identifier: GPL-3.0-or-later

# Git instructions shared by issue-triage.md and issue-triage-verify.md. Both need these shell tools:
# [cat, head, tail, grep, wc, jq, "git log", "git show", "git tag", "git branch", "git grep"]
---

## Finding the change behind a fix

Use this whenever you rely on a fix, or on code that implements a request:

1. Take the most specific name in that code or in the fix's diff: a bare identifier (letters, digits and `_` only) that exists only because of this feature or fix; prefer a function over its type. List its history in the top-level folder that holds it (`iOSClient`, `Share`, `'File Provider Extension'`, quoted if it has spaces); this can take a minute:

   `git log -G '<name>' --format='@ %h %cs %s' -p -- iOSClient | grep -F -e '@ ' -e '<name>' | jq -Rrs --arg id '<name>' -f .github/scripts/issue-triage-history.jq`

   Each line is a commit, newest first, with how many lines naming it the commit added (+) and removed (-), and how many are left after it; `… N commits not shown` marks skipped ones. Only a line with `left` at 0 or below can be a removal; other `-` counts are edits.
2. A removal counts only if a release shipped without the code. Take the first release that contains the removal (step 5) and run `git grep -wc '<name>' <release> -- iOSClient | head -n 3`: no output means that release had none of it. Otherwise ignore the line, as for `Fix` and `Revert "Fix"` on 2023-04-26, which deleted and restored all of `iOSClient`.
3. For a feature request, the change behind it is the line directly above the newest removal that counts, or the oldest line if there is none. For a fix found through a pull request or commit, it is that change; if a removal that counts is newer than it, its code is gone, so it is not fixed unless a newer change fixes it again.
4. Check that the change really implements the request, not just a related part: read its own lines with `git show <sha> -- <file> | grep -n -A 3 '<name>' | head -n 30`. If they do not do what was asked (for example they add a menu entry but not the requested choice), take a name from the code that does it and run the history again. If the change only moves or copies files (`git show --stat <sha> | head -n 30`), run the history command again without `-- <folder>` to search the whole repository.
5. `git tag --contains <sha> --sort=creatordate | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' | head -1` gives the first release that shipped it (such as `4.8.0` or `35.2.2`; other tags are not releases). If no tag contains it, `git branch -r --contains <sha>` must list `origin/master`; then it ships with the next release. If neither contains it, it is not fixed yet.
6. If that release came out before the issue was created (`git log -1 --format=%cs <tag>`, compared with `created`), the reporter most likely already had the change, so it is not the fix.
7. Confirm that people could use it in that release, not just code preparing it: take the name of what they reach (the screen, menu item, setting, or the call that runs the fix) and run `git grep -wc '<name>' <release> -- iOSClient | head -n 3`, on `origin/master` if it ships with the next release. No output means it was not usable yet: the later change that made it usable is the one to cite.

Link pull requests as `https://github.com/nextcloud/ios/pull/<number>` and commits as `https://github.com/nextcloud/ios/commit/<sha>`, with the full hash copied from `git log -1 --format=%H <sha>`; never type a hash from memory. A comment is not posted if one of its links does not exist.

Every command output stays in your context for the rest of the run, so keep it short: limit searches with `| head -n 10`, read files in ranges of at most 40 lines (`grep -n -A 30 <pattern> <file> | head -n 40`), use `git show --stat <sha> | head -n 30`, and never print whole files or full diffs.
