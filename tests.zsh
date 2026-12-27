#!/bin/zsh
# Metadata, sorting, insertion and concurrent history tests. Never touches the real history or runs a selection.
emulate -L zsh
setopt err_return pipe_fail
unsetopt bgnice
local here=${${(%):-%x}:A:h}
local tmp=$(mktemp -d)
trap 'command rm -rf -- "$tmp"' EXIT
local -i passed=0
assert() {
    [[ $2 == $3 ]] || { print -ru2 -- "$1: expected ${(qqq)2}, got ${(qqq)3}"; exit 1; }
    (( ++passed ))
}
source $here/lib/utils.zsh
source $here/lib/ui-fallback.zsh
source $here/sources/history.zsh
source $here/sources/scan.zsh
source $here/sources/function.zsh
source $here/sources/map.zsh
source $here/sources/feed.zsh
source $here/core.zsh
CF_OWN_FILES=''   # fixture scans see only their own files
XDG_STATE_HOME=$tmp/state
XDG_CACHE_HOME=$tmp/cache   # the parsed feed (cf::feed_cache)
CF_HISTORY_MAX=200
# Concurrent appends under one lock lose no records.
local -a workers
local i
for i in {1..20}; do
    ( cf::history_add "command-$i" ) &
    workers+=( $! )
done
for i in $workers; do wait $i; done
local file=$(cf::history_file)
assert 'concurrent append' 20 "$(wc -l < "$file" | tr -d ' ')"
assert 'unique records' 20 "$(cut -f2- "$file" | sort -u | wc -l | tr -d ' ')"
CF_HISTORY_MAX=5
cf::history_add last
assert 'trim retains latest record' last "$(tail -n1 "$file" | cut -f2-)"
assert 'trim length' 5 "$(wc -l < "$file" | tr -d ' ')"
assert 'private history' 600 "$(zmodload -F zsh/stat b:zstat; m=$(zstat -o +mode -- "$file"); print -r -- ${m[-3,-1]})"
cf::history_add $'  tab\tline\nvalue  '
assert 'sanitize history record' 'tab line value' "$(tail -n1 "$file" | cut -f2-)"

mkdir -p $tmp/config
cat > $tmp/config/example.zsh <<'EOF'
# @desc: Sample description
# @usage: sample [arg]
sample() { :; }
_hidden() { :; }
EOF
local -a CF_PATHS=( $tmp/config )
local row=$(cf::source_function)
assert 'metadata name' sample "${${(ps:\x1f:)row}[2]}"
assert 'metadata usage' 'sample [arg]' "${${(ps:\x1f:)row}[4]}"

# Undocumented functions are listed only in files matching CF_FUNCTION_ALL; CF_PATHS may name files.
print -r -- 'plain() { :; }' > $tmp/plain.zsh
CF_PATHS=( $tmp/plain.zsh )
assert 'undocumented skipped' '' "$(cf::source_function)"
local CF_FUNCTION_ALL='/plain\.zsh$'
assert 'CF_FUNCTION_ALL lists all' plain "${${(ps:\x1f:)$(cf::source_function)}[2]}"
unset CF_FUNCTION_ALL
CF_PATHS=( $tmp/config )

# The plugin works without zsh-ui (fallback), and zsh-ui wins whether it loads before or after it.
assert 'fallback without zsh-ui' 'ui-fallback.zsh' "$(zsh -f -c 'source $1/command-finder.plugin.zsh; print -r -- ${functions_source[_ui_err]:t}' _ $here)"
assert 'zsh-ui loaded first wins' zsh-ui "$(zsh -f -c '_ui_err() { print zsh-ui; }; source $1/command-finder.plugin.zsh; _ui_err' _ $here)"
assert 'zsh-ui loaded later wins' zsh-ui "$(zsh -f -c 'source $1/command-finder.plugin.zsh; _ui_err() { print zsh-ui; }; _ui_err' _ $here)"

# all view: alias → function → command, then name; history view: frecency, ties by type.
row() { print -r -- "${(pj:\x1f:)@}"; }
cf::history_scores() { row zcmd 1 1 0; row bfn 5 2 0; row yal 1 1 0; }
cf::source_alias() { row alias yal '' x '' 1; row alias Bal '' x '' 2; }
cf::source_function() { row function bfn '' bfn '' 3; row function afn '' afn '' 4; }
afn() { :; }; bfn() { :; }   # listed functions must exist
cf::source_command() { row command Ctrl-a '' '' '' 5; row command zcmd '' '' '' 6; row command acmd '' '' '' 7; }
cf::render() { cat; }
cf::fzf() { cut -f2 > "$tmp/all"; cut -f2 "$1/view-History" > "$tmp/history"; }
command_finder
assert 'all view order' 'Bal yal afn bfn acmd zcmd Ctrl-a' "${(j: :)${(f)$(<$tmp/all)}}"
assert 'history view order' 'bfn yal zcmd' "${(j: :)${(f)$(<$tmp/history)}}"

# With a fixed selection, Enter only fills the buffer and copying neither runs nor records it.
cf::collect() { :; }
cf::render() { cat; }
cf::fzf() { print -r -- "$selection"; }
print() {
    if [[ $1 == -z ]]; then inserted=$3; else builtin print "$@"; fi
}
cf::copy() { builtin print -r -- "$1" > "$tmp/copied"; }
local selection=$'\nfunction\tsample\tdesc\tsample [arg]\t\t\t\tsample '
local inserted=''
command_finder
assert 'enter inserts without execution' 'sample ' "$inserted"
selection=$'ctrl-y\nalias\tsample\tdesc\texpanded value\t\t\t\tsample'
command_finder
assert 'copy uses alias expansion' 'expanded value' "$(command cat -- "$tmp/copied")"
# In the line editor: Esc leaves a half-typed command line as it was; Enter appends at the cursor, never runs.
() {
    local WIDGET=command_finder BUFFER='git commit -m "half' LBUFFER='git commit -m "half' RBUFFER='' accepted=0
    zle() { [[ $1 == accept-line ]] && accepted=1; return 0; }
    cf::context() { return 1; }  # not a known command path: the normal picker
    selection=''
    command_finder
    assert 'zle cancel keeps the command line' 'git commit -m "half' "$LBUFFER$RBUFFER"
    LBUFFER='echo ' BUFFER='echo '
    selection=$'\ncommand\twork tables merge\t用已填表更新台账\t\t\t\t\twork tables merge '
    command_finder
    assert 'zle enter inserts a task without running it' 'echo work tables merge |0' "$LBUFFER|$accepted"
    unfunction zle cf::context
}
# fzf older than 0.58: say so and bind nothing
oldfzf=$(mktemp -d)
print -r -- '#!/bin/sh
echo "0.44.1 (debian)"' > $oldfzf/fzf; chmod +x $oldfzf/fzf
assert 'old fzf: message, no widget' 'zsh-launcher: needs fzf 0.58 or newer, found 0.44.1 0' \
    "$(env -u ZSH_UI_DIR PATH=$oldfzf:$PATH zsh -fi -c 'source $1/command-finder.plugin.zsh 2>&1 | cut -d" " -f1-8; source $1/command-finder.plugin.zsh 2>/dev/null; print -r -- ${+widgets[command_finder]}' _ ${here:-$PWD} 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
