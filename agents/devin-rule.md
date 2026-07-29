# Cadence board

After creating a git branch — `git checkout -b`, `git switch -c`, or
`git worktree add -b` — name the work on the Cadence board:

    cadence task name <two or three words>

Run it from inside the repository, immediately after the branch exists.

The name is what the developer sees on their desktop widget while several
branches are in flight at once, so it has to distinguish this work from the
rest. Be specific: "Bulk Line Edit", not "Feature Work". Two or three words,
title case, no punctuation.

Do not run it for `main`, `master` or `develop` — those never appear on the
board.
