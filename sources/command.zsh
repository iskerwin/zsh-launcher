# command-finder/sources/command.zsh

# Catalog comment lines (a command, then an aligned comment with its description), for example:
#   # git log --oneline -20           # Show the last 20 commits
# Use them for subcommands and common invocations that are not aliases or functions.
#
# Directives, for catalogs that another tool writes or that list more than shell commands:
#   # @kind: Skills          the catalog lines below it in this file get their own view (tab); "# @kind:" ends it
#   # @source: <path>[:line] for the catalog line above: what Ctrl-O opens and the preview names
#   # @help: <text>          for the catalog line above: one preview line under [usage] (indentation kept); repeat for more
#   # @group: <tag>          for the catalog line above: cf::tag <tag> lists only the lines with this tag
#   # @status: <command>     for the catalog line above: the preview runs it and shows its output under [now];
#                            keep it fast, it runs each time the line is highlighted
#
# Output: command \x1f command \x1f description \x1f help \x1f file \x1f line \x1f kind \x1f group \x1f status
# help lines are joined with \x1e, since a row is one line
cf::source_command() {
  cf::scanned command   # the awk is in sources/scan.zsh
}