# command_finder -h prints the keys and opens nothing; keywords become the starting query
out=$(command_finder -h 2>&1)
assert 'command_finder -h: usage line' 1 "$(print -r -- $out | grep -c 'command_finder')"
assert 'command_finder -h: lists the keys' 1 "$(print -r -- $out | grep -c '\^X run')"
functions[cf_fzf_real]=$functions[cf::fzf]
cf::fzf() { print -r -- "query=$CF_QUERY" >&2; }
out=$(command_finder git log 2>&1 || true)
assert 'command_finder <keywords>: starts the search' 1 "$(print -r -- $out | grep -c '^query=git log$')"
out=$(CF_QUERY='' command_finder 2>&1 || true)
assert 'command_finder: a set CF_QUERY (cf::group) wins' 1 "$(print -r -- $out | grep -c '^query=$')"
functions[cf::fzf]=$functions[cf_fzf_real]; unfunction cf_fzf_real

# cf-doctor: loaded and failing without fzf, passing with a new enough one
nofzf=$(mktemp -d); command ln -s $commands[zsh] $nofzf/zsh
out=$(env -u ZSH_UI_DIR PATH=$nofzf HOME=$tmp $commands[zsh] -f -c 'CF_PATHS=( $2 ); source $1/command-finder.plugin.zsh; cf-doctor; print -r -- "rc=$?"' _ ${here:-$PWD} $here/core.zsh 2>&1 </dev/null || true)
assert 'cf-doctor without fzf: exits 1' 1 "$(print -r -- $out | grep -c '^rc=1')"
assert 'cf-doctor without fzf: names fzf' 1 "$(print -r -- $out | grep -c '^! fzf  the picker')"
newfzf=$(mktemp -d)
print -r -- '#!/bin/sh
echo "0.66.0 (brew)"' > $newfzf/fzf; chmod +x $newfzf/fzf
assert 'default launcher key' '"^]" command_finder' \
    "$(env -u CF_BINDKEY PATH=$newfzf:$PATH HOME=$tmp zsh -fic 'source $1/command-finder.plugin.zsh; bindkey "^]"' _ $here </dev/null 2>/dev/null)"
assert 'custom launcher key' '"^G" command_finder' \
    "$(env CF_BINDKEY='^G' PATH=$newfzf:$PATH HOME=$tmp zsh -fic 'source $1/command-finder.plugin.zsh; bindkey "^G"' _ $here </dev/null 2>/dev/null)"
out=$(env -u ZSH_UI_DIR PATH=$newfzf:$PATH HOME=$tmp XDG_STATE_HOME=$tmp/st $commands[zsh] -f -c 'CF_PATHS=( $2 $3/missing ); source $1/command-finder.plugin.zsh; cf-doctor; print -r -- "rc=$?"' _ ${here:-$PWD} $here/core.zsh $tmp 2>&1 </dev/null || true)
assert 'cf-doctor with fzf 0.66: exits 0' 1 "$(print -r -- $out | grep -c '^rc=0')"
out2=$(env -u ZSH_UI_DIR PATH=$newfzf:$PATH HOME=$tmp XDG_STATE_HOME=$tmp/st $commands[zsh] -f -c 'CF_PATHS=( $2 ); source $1/command-finder.plugin.zsh; cf-doctor' _ ${here:-$PWD} $here/sources 2>&1 </dev/null || true)
assert 'cf-doctor: counts the *.zsh files in a directory' 1 "$(print -r -- $out2 | grep -c 'sources/  8 \*.zsh')"
assert 'cf::files always lists cf-doctor' 1 "$(CF_PATHS=( $tmp/none ) CF_OWN_FILES=$here/lib/doctor.zsh; cf::files | grep -c '/lib/doctor.zsh$')"
assert 'cf-doctor: missing CF_PATHS entry is flagged' 1 "$(print -r -- $out | grep -c 'missing  does not exist')"
# Catalog directives: @kind gives the lines below it a view, @source and @help attach to the line above
unfunction cf::collect cf::render cf::fzf
source $here/sources/command.zsh
source $here/ui/fzf.zsh
source $here/core.zsh
# A name cut to fit its column is repeated in full at the end of the display, so the cut part stays searchable
out=$(print -r -- $'command\tdevice-ledger export [--draft] <a>\tTo the sheet\t\t\t\t\tdevice-ledger export \t' | cf::render)
assert 'cut name: shown cut' 1 "$(print -r -- ${out##*$'\t'} | grep -c 'device-ledger expor…')"
assert 'cut name: full name searchable' 1 "$(print -r -- ${out##*$'\t'} | grep -c 'device-ledger export \[--draft\] <a>')"
out=$(print -r -- $'command\tgit log\tShow commits\t\t\t\t\tgit log\t' | cf::render)
assert 'short name: not repeated' 1 "$(print -r -- ${out##*$'\t'} | grep -o 'git log' | wc -l | tr -d ' ')"
mkdir -p $tmp/cat
cat > $tmp/cat/catalog.zsh <<'EOF'
# git log -20  # Show commits

# @kind: Skills
# claude "/zz-office "  # Office documents
# @source: ~/skills/office/SKILL.md
# @help: Tables, contracts
# @help:   and notices
# claude "/ppt "  # Slides
# @kind:
# make test  # Run the tests

