# SPDX-FileCopyrightText: Nextcloud GmbH
# SPDX-FileCopyrightText: 2026 Milen Pivchev
# SPDX-License-Identifier: GPL-3.0-or-later

# Summarizes `git log -G $id --format='@ %h %cs %s' -p` per commit, newest first: how many lines naming $id
# as a whole word it added and removed, and how many are left after it. Keeps the newest commits, every
# possible removal with the commit after it, and the oldest. Used by the issue triage agents, which may run
# jq but no scripts.

def word: test("[A-Za-z0-9_]");

def mentions: ($id[:1] | word) as $l | ($id[-1:] | word) as $r | split($id) as $p
  | any(range(1; $p | length); (($l and ($p[. - 1][-1:] | word)) or ($r and ($p[.][:1] | word))) | not);

split("\n")
| reduce .[] as $line ([];
    if ($line | startswith("@ ")) then . + [{commit: $line[2:], added: 0, removed: 0}]
    elif length == 0 or ($line | startswith("+++ ") or startswith("--- ")) or ($line | mentions | not) then .
    elif ($line | startswith("+")) then .[-1].added += 1
    elif ($line | startswith("-")) then .[-1].removed += 1
    else . end)
| map(select(.added + .removed > 0))
| reverse
| reduce .[] as $c ({left: 0, out: []}; .left += $c.added - $c.removed | .out += [$c + {left: .left}])
| .out | reverse
| if length == 0 then "No commits found: check the name and the quoted folder."
  else
    . as $all
    | [range(0; length) | select(. < 5 or . == ($all | length) - 1 or $all[.].left <= 0 or (. + 1 < ($all | length) and $all[. + 1].left <= 0))]
    | reduce .[] as $i ({previous: -1, lines: []};
        (if $i - .previous > 1 then .lines += ["… \($i - .previous - 1) commits not shown"] else . end)
        | .lines += ["\($all[$i].commit)  +\($all[$i].added) -\($all[$i].removed)  left \($all[$i].left)"]
        | .previous = $i)
    | .lines[]
  end
