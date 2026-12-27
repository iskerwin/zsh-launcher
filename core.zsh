# command-finder/core.zsh

(( ${+CF_HISTORY_ONLY_MAX} )) || typeset -gi CF_HISTORY_ONLY_MAX=50

# Merge all sources; command_finder sorts them per view
# Output: score \t order \t key \t type \t name \t desc \t detail \t file \t line \t uses \t insert \t kind \t group \t status \t keywords
# - kind: the view of a catalog line set by "# @kind:" (empty: Commands); detail of a catalog line is its @help lines
# - group, status: a catalog line's "# @group:" tag and "# @status:" command
# - CF_SOURCES entries (sources/feed.zsh) are catalog lines too: view is their kind; keywords are searched, not shown
# - score: frecency from the selection history, 0 if never selected; order: alias 1 / function 2 / command 3 / history 4
# - key: lowercase name; key notes such as Ctrl-] get a ~ prefix so they sort last in their group;
#   @kind lines get ~~<sequence>, keeping their catalog order
# - history entries that match no alias/function/command (e.g. with arguments) are listed separately, at most CF_HISTORY_ONLY_MAX
# - a catalog line that inserts exactly an alias or function name is a duplicate and is skipped
cf::collect() {
  setopt localoptions extendedglob
  zmodload -F zsh/datetime b:strftime
  local -A score uses known
  local -i seq=0
  local -A order=( alias 1 function 2 command 3 history 4 )
  local n s c l d t name desc detail file line kind group cmd words ins key
  local _cf_scan=$(cf::scan)   # cf::source_alias, _function and _command share one pass over the files

  cf::history_scores | while IFS=$CF_SEP read -r n s c l; do
    score[$n]=$s
    if (( l )); then
      strftime -s d '%Y-%m-%d' $l
      uses[$n]="selected ${c}× · last $d"
    else
      uses[$n]="selected ${c}×"
    fi
  done

  {
    # zsh read on a pipe does a syscall per byte, including long help and preview fields.
    local row
    local -a fields
    for row in "${(@f)$(cf::source_alias; cf::source_function; cf::source_command; cf::source_feed)}"; do
      [[ -n $row ]] || continue
      fields=( "${(@ps:\x1f:)row}" )
      t=$fields[1] name=$fields[2] desc=$fields[3] detail=$fields[4] file=$fields[5]
      line=$fields[6] kind=$fields[7] group=$fields[8] cmd=$fields[9] words=$fields[10]
      case $t in
        command)
          # Insert up to a [ or < placeholder (preceded by whitespace, so 'ether[20:2]' is kept); leave a space if arguments were cut
          ins=${name%%[[:space:]]##[\[<]*}
          (( $+known[$ins] )) && continue
          [[ $ins != $name ]] && ins+=' '
          ;;
        function)
          # a function the shell does not have (defined under a condition that did not hold) cannot be run;
          # cf::build_views keeps which ones were there, so a snapshot is not reused once that changes
          (( ${+_cf_fn_seen} )) && _cf_fn_seen+=( "$name"$'\t'"$+functions[$name]" )
          (( $+functions[$name] )) || continue
          ins=$name
          if [[ -n ${CF_FUNCTION_VIEW_FILES-} && $file =~ $CF_FUNCTION_VIEW_FILES ]]; then
            kind=${CF_FUNCTION_VIEW-}
          fi
          [[ $detail == "$name "* ]] && ins+=' '
          ;;
        *) ins=$name ;;
      esac
      known[$name]=1
      key=${(L)name}
      [[ $name == Ctrl-* ]] && key="~$key"
      # lines under "# @kind:" keep their catalog order (the catalog groups them), after the other commands
      [[ $t == command && -n $kind ]] && key="~~${(l:6::0:)$(( ++seq ))}"
      print -r -- "${score[$name]:-0}"$'\t'"$order[$t]"$'\t'"$key"$'\t'"$t"$'\t'"$name"$'\t'"$desc"$'\t'"$detail"$'\t'"$file"$'\t'"$line"$'\t'"$uses[$name]"$'\t'"$ins"$'\t'"$kind"$'\t'"$group"$'\t'"$cmd"$'\t'"$words"
    done

    for n in ${(k)score}; do
      (( $+known[$n] )) && continue
      print -r -- "$score[$n]"$'\t'4$'\t'"${(L)n}"$'\t'history$'\t'"$n"$'\t\t\t\t\t'"$uses[$n]"$'\t'"$n"$'\t\t\t\t'
    done | sort -t $'\t' -k1,1gr | head -n $CF_HISTORY_ONLY_MAX
  }
}