# @help: not attached
EOF
CF_PATHS=( $tmp/cat )
local -a rows=( ${(f)"$(cf::source_command)"} )
assert 'catalog: four lines' 4 $#rows
local -a f=( "${(@ps:\x1f:)rows[2]}" )
assert '@kind sets the view' Skills "$f[7]"
assert '@source sets the file' "$HOME/skills/office/SKILL.md" "$f[5]"
assert '@source without a line number opens line 1' 1 "$f[6]"
assert '@help lines are joined with \x1e, indentation kept' $'Tables, contracts\x1e  and notices' "$f[4]"
f=( "${(@ps:\x1f:)rows[3]}" )
assert '@kind carries to the next line' Skills "$f[7]"
assert 'no @source: the catalog file' "$tmp/cat/catalog.zsh" "$f[5]"
f=( "${(@ps:\x1f:)rows[4]}" )
assert 'an empty @kind ends it' '' "$f[7]"
assert '@help after a blank line is not attached' '' "$f[4]"
assert 'plain catalog line: no kind' '' "${${(@ps:\x1f:)rows[1]}[7]}"

# Views: All, the type views with entries, one per kind in catalog order, History.
# Ctrl-S goes to the next view (History back to All), Alt-<n> to the n-th; jump prints the fzf actions.
cf::history_scores() { :; }
cf::source_alias() { :; }
cf::source_function() { :; }
cf::render() { cat; }
fzf() { :; }
_ui_fzf_tabs() { REPLY="[$3]"; }
functions -c cf::fzf cf_fzf_real   # copy the parsed function: re-parsing $functions text would double-encode ❯
cf::fzf() { print -r -- "${@[2,-1]}" > $tmp/views; cut -f2 $1/view-Skills > $tmp/skills; cf_fzf_real "$@"; command cp -f $1/jump $1/next-* $1/label-* $tmp/cat/; }
command_finder
assert 'views' 'All Commands Skills History' "$(<$tmp/views)"
assert 'Skills view keeps catalog order' $'claude "/zz-office "\nclaude "/ppt "' "$(<$tmp/skills)"
assert 'Ctrl-S: Commands → Skills' Skills "$(<$tmp/cat/next-Commands)"
assert 'Ctrl-S: last view before History → All' All "$(<$tmp/cat/next-Skills)"
assert 'Ctrl-S: History → All' All "$(<$tmp/cat/next-History)"
assert 'jump prints the switch actions' "change-prompt(Skills ❯ )+reload(cat \"$tmp/cat/view-Skills\")+change-input-label:[Skills₃]" "$(sh $tmp/cat/jump Skills $tmp/cat)"
assert 'tab numbers match Alt-<n>' '[All₁] [History₄]' "$(<$tmp/cat/label-All) $(<$tmp/cat/label-History)"
# A narrow terminal: the title shrinks to its icon, then the other tabs to their number
_ui_fzf_tabs() { REPLY="$2|$3|${@[4,-1]}"; }
mkdir -p $tmp/narrow
COLUMNS=80 cf_fzf_real $tmp/narrow All Aliases Functions Commands Tools Skills History
assert 'wide enough without the title' " $CF_ICON[command] |All₁|All₁ Aliases₂ Functions₃ Commands₄ Tools₅ Skills₆ History₇" "$(<$tmp/narrow/label-All)"
COLUMNS=40 cf_fzf_real $tmp/narrow All Aliases Functions Commands Tools Skills History
assert 'narrow: other tabs show their number' " $CF_ICON[command] |Tools₅|₁ ₂ ₃ ₄ Tools₅ ₆ ₇" "$(<$tmp/narrow/label-Tools)"
COLUMNS=200 cf_fzf_real $tmp/narrow All History
assert 'wide: the full title' " $CF_ICON[command]  Zsh Launcher|All₁|All₁ History₂" "$(<$tmp/narrow/label-All)"
unfunction fzf
# cf-doctor counts each @kind
out=$(env -u ZSH_UI_DIR PATH=$newfzf:$PATH HOME=$tmp XDG_STATE_HOME=$tmp/st $commands[zsh] -f -c 'CF_PATHS=( $2 ); source $1/command-finder.plugin.zsh; cf-doctor' _ ${here:-$PWD} $tmp/cat 2>&1 </dev/null || true)
assert 'cf-doctor: catalog lines' 1 "$(print -r -- $out | grep -c '4 catalog and feed lines')"
assert 'cf-doctor: per kind' 1 "$(print -r -- $out | grep -c 'view Skills: 2 lines')"
# @group and @status attach to the line above; cf::tag lists only one tag, and --run makes Enter run
cat > $tmp/cat/tagged.zsh <<'EOF'
# @kind: Tools
# tidy  # Tidy files
# @group: work-tools
# @status: print tidy-now
# tidy check  # Check folders
# @group: work-tools
# other  # Not tagged
EOF
CF_PATHS=( $tmp/cat/tagged.zsh )
rows=( ${(f)"$(cf::source_command)"} )
f=( "${(@ps:\x1f:)rows[1]}" )
assert '@group sets the tag' work-tools "$f[8]"
assert '@status sets the command' 'print tidy-now' "$f[9]"
f=( "${(@ps:\x1f:)rows[2]}" )
assert '@status does not carry to the next line' '' "$f[9]"
assert 'untagged line: no group' '' "${${(@ps:\x1f:)rows[3]}[8]}"
cf::render() { cat; }
cf::fzf() { cut -f2 $1/view-All > $tmp/tagged; print -r -- "${CF_TAG-}|${CF_RUN-}" > $tmp/tagmode; }
cf::tag work-tools
assert 'cf::tag lists only the tag' $'tidy\ntidy check' "$(<$tmp/tagged)"
assert 'cf::tag: Enter inserts' 'work-tools|' "$(<$tmp/tagmode)"
cf::tag --run work-tools
assert 'cf::tag --run: Enter runs' 'work-tools|1' "$(<$tmp/tagmode)"
assert 'cf::tag without a tag: usage, status 2' 2 "$(cf::tag >/dev/null 2>&1 || print $?)"
command_finder
assert 'plain command_finder: not filtered, Enter inserts' $'tidy\ntidy check\nother||' "$(<$tmp/tagged)|$(<$tmp/tagmode)"
# --run outside zle: Enter evals the selection
cf::fzf() { print -r -- $'\ncommand\tran\t\t\t\t\t\tprint -r -- ran > '"$tmp/ran"; }
cf::history_add() { :; }
cf::tag --run work-tools
assert 'cf::tag --run: Enter ran the selection' ran "$(<$tmp/ran)"
cf::fzf() { print -r -- $'\ncommand\tgit\t\t\t\t\t\tprint -r -- HEAD~1 a#b ^c > '"$tmp/ran"; }
cf::tag --run work-tools
assert 'cf::tag --run: the command runs with plain options' 'HEAD~1 a#b ^c' "$(<$tmp/ran)"
# --run outside zle: Ctrl-E, and Enter on an entry whose arguments were cut, hand the command to the next prompt
TTY=/dev/ttys042
cf::fzf() { print -r -- $'ctrl-e\ncommand\ttidy find\t\t\t\t\t\ttidy find'; }
cf::tag --run work-tools
assert 'Ctrl-E hands off, per terminal' 'tidy find' "$(<$XDG_STATE_HOME/command-finder/handoff-_dev_ttys042)"
cf::fzf() { print -r -- $'\ncommand\tneeds\t\t\t\t\t\ttidy apply '; }
command rm -f $tmp/ran
cf::tag --run work-tools
assert 'Enter on a cut entry hands off, keeping the space' 'tidy apply ' "$(<$(cf::handoff_file))"
assert 'nothing ran' 1 "$([[ -e $tmp/ran ]] || print 1)"
print() { [[ $1 == -z ]] && builtin print -r -- "${@[3,-1]}" > $tmp/pushed || builtin print "$@"; }
cf::take_handoff
unfunction print
assert 'the next prompt gets it on the command line' 'tidy apply ' "$(<$tmp/pushed)"
assert 'and the handoff is used once' 1 "$([[ -e $(cf::handoff_file) ]] || print 1)"
command rm -f $tmp/pushed
cf::take_handoff
assert 'no handoff: nothing pushed' 1 "$([[ -e $tmp/pushed ]] || print 1)"
TTY=/dev/ttys043
assert 'another terminal has its own file' "$XDG_STATE_HOME/command-finder/handoff-_dev_ttys043" "$(cf::handoff_file)"
# the status field reaches the preview as {11}; fzf shows the display field
assert 'preview reads the status field' 1 "$(print -r -- $CF_PREVIEW | grep -c 'now={11}')"
functions -c cf_fzf_real cf::fzf
fzf() { print -r -- "$@" > $tmp/fzfargs; }
cf::tag work-tools
assert 'fzf shows the display field' 1 "$(tr " " "\n" < $tmp/fzfargs | grep -c -- "^--with-nth=13$")"
unfunction fzf

