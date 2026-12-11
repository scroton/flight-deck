# mac/tools/ci-runs/ - one file per feature package (m03-terminal.sh ...), sourced by ../ci-run.sh in name order.
# Each line is a call of ci-run.sh's own run function:   run <name> <check> <driver args...>
#   check: "" | log:<fixed text the log must contain> | screen:<exact output line of the selected pane>
# Pictures and logs land in mac/test-out/<name>.png(.log.txt). Keep names unique: start them with the package id.