# List only the commands with one prefix, e.g. for a `net` entry point. Usage: cf::group <prefix> [keywords...]
cf::group() {
  # Prefix the keywords (net port → net-port) so name matches rank above description matches
  local q="${(j: :)@[2,-1]}"
  local CF_GROUP=$1 CF_QUERY=${q:+$1-$q}
  command_finder
}

# List only the catalog lines tagged "# @group: <tag>", e.g. the tools of one repo. Usage: cf::tag [--run] <tag> [keywords...]
# --run: Enter runs the selection, for a launcher started outside the line editor (an insert would be lost there)
cf::tag() {
  local run=''
  [[ ${1-} == --run ]] && { run=1; shift }
  [[ -n ${1-} ]] || { _ui_usage cf::tag '[--run] <tag> [keywords...]'; return 2; }
  local CF_TAG=$1 CF_RUN=$run CF_QUERY="${(j: :)@[2,-1]}"
  command_finder
}

# Keep the prepared lists private to this shell. Never pre-run dynamic sources.
# Without CF_SOURCES every list comes from files, so they can always be prepared.
cf::view_stamp() {
  emulate -L zsh
  (( ! $#CF_SOURCES || $+commands[jq] )) || return 1
  zmodload -F zsh/stat b:zstat || return 1
  zmodload zsh/datetime || return 1
  local src hist=$(cf::history_file) f
  local -A st
  local -a files=( "${(@f)$(cf::files)}" )
  for src in "${CF_SOURCES[@]}"; do [[ -f $src ]] || return 1; done
  [[ ! -f $hist ]] || files+=( "$hist" )
  local key="$(( EPOCHSECONDS / 3600 ))|$CF_FUNCTION_ALL|$CF_FUNCTION_VIEW|$CF_FUNCTION_VIEW_FILES|$CF_HISTORY_ONLY_MAX|$CF_FEED_FORMAT|$HOME|$LANG|$LC_ALL|$TZ"
  for f in "${files[@]}" "${CF_SOURCES[@]}"; do
    zstat -F '%s.%N' -H st -- "$f" 2>/dev/null || return 1
    key+=$'\n'"$f:A $st[inode] $st[size] $st[mtime]"
  done
  # Include live alias expansions without putting them on an external command line.
  REPLY=$(print -rN -- "$key" "${(@kv)aliases}" | command cksum) || return 1
}

cf::clear_snapshot() {
  emulate -L zsh
  if [[ ${_cf_snapshot-} == */zl-$$.???????? && -d $_cf_snapshot ]]; then
    command rm -rf -- "$_cf_snapshot"
  fi
  unset _cf_snapshot
}

cf::prewarm() {
  emulate -L zsh
  unsetopt bgnice
  cf::clear_snapshot
  cf::sweep_snapshots
  [[ ${CF_PREWARM-1} == 1 && -z ${CF_GROUP-}${CF_TAG-}${CF_FEED-} ]] || return 0
  (( ! $#CF_SOURCES || $+commands[jq] )) || return 0
  local src
  for src in "${CF_SOURCES[@]}"; do [[ -f $src ]] || return 0; done
  typeset -g _cf_snapshot=$(mktemp -d "${TMPDIR:-/tmp}/zl-$$.XXXXXXXX")
  [[ -d $_cf_snapshot ]] || return 0
  (
    local warming=1 REPLY stamp
    cf::view_stamp || exit 1
    stamp=$REPLY
    cf::build_views "$_cf_snapshot" || exit 1
    cf::view_stamp && [[ $REPLY == "$stamp" ]] && print -r -- "$stamp" > "$_cf_snapshot/ready"
  ) </dev/null >/dev/null 2>&1 &!
}

# Snapshots of shells that ended without zshexit (a closed window, a kill): only our own, of no running process
cf::sweep_snapshots() {
  emulate -L zsh
  setopt extendedglob
  local d
  for d in ${TMPDIR:-/tmp}/zl-<->.????????(N/U); do
    [[ ${${d:t}[4,-10]} == $$ ]] && continue
    kill -0 ${${d:t}[4,-10]} 2>/dev/null || command rm -rf -- "$d"
  done
}

cf::first_prompt() {
  add-zsh-hook -d precmd cf::first_prompt
  cf::prewarm
}

cf::reuse_views() {
  local REPLY
  [[ ${CF_PREWARM-1} == 1 && -n ${_cf_snapshot-} && -f $_cf_snapshot/ready && -z ${CF_GROUP-}${CF_TAG-}${CF_FEED-} ]] || return 1
  cf::view_stamp && [[ "$(<$_cf_snapshot/ready)" == "$REPLY" ]] || return 1
  # a scanned function defined or removed since (a deferred plugin, source, unfunction) changes the lists
  local fn
  for fn in "${(@f)$(<$_cf_snapshot/functions)}"; do
    [[ -z $fn || $+functions[${fn%$'\t'*}] == ${fn##*$'\t'} ]] || return 1
  done
  # fzf writes drill-down and navigation files. Give every invocation its own copy:
  # a clone where the file system has them (APFS -c, btrfs/XFS --reflink), a plain copy elsewhere
  { command cp -Rc -- "$_cf_snapshot/." "$1/" || command cp -R --reflink=auto -- "$_cf_snapshot/." "$1/" ||
    command cp -R -- "$_cf_snapshot/." "$1/"; } 2>/dev/null && [[ -s $1/tabs && -f $1/view-All ]]
}

cf::build_views() {
  # One list per view, view-<name>; Ctrl-S / Ctrl-R / Alt-<n> reload the matching file
  # All: aliases, functions and commands (not history-only entries); History: every selected entry;
  # Aliases / Functions / Commands by type, then one view per "# @kind:" in catalog order. Empty views are left out.
  local dir=$1 k
  local -a views kinds
  local map=''
  local -a home
  if (( $#CF_SOURCES && $+commands[jq] )); then
    # unchanged files are read from the cache; a command source runs once per picker
    if ! cf::feed_cache; then
      [[ -n ${warming-} ]] && return 1
      cf::feed_raw > $dir/feed
      local CF_FEED=$dir/feed
    fi
    if [[ -z ${CF_GROUP-}${CF_TAG-} ]]; then
      cf::map_read $dir && map=1
    elif [[ -n ${CF_RUN_READ_ONLY-} ]]; then
      # cf::group and cf::tag show no map, but Ctrl-X still goes by the effects the feed declares
      cf::map_read $dir
    fi
  fi
  local -a _cf_fn_seen
  cf::collect > $dir/rows || { _ui_err 'cannot read the command catalog'; return 1; }
  print -rl -- $_cf_fn_seen > $dir/functions   # each scanned function and whether the shell had it
  # cf::group keeps only the <prefix>-* entries
  if [[ -n ${CF_GROUP-} ]]; then
    $CF_AWK -F '\t' -v p="$CF_GROUP-" 'index($5, p) == 1' $dir/rows > $dir/group
    command mv -f $dir/group $dir/rows
  fi
  # cf::tag keeps only the lines with that @group
  if [[ -n ${CF_TAG-} ]]; then
    $CF_AWK -F '\t' -v t="$CF_TAG" '$13 == t' $dir/rows > $dir/group
    command mv -f $dir/group $dir/rows
  fi
  # A command's help goes to $dir/help, one line each; the row keeps \x1f and its line number. The preview looks it
  # up, and typed text reads it only when the rest finds too little (query.zsh), so the lists stay small
  LC_ALL=C $CF_AWK -F '\t' -v OFS='\t' -v h=$dir/help '
    $4 == "command" && $7 != "" { print $7 > h; $7 = "\037" ++n } { print }' $dir/rows > $dir/group
  command mv -f $dir/group $dir/rows
  [[ -f $dir/help ]] || : > $dir/help
  # all: grouped alias → function → command, by name within a group (so git-* / net-* stay together)
  # history: selected entries by frecency, ties by type and name
  LC_ALL=C $CF_AWK -F '\t' '$4 != "history"' $dir/rows |
    LC_ALL=C sort -s -t $'\t' -k2,2n -k3,3 | cut -f4- | cf::render > $dir/view-All
  LC_ALL=C $CF_AWK -F '\t' '$10 != ""' $dir/rows |
    LC_ALL=C sort -s -t $'\t' -k1,1gr -k2,2n -k3,3 | cut -f4- | cf::render uses > $dir/view-History
  # Split the already sorted rows once. Keep the catalog order for the tab labels.
  LC_ALL=C $CF_AWK -F '\t' -v d="$dir" '
    $1 == "alias"    { print > (d "/view-Aliases"); next }
    $1 == "function" { print > (d "/view-Functions") }
    $1 == "command" && $9 == "" { print > (d "/view-Commands") }
    $9 != "" && $9 !~ /^(All|Aliases|Functions|Commands|History)$/ && index($9, "/") == 0 {
      print > (d "/view-" $9)
    }
  ' $dir/view-All
  kinds=( ${(u)${(f)"$(LC_ALL=C $CF_AWK -F '\t' '$4 == "command" && $12 != "" { print $12 }' $dir/rows)"}} )
  if [[ -n ${CF_FUNCTION_VIEW-} ]] && (( ! ${kinds[(Ie)$CF_FUNCTION_VIEW]} )); then
    kinds+=( "$CF_FUNCTION_VIEW" )
  fi
  views=( All )
  for k in Aliases Functions Commands $kinds History; do
    [[ -s $dir/view-$k && ${views[(Ie)$k]} == 0 ]] && views+=( $k )
  done
  (( ${views[(Ie)History]} )) || views+=( History )

  if [[ -n $map ]]; then
    cf::map_views $dir
    home=( $reply )
    cf::map_scripts $dir
  fi
  print -rl -- "$#home" "${home[@]}" "${views[@]}" > "$dir/tabs"
}

command_finder() {
  emulate -L zsh
  if [[ ${1-} == (-h|--help) ]]; then
    _ui_usage command_finder '[keywords...]'
    print -r -- '  Pick an alias, documented function or catalog command; the keywords start the search.'
    print -r -- '  Enter insert · ^X run · Tab open · ^E expand · ^Y copy · ^S next view · Alt-1…9 jump to a view · ^R history · ^O source · ^/ preview'
    print -r -- '  cf-doctor checks the setup.'
    return 0
  fi
  # Keywords start the search (cf::group sets its own CF_QUERY)
  local CF_QUERY=${CF_QUERY-${*}}

  # $WIDGET only exists inside a zle widget; when run as a command, use print -z
  local -i in_zle=${+WIDGET}
  local word=''
  if (( in_zle )); then
    if [[ -z ${CF_GROUP-}${CF_TAG-}$CF_QUERY ]] && cf::context; then
      zle reset-prompt
      return 0
    fi
    # A word being typed (net|) is what to look for, and the pick takes its place (not netnet-ip).
    # Only a plain word: anything a shell would read differently stays on the line as it is
    # (no extendedglob here: a command run with eval below would inherit it, and HEAD~1 would be a pattern)
    if [[ -z $CF_QUERY && -z ${RBUFFER-} && ${LBUFFER-} =~ '(^|[[:space:]])([[:alnum:]_.:/@+-]+)$' ]]; then
      word=$match[2]
      CF_QUERY=$word
    fi
    zle -R "  loading..."
  fi

  local dir result effect='' CF_HOME refresh=''
  local -a tabs
  dir=$(mktemp -d) || return 1
  {
    if ! cf::reuse_views "$dir"; then
      if [[ -n ${_cf_snapshot-} && -z ${CF_GROUP-}${CF_TAG-} ]]; then
        refresh=1
        # Discard a partially copied snapshot if copying failed.
        command rm -rf -- "$dir"
        dir=$(mktemp -d) || return 1
      fi
      cf::build_views "$dir" || return 1
    fi
    tabs=( "${(@f)$(<$dir/tabs)}" )
    CF_HOME=$tabs[1]
    result=$(cf::fzf $dir "${tabs[@]:1}" < $dir/view-All)
    if [[ -n ${CF_RUN_READ_ONLY-} && -s $dir/effects ]]; then
      # Every line about the command must say read: one that disagrees or is damaged means not known
      effect=$(CF_SELECTED="${${"${(@ps:\t:)${${(@f)result}[2]}}"[8]}% }" $CF_AWK -F '\t' '
        $1 == ENVIRON["CF_SELECTED"] { n++; if (NF != 2 || $2 != "read") bad = 1 }
        END { if (n && !bad) print "read" }' $dir/effects)
    fi
  } always {
    command rm -rf -- "$dir"
  }

  # fzf --expect output: line 1 is the key, line 2 the selection
  local -a lines=( "${(@f)result}" )
  local key=$lines[1]
  local -a f=( "${(@ps:\t:)lines[2]}" )   # quotes + @ keep empty fields
  local type=$f[1] name=$f[2] detail=$f[4] cmd=$f[8]

  # a tool with no command of its own opens with Tab: there is nothing to put on the line
  if [[ -z $name || ( $type == tool && -z $cmd ) ]]; then
    [[ -z $refresh ]] || cf::prewarm
    (( in_zle )) && zle reset-prompt
    return 0
  fi

  # cf::tag --run: Enter runs, unless arguments were cut from the entry (it would run without them)
  [[ -n ${CF_RUN-} && -z $key && $cmd != *' ' ]] && key=ctrl-x

  # CF_RUN_READ_ONLY: only what is known to change nothing, with nothing left to type, is run
  [[ -n ${CF_RUN_READ_ONLY-} && $key == ctrl-x && ( $effect != read || $cmd == *' ' ) ]] && key=''

  # alias: Ctrl-E inserts / Ctrl-Y copies the expansion
  [[ $type == alias && $key == ctrl-[ey] ]] && cmd=$detail

  if [[ $key == ctrl-y ]]; then
    cf::copy "${cmd% }"
    (( in_zle )) && zle reset-prompt
    return 0
  fi

  # a tool or an option is a step on the way to a command, not a selection
  if [[ $type != (tool|option) ]]; then
    cf::history_add "$name" || _ui_warn 'cannot record the selection history'
    [[ -z ${_cf_snapshot-} || -n ${CF_GROUP-}${CF_TAG-} ]] || cf::prewarm
  fi

  if [[ $key == ctrl-x ]]; then
    # Run: replace the command line and accept it
    if (( in_zle )); then
      BUFFER=${cmd% }
      zle accept-line
    else
      print -s -- "${cmd% }"
      eval "${cmd% }"
    fi
  elif (( in_zle )); then
    LBUFFER=${LBUFFER%"$word"}$cmd
    zle reset-prompt
  elif [[ -n ${CF_RUN-} ]]; then
    # started by a program in its own shell: print -z would be lost when that shell exits,
    # so the next prompt of this terminal takes the command (cf::take_handoff)
    cf::handoff "$cmd"
  else
    print -z -- "$cmd"
  fi
}

# The file the next prompt of this terminal reads the handed-off command from
cf::handoff_file() {
  print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/command-finder/handoff-${${TTY:-none}//\//_}"
}

# Leave a command for the next prompt of this terminal; without a terminal, print it
cf::handoff() {
  if [[ -z ${TTY-} ]]; then
    print -r -- "$1"
    return
  fi
  local f=$(cf::handoff_file)
  mkdir -p -- ${f:h} && print -rn -- "$1" > $f || { _ui_err 'cannot hand the command to the prompt'; print -r -- "$1"; }
}

# precmd hook: put a handed-off command on the command line (never runs it)
cf::take_handoff() {
  local f=$(cf::handoff_file)
  [[ -f $f ]] || return 0
  local cmd=$(<$f)
  command rm -f -- $f
  [[ -n $cmd ]] && print -z -- "$cmd"
}