# CF_SOURCES: JSONL from a file or a command; every field, defaults, and bad lines skipped
source $here/sources/map.zsh
source $here/sources/feed.zsh
cat > $tmp/feed.jsonl <<'EOF'
{"name": "tidy inbox", "desc": "Answer what waits", "view": "My Tools", "keywords": ["queue", "待办"], "help": ["usage: tidy inbox", "\tindented"], "source": "~/x/cli.py:42", "group": "work-tools", "status": "tidy status"}
{"name": "plain"}
not json
{"desc": "no name"}
{"name": "   "}
{"name": "multi", "help": "a\nb", "source": "/etc/hosts"}
EOF
CF_SOURCES=( $tmp/feed.jsonl )
rows=( ${(f)"$(HOME=/home/u cf::source_feed)"} )
assert 'feed: bad lines skipped' 3 $#rows
f=( "${(@ps:\x1f:)rows[1]}" )
assert 'feed: fields' 'command|tidy inbox|Answer what waits|usage: tidy inbox'$'\x1e''    indented|/home/u/x/cli.py|42|My-Tools|work-tools|tidy status|queue 待办' "${(j:|:)f}"
f=( "${(@ps:\x1f:)rows[2]}" )
assert 'feed: defaults' 'command|plain||||||||' "${(j:|:)f}"
f=( "${(@ps:\x1f:)rows[3]}" )
assert 'feed: help as a string, source without a line' $'a\x1eb|/etc/hosts|1' "$f[4]|$f[5]|$f[6]"
print -r -- 'echo '"'"'{"name": "from-cmd", "view": "Cmd"}'"'" > $tmp/feed.sh
CF_SOURCES=( "sh $tmp/feed.sh" )
assert 'feed: a command' 'command|from-cmd|||||Cmd|||' "${(j:|:)${(@ps:\x1f:)$(cf::source_feed)}}"
CF_SOURCES=( $tmp/missing-file )
assert 'feed: a missing source lists nothing' '' "$(cf::source_feed)"
# A file source is parsed once: later pickers read the rows jq wrote, until the file changes
CF_SOURCES=( $tmp/feed.jsonl )
assert 'feed cache: the same rows as jq' "$(HOME=/home/u cf::feed_rows < $tmp/feed.jsonl)" "$(HOME=/home/u cf::source_feed)"
assert 'feed cache: one entry' 1 "$(print -l $tmp/cache/command-finder/feed/*(N/) | wc -l | tr -d ' ')"
cached=( $tmp/cache/command-finder/feed/*(N/) )
print -r -- 'cached rows' > $cached[1]/rows
assert 'feed cache: read while the file is the same' 'cached rows' "$(HOME=/home/u cf::source_feed)"
assert 'feed cache: another HOME parses again' '/home/v/x/cli.py' "${${(@ps:\x1f:)${(f)$(HOME=/home/v cf::source_feed)}[1]}[5]}"
command cp $tmp/feed.jsonl $tmp/feed.old
print -r -- '{"name": "added"}' >> $tmp/feed.jsonl
assert 'feed cache: a changed file is parsed again' 4 "${#${(f)$(HOME=/home/u cf::source_feed)}}"
assert 'feed cache: the old entry goes' 1 "$(print -l $tmp/cache/command-finder/feed/*(N/) | wc -l | tr -d ' ')"
command mv -f $tmp/feed.old $tmp/feed.jsonl
CF_SOURCES=( "sh $tmp/feed.sh" )
assert 'feed cache: not for a command' 1 "$(cf::feed_cache && print 0 || print 1)"
# Collected like catalog lines: their own view, and the keywords searchable after the display
cf::history_scores() { :; }
cf::source_alias() { :; }
cf::source_function() { :; }
cf::source_command() { :; }
CF_SOURCES=( $tmp/feed.jsonl )
source $here/ui/fzf.zsh
cf::fzf() { print -r -- "${@[2,-1]}" > $tmp/views; command cp -f $1/view-My-Tools $tmp/mytools; }
command_finder
assert 'feed: views' 'All Commands My-Tools History' "$(<$tmp/views)"
assert 'feed: keywords searchable in the display' 1 "$(cut -f13 $tmp/mytools | grep -c 'queue 待办')"
assert 'feed: group for cf::tag' work-tools "$(cut -f10 $tmp/mytools)"
f=( history old "" "" "" "" "selected once" )
cf::render_col2 uses
assert 'history-only entries marked' 'History only · selected once' "$REPLY"
source $here/sources/context.zsh
cat > $tmp/context <<'JSON'
{"name":"demo","path":"demo","parent":"","desc":"tool"}
{"name":"demo bills","path":"demo bills","parent":"demo","desc":"bills"}
{"name":"demo bills sort","path":"demo bills sort","parent":"demo bills","help":["usage","example"],"options":[{"flag":"--until","value":"month","desc":"when"},{"flag":"--dry-run","value":"","desc":"preview"}]}
{"name":"docs-edit","path":"docs-edit","parent":"","help":["edit"],"options":[{"flag":"--kind","value":"","preset":"软件","desc":"software"},{"flag":"--kind","value":"","preset":"bad;id","desc":"invalid"}]}
JSON
CF_SOURCES=( $tmp/context )
cf::context_pick() { cat > $tmp/choices; tail -1 $tmp/choices; }
cf::history_add() { :; }
RBUFFER=''
LBUFFER='demo bi'
cf::context
assert 'replace a partial word' 'demo bills ' "$LBUFFER"
cf::context
assert 'no repeated prefix' 'demo bills sort ' "$LBUFFER"
assert 'cached help' $'usage\nexample' "$(cf::context help)"
LBUFFER+='--until 202611 '
cf::context
assert 'preserve value' 'demo bills sort --until 202611 --dry-run ' "$LBUFFER"
assert 'skip used flag' 1 "$(wc -l < $tmp/choices | tr -d ' ')"
LBUFFER='demo bills sort "a b" --dr'
cf::context
assert 'quoted value' 'demo bills sort "a b" --dry-run ' "$LBUFFER"
LBUFFER='demo bills sort --until 202611 --dr'
cf::context
assert 'complete option after existing value' 'demo bills sort --until 202611 --dry-run ' "$LBUFFER"
LBUFFER='docs-'
cf::context
assert 'prefix family' 'docs-edit ' "$LBUFFER"
cf::context
assert 'literal preset' 'docs-edit --kind 软件 ' "$LBUFFER"
assert 'ignore unsafe preset' 1 "$(wc -l < $tmp/choices | tr -d ' ')"
for LBUFFER in 'demo | cat' 'demo bills sort --until ' 'demo bills sort "unfinished' 'demo $(false)'; do
    before=$LBUFFER
    cf::context
    assert 'read only' "$before" "$LBUFFER"
done
LBUFFER='demo '
RBUFFER='bills'
cf::context
assert 'middle' 'demo bills' "$LBUFFER$RBUFFER"
RBUFFER=''
cf::context_pick() { cat >/dev/null; return 130; }
cf::context
assert 'cancel' 'demo ' "$LBUFFER"
# The map: tools by domain, their commands, options, going back, and how typed text is split
CF_HISTORY_MAX=200
cat > $tmp/map.jsonl <<'E'
{"type": "map", "home": "Everything", "other": "Rest", "words": ["发票", "整理"], "synonyms": [["打包", "压缩"]], "stop": ["帮我"], "intent": {"only": ["只"], "without": ["不", "不要"], "look": ["看"], "find": ["找"], "finder": "demo find"}}
{"type": "tool", "domain": "Work", "name": "bills", "title": "Expenses", "desc": "sort, 打包", "insert": "demo bills ", "members": ["demo bills sort [-n]", "bills-old", "gone"], "keywords": ["票据"], "help": ["sort  files them"]}
{"type": "tool", "domain": "Net", "name": "net", "title": "Network", "desc": "look", "members": ["net-ip"]}
{"name": "demo bills sort [-n]", "desc": "打包发票", "path": "demo bills sort", "parent": "demo bills", "effect": "move", "options": [{"flag": "--until", "value": "month", "desc": "to a month"}, {"flag": "--kind", "preset": "软件", "desc": "software"}]}
{"name": "demo bills", "path": "demo bills", "parent": "demo", "effect": "read"}
{"name": "bills-old", "desc": "an old name"}
{"name": "net-ip", "desc": "address", "effect": "read", "help": ["usage: net-ip", "shows the subnet"]}
{"name": "weather", "desc": "today", "help": ["not for bills"]}
E
source $here/sources/map.zsh
source $here/ui/fzf.zsh
source $here/core.zsh
CF_SOURCES=( $tmp/map.jsonl )
cf::history_scores() { :; }
command rm -rf $tmp/m
functions -c cf::fzf cf_fzf_real
fzf() { builtin print -rl -- "$@" > $tmp/mapargs; }
cf::fzf() { print -r -- "${@[2,-1]}" > $tmp/views; cf_fzf_real "$@"; command cp -R $1 $tmp/m; }
command_finder
assert 'map: its tabs come first' 'Everything Work Net Rest All Commands History' "$(<$tmp/views)"
assert 'map: home has one line per tool' $'bills\nnet' "$(cut -f2 $tmp/m/view-Everything)"
assert 'map: a domain has its tools' net "$(cut -f2 $tmp/m/view-Net)"
assert 'map: a tool has its members in order, missing ones left out' $'demo bills sort [-n]\nbills-old' "$(cut -f2 "$tmp/m/view-Work › bills")"
assert 'map: what no tool has' $'demo bills\nweather' "$(cut -f2 $tmp/m/view-Rest)"
assert 'map: typing searches every entry' 'bills net demo bills sort [-n] bills-old net-ip demo bills weather' "${(j: :)${(f)$(cut -f2 $tmp/m/find-Everything)}}"
assert 'map: Enter on a tool inserts its command' 'demo bills ' "$(head -1 $tmp/m/view-Everything | cut -f8)"
assert 'map: the picker opens on the list of everything' '--prompt=All ❯ ' "$(grep '^--prompt=' $tmp/mapargs)"
assert 'map: Ctrl-S goes to the map and comes back' 'Everything Everything All' "$(<$tmp/m/next-All) $(<$tmp/m/next-Commands) $(<$tmp/m/next-Net)"
alt() {
  local run="${$(grep "^--bind=alt-$2:" $tmp/mapargs)#*transform:}" at
  at=${${run#*\'}%%\'*}   # the picker's own directory, gone by now
  FZF_PROMPT="$1 ❯ " sh -c "${run//$at/$tmp/m}" | sed 's/ ❯.*//'
}
assert 'map: Alt-<n> stays in the bar shown' 'change-prompt(Work change-prompt(Commands change-prompt(Work' "$(alt Net 2) $(alt All 2) $(alt 'Work › bills' 2)"
assert 'map: Alt-<n> without such a tab does nothing' '' "$(alt All 4)"
assert 'map: typing in the list of everything finds the same' '' "$(diff $tmp/m/find-All $tmp/m/find-Everything)"
open() { FZF_PROMPT="$1 ❯ " zsh -f $tmp/m/open.zsh $tmp/m "${@[2,-1]}" $1; }
assert 'map: Tab opens a tool' 1 "$(open Everything tool 'Work › bills' 'demo bills ' | grep -c "^clear-query+change-prompt(Work › bills ❯ )+reload(cat \"$tmp/m/view-Work › bills\")")"
assert 'map: and remembers where from' Everything "$(<"$tmp/m/up-Work › bills")"
assert 'map: Tab opens a command' 1 "$(open 'Work › bills' command 'demo bills sort [-n]' 'demo bills sort ' | grep -c 'change-prompt(› demo bills sort ❯ )')"
assert 'map: its options insert the whole command' $'demo bills sort --until \ndemo bills sort --kind 软件 ' "$(cut -f8 "$tmp/m/view-› demo bills sort")"
assert 'map: a command with subcommands lists them' 'demo bills sort [-n]' "$(open Rest command 'demo bills' 'demo bills' >/dev/null; cut -f2 "$tmp/m/view-› demo bills")"
assert 'map: nothing to open, nothing happens' '' "$(open Rest command weather weather)"
ask() { zsh -f $tmp/m/query.zsh $tmp/m Everything "$1"; print -r -- ${(j: | :)${(f)"$(cut -f2 $tmp/m/found)"}}; }
assert 'typed: words in any order, synonyms' 'demo bills sort [-n]' "${$(ask 压缩发票)%% |*}"
assert 'typed: stop words and leftovers go' 'demo bills sort [-n]' "${$(ask 帮我看发票呢)%% |*}"
assert 'typed: the name comes first' 'net' "${$(ask net)%% |*}"
assert 'typed: an ASCII word starts a word' '' "$(ask ort | grep -x 'sort')"
assert 'typed: nothing holds it, fuzzy' 'weather' "${$(ask wthr)%% |*}"
# help lives in its own file: the rows keep \x1f and the line, typed text reads it only when little else matches
assert 'help: out of the rows' $'not for bills\nsort  files them\nusage: net-ip\x1eshows the subnet' "$(LC_ALL=C sort $tmp/m/help)"
assert 'help: a row points at its line' "$(grep -n subnet $tmp/m/help | cut -d: -f1)" "$(awk -F '\t' '$2 == "net-ip" { print substr($4, 2); exit }' $tmp/m/find-Everything)"
assert 'help: no row carries it' '' "$(cut -f4 $tmp/m/find-Everything $tmp/m/view-All | grep -v $'^\x1f[0-9]*$' | grep .)"
assert 'help: found when nothing else has the word' 'net-ip' "$(ask subnet)"
assert 'help: not read when enough lines match' '' "$(ask bills | grep -o weather)"
command cp -f $tmp/m/find-Everything "$tmp/m/view-› demo help"
assert 'help: a view whose name ends in help is still a list' 'net' "$(zsh -f $tmp/m/query.zsh $tmp/m '› demo help' net; head -1 $tmp/m/found | cut -f2)"
print -rn -- '' > $tmp/m/found
assert 'typed: ranked by the script, shown as it is' "reload-sync(cat \"$tmp/m/found\")+search:" "$(sh $tmp/m/change 发票 Work $tmp/m)"
assert 'typed: a domain also has its commands' 'demo bills sort [-n]' "$(cut -f2 $tmp/m/found | grep demo)"
assert 'typed: empty again, only the tools' "reload-sync(cat \"$tmp/m/view-Work\")+search:" "$(sh $tmp/m/change '' Work $tmp/m)"
# A key pressed before the answer is shown: what was typed decides, not the line of the list before it
ask 打包 > /dev/null
() {
  local top="$(head -1 $tmp/m/found)" low="$(sed -n 2p $tmp/m/found)"
  assert 'answer: a stale line gives way to the best match' $'\n'"$top" "$(cf::map_answer $tmp/m $'打包\n\nstale')"
  assert 'answer: a line that matches is kept' $'ctrl-y\n'"$low" "$(cf::map_answer $tmp/m $'打包\nctrl-y\n'"$low")"
  local plain=$(print -r -- "$low" | sed $'s/\e\\[[0-9;]*m//g')   # fzf --ansi prints the line without its colors
  [[ $plain != $low ]]
  assert 'answer: the line fzf printed, without colors, is kept' $'\n'"$plain" "$(cf::map_answer $tmp/m $'打包\n\n'"$plain")"
  assert 'answer: nothing typed, the line as it is' $'\nany' "$(cf::map_answer $tmp/m $'\n\nany')"
}
# under puts an entry inside a command, keywords adds words to a function
command mkdir -p $tmp/m2
print -r -- '{"type":"tool","domain":"D","name":"t","title":"T","desc":"d","members":["t new","fn"],"covers":["t new x"]}
{"name":"t new","desc":"new","path":"t new","parent":"t","options":[]}
{"name":"t new x","desc":"preset","under":"t new"}
{"type":"keywords","name":"fn","keywords":["地址"]}' > $tmp/m2/feed
cf::map_read $tmp/m2
# The same map from the cache, when the picker wrote no feed file
command mkdir -p $tmp/m4
CF_SOURCES=( $tmp/m2/feed ) cf::map_read $tmp/m4
assert 'map cache: the same files' '' "$(cd $tmp/m2 && for f in map-* words nodes; do cmp -s $f $tmp/m4/$f || print -r -- $f; done)"
# Intents: 只 and 不 are read with the word after them; 找 and 看 put what changes something lower
command mkdir -p $tmp/m3
() {
  local dir=$tmp/m3
  print -r -- '{"type":"tool","domain":"D","name":"t","title":"T","desc":"d","keywords":["发票","打包"],"members":["t all"]}
{"type":"map","home":"H","words":["发票","整理"],"synonyms":[["打包","压缩"]],"stop":["帮我"],"intent":{"only":["只"],"without":["不","不要","别"],"look":["看"],"find":["找"],"finder":"t find"}}
{"name":"t all","path":"t all","effect":"move"}
{"name":"t sort","path":"t sort","effect":"move"}
{"name":"t pack <m>","path":"t pack","effect":"new"}
{"name":"t list","path":"t list","effect":"read"}
{"name":"t find [w]","path":"t find","effect":"read"}' > $dir/feed
  cf::map_read $dir
  local row='command\t%s\t%s\t\t\t\t\t%s\t\t\t\t%s\n'
  { printf 'tool\tt\td\t\t\t\t\tt \tT\t\t\t发票 打包\n'
    printf $row 't all' '整理发票并打包' 't all' '发票 打包'; printf $row 't sort' '只整理发票，不打包' 't sort' '发票'
    printf $row 't pack <m>' '只打包已整理好的月份' 't pack ' '发票 打包'; printf $row 't list' '列出发票' 't list' '发票 别名'
    printf $row 't find [w]' '按名称查找' 't find ' ''; } > $dir/view-H
  cf::query_script > $dir/query.zsh
  first() { zsh -f $dir/query.zsh $dir H "$1"; print -r -- "$(cut -f2 $dir/found | head -${2:-1} | paste -sd '|' -)"; }
  assert 'intent: without one, the command before its tool' 't all' "$(first 打包发票)"
  assert 'intent: 只' 't pack <m>' "$(first 只打包发票)"
  assert 'intent: 只 … 不, and a description that says not to' 't sort' "$(first 只整理发票不要打包)"
  assert 'intent: 找, the finder first, then what only reads' 't find [w]|t list' "$(first 找发票 2)"
  assert 'intent: 看, what only reads first' 't list' "$(first 帮我看发票)"
  assert 'intent: 别 in a word of its own' 't list' "$(first 别名)"
  assert 'intent: the verb alone' 't find [w]' "$(first 找)"
}
assert 'map: an entry under a command' $'c\tt new\tt new x' "$(grep '^c.t new' $tmp/m2/nodes)"
assert 'map: more words for a function' $'fn\t地址' "$(<$tmp/m2/map-more)"
# CF_RUN_READ_ONLY: Ctrl-X runs what is known to read only; the rest goes on the command line
CF_RUN_READ_ONLY=1
print() { if [[ $1 == -z ]]; then inserted=$3; else builtin print "$@"; fi; }
for spec in 'net-ip|net-ip|' 'demo bills sort|demo bills sort |demo bills sort ' 'weather|weather|weather'; do
    f=( "${(@s:|:)spec}" )
    inserted='' ran=''
    net-ip() { ran=net-ip; }
    cf::fzf() { builtin print -r -- $'ctrl-x\ncommand\t'"$f[1]"$'\t\t\t\t\t\t'"$f[2]"; }
    command_finder
    assert "read only: $f[1]" "$f[3]" "$inserted"
done
# A second line that disagrees, or a damaged one, means it is not known to read only
for extra in $'net-ip\tmove' $'net-ip\tread\tx' 'net-ip'; do
    inserted='' ran=''
    net-ip() { ran=net-ip; }
    cf::fzf() { builtin print -r -- $extra >> $1/effects; builtin print -r -- $'ctrl-x\ncommand\tnet-ip\t\t\t\t\t\tnet-ip'; }
    command_finder
    assert "read only: conflicting effect (${extra//$'\t'/ })" '|net-ip' "$ran|$inserted"
done
# cf::group and cf::tag show no map, but still run what is declared read-only
for launcher in 'cf::group net' 'cf::tag work-tools'; do
    inserted='' ran=''
    net-ip() { ran=net-ip; }
    cf::fzf() { builtin print -r -- $'ctrl-x\ncommand\tnet-ip\t\t\t\t\t\tnet-ip'; }
    ${(z)launcher}
    assert "read only under $launcher" 'net-ip|' "$ran|$inserted"
done
unset CF_RUN_READ_ONLY
unfunction print open ask alt net-ip fzf
functions -c cf_fzf_real cf::fzf
# Without a map line the picker is as before
CF_SOURCES=( $tmp/feed.jsonl )
cf::fzf() { print -r -- "${@[2,-1]}" > $tmp/views; }
command_finder
assert 'no map: the lists by type' 'All Commands My-Tools History' "$(<$tmp/views)"
CF_SOURCES=()
# Rapid in-place updates may preserve both the inode and the byte count.
() {
  local -a CF_SOURCES=( "$tmp/rapid.jsonl" )
  local name
  for name in first other final; do
    print -r -- '{"name":"'$name'"}' > "$CF_SOURCES[1]"
    cf::feed_cache
    assert "feed cache: same-length edit ($name)" "$name" "${${(@ps:\x1f:)"$(<$REPLY/rows)"}[2]}"
  done
}
# Prepared views are private to the picker and valid only for identical file inputs.
() {
  local CF_OWN_FILES=$here/lib/doctor.zsh
  local -a CF_PATHS=( $tmp/config ) CF_SOURCES=( $tmp/map.jsonl )
  local _cf_snapshot=$tmp/prepared REPLY
  command mkdir -p $_cf_snapshot $tmp/reused
  cf::build_views $_cf_snapshot
  cf::view_stamp
  print -r -- "$REPLY" > $_cf_snapshot/ready
  cf::reuse_views $tmp/reused
  assert 'cached map: same rows' '' "$(diff $_cf_snapshot/view-All $tmp/reused/view-All)"
  print -r -- edited > $tmp/reused/view-All
  assert 'cached map: navigation cannot change source' 1 "$([[ $(<$_cf_snapshot/view-All) != edited ]] && print 1)"
  alias test_snapshot_alias=demo
  assert 'cached map: a new alias invalidates it' miss "$(cf::reuse_views $tmp/reused || print miss)"
  unalias test_snapshot_alias
  assert 'cached map: no group reuse' miss "$(CF_GROUP=net cf::reuse_views $tmp/reused || print miss)"
  print -r -- '{}' >> $tmp/map.jsonl
  assert 'cached map: feed edits invalidate it' miss "$(cf::reuse_views $tmp/reused || print miss)"
  CF_SOURCES=( "touch $tmp/unexpected" )
  assert 'cached map: no command sources' miss "$(cf::view_stamp || print miss)"
  [[ ! -e $tmp/unexpected ]]
  assert 'cached map: the scripts are prepared too' 'change effects open.zsh query.zsh words.zsh' \
    "$(cd $_cf_snapshot && print -r -- change effects open.zsh query.zsh words.zsh(N))"
  CF_SOURCES=()
  assert 'prepared without CF_SOURCES' ok "$(cf::view_stamp && print ok)"
  # sample has a @desc but is not defined: defining it later makes the snapshot stale
  (( ! $+functions[sample] ))
  source $here/sources/function.zsh   # the real one, not the stub above
  cf::build_views $_cf_snapshot
  cf::view_stamp; print -r -- "$REPLY" > $_cf_snapshot/ready
  assert 'cached: reused while functions stay' hit "$(cf::reuse_views $tmp/reused && print hit)"
  sample() { :; }
  assert 'cached: a scanned function defined later invalidates it' miss "$(cf::reuse_views $tmp/reused || print miss)"
  unfunction sample
}
# Snapshots of shells that are gone are swept; this shell's own is kept
() {
  local TMPDIR=$tmp/tmpd dead
  ( : ) & dead=$!; wait $dead
  command mkdir -p $TMPDIR/zl-$dead.AAAAAAAA $TMPDIR/zl-$$.BBBBBBBB $TMPDIR/zl-check-1
  cf::sweep_snapshots
  assert 'sweep: only snapshots of ended shells' "zl-$$.BBBBBBBB zl-check-1" "$(cd $TMPDIR && print -r -- zl-*(N))"
}
# A word being typed is the query, and the pick takes its place
() {
  local -a CF_SOURCES=() CF_PATHS=( $tmp/config )
  local WIDGET=x LBUFFER='sudo sam' RBUFFER=''
  zle() { :; }
  cf::fzf() { builtin print -r -- "$CF_QUERY" > $tmp/q; builtin print -r -- $'\nfunction\tsample\tdesc\tsample [arg]\t\t\t\tsample '; }
  command_finder
  assert 'typed word: the query' sam "$(<$tmp/q)"
  assert 'typed word: replaced by the pick' 'sudo sample ' "$LBUFFER"
  LBUFFER='ls $(pw'
  command_finder
  assert 'not a plain word: kept, nothing looked for' '|ls $(pwsample ' "$(<$tmp/q)|$LBUFFER"
  LBUFFER='git '
  command_finder
  assert 'after a space: added' '|git sample ' "$(<$tmp/q)|$LBUFFER"
  unfunction zle
}
# The preview says what Ctrl-X does with CF_RUN_READ_ONLY
() {
  print -r -- $'net-ip\tread\nmv-all\tmove' > $tmp/eff
  pv() {
    local s="H=$tmp/help; E=$tmp/eff; $CF_PREVIEW" i
    local -a v=( "$@" )
    for (( i = 11; i >= 1; i-- )); do s=${s//\{$i\}/${(qq)v[i]-}}; done
    sh -c "$s" 2>&1 | sed $'s/\e\\[[0-9;]*m//g' | if [[ -n ${PV_ALL-} ]]; then cat; else grep -F '^X'; fi
  }
  assert 'preview: read-only runs' '  ^X runs it (read-only)' "$(pv command net-ip '' '' '' '' '' net-ip)"
  assert 'preview: changes are inserted' '  ^X inserts it (changes: move)' "$(pv command mv-all '' '' '' '' '' mv-all)"
  assert 'preview: unknown is inserted' '  ^X inserts it (not marked read-only)' "$(pv alias ll '' 'ls -l' '' '' '' ll)"
  print -r -- $'one\ntwo\x1eand more' > $tmp/help
  assert 'preview: the help from its line' $'[usage]\n  two\n  and more' "$(PV_ALL=1 pv command x '' $'\x1f2' '' '' '' x | sed -n '/^\[usage\]/,/^  *$/p' | sed '/^\[inserts\]/,$d')"
  assert 'preview: arguments to fill in' '  ^X inserts it (arguments to fill in)' "$(pv command 'net-ip [if]' '' '' '' '' '' 'net-ip ')"
}
# One scan: an indented function needs its own @desc, nested helpers and test files stay out, unloaded functions go
(
  for f in scan alias function command; do source $here/sources/$f.zsh; done
  command mkdir -p $tmp/scan
  print -r -- $'if true; then\n  # @desc: Inside an if\n  inner() { :; }\nfi\nouter() {\n  helper() { :; }\n}' > $tmp/scan/a.zsh
  print -r -- $'# @desc: From a test\ntested() { :; }' > $tmp/scan/tests.zsh
  CF_PATHS=( $tmp/scan ) CF_FUNCTION_ALL='/a\.zsh$'
  assert 'scan: indented with @desc, nested without' 'inner outer' "${(j: :)${(f)$(cf::source_function | cut -d$CF_SEP -f2)}}"
  CF_PATHS=( $tmp/scan/tests.zsh )
  assert 'scan: a test file named in CF_PATHS is read' tested "$(cf::source_function | cut -d$CF_SEP -f2)"
  CF_PATHS=( $tmp/scan )
  inner() { :; }
  cf::history_scores() { :; }
  assert 'collect: only functions the shell has' inner "$(cf::collect | cut -f5)"
)
builtin print -r -- "$passed passed"
