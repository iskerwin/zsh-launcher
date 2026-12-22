# command-finder/sources/scan.zsh

# One pass of awk over the CF_PATHS files for all three kinds of entry, so each file is read once:
#   A \x1f name \x1f description \x1f file \x1f line \x1f raw value     an alias line (sources/alias.zsh finishes it)
#   function \x1f ...                                                    as cf::source_function prints it
#   command \x1f ...                                                     as cf::source_command prints it
# What each kind reads is described in its own file.
cf::scan() {
  local -a files=( ${(f)"$(cf::files)"} )
  (( $#files )) || return 0

  $CF_AWK -v sep=$CF_SEP -v all="${CF_FUNCTION_ALL-}" '
  # ── aliases ──
  function alias_line(   name, line, desc, end, in_single, in_double, n, i, c, chars, raw) {
    if ($0 !~ /^[[:space:]]*alias[[:space:]]+[a-zA-Z0-9_.:-]+=/) return
    name = $0
    sub(/^[[:space:]]*alias[[:space:]]+/, "", name)
    sub(/=.*/, "", name)
    # The description follows the first # outside quotes that is preceded by whitespace; the value is between = and it
    line = $0; desc = ""; end = length(line) + 1
    in_single = 0; in_double = 0
    n = split(line, chars, "")
    for (i = 1; i <= n; i++) {
      c = chars[i]
      if (c == "\x27" && !in_double) in_single = !in_single
      else if (c == "\"" && !in_single) in_double = !in_double
      else if (c == "#" && !in_single && !in_double && i > 1 && chars[i-1] ~ /[[:space:]]/) {
        desc = substr(line, i + 1)
        sub(/^[[:space:]]+/, "", desc)
        sub(/[[:space:]]+$/, "", desc)
        end = i
        break
      }
    }
    raw = substr(line, index(line, "=") + 1, end - index(line, "=") - 1)
    sub(/[[:space:]]+$/, "", raw)
    printf "A%s%s%s%s%s%s%s%d%s%s\n", sep, name, sep, desc, sep, FILENAME, sep, FNR, sep, raw
  }

  # ── functions ──
  function emit(name) {
    if (name !~ /^_/ && name !~ /::/ && (fdesc != "" || (all != "" && FILENAME ~ all)))
      printf "function%s%s%s%s%s%s%s%s%s%d\n", sep, name, sep, fdesc, sep, usage, sep, FILENAME, sep, FNR
    fdesc = ""; usage = ""
  }
  function function_line(   t, name) {
    if ($0 ~ /^[[:space:]]*#[[:space:]]*@desc:/) {
      t = $0; sub(/^[[:space:]]*#[[:space:]]*@desc:[[:space:]]*/, "", t); fdesc = t; return
    }
    if ($0 ~ /^[[:space:]]*#[[:space:]]*@usage:/) {
      t = $0; sub(/^[[:space:]]*#[[:space:]]*@usage:[[:space:]]*/, "", t); usage = t; return
    }
    if ($0 ~ /^[[:space:]]*#/) return
    # An indented definition (inside an if, say) is listed only with its own @desc: helpers nested in a function are not
    if ($0 ~ /^[[:space:]]/ && fdesc == "") { usage = ""; return }
    if ($0 ~ /^[[:space:]]*[a-zA-Z0-9_:-]+[[:space:]]*\(\)/) {
      name = $0
      sub(/^[[:space:]]+/, "", name)
      sub(/[[:space:]]*\(.*/, "", name)
      emit(name)
      return
    }
    if ($0 ~ /^[[:space:]]*function[[:space:]]+[a-zA-Z0-9_:-]+/) {
      name = $0
      sub(/^[[:space:]]*function[[:space:]]+/, "", name)
      sub(/[[:space:]]*[({].*/, "", name)
      sub(/[[:space:]].*/, "", name)
      emit(name)
      return
    }
    if ($0 ~ /^[^#]/) { fdesc = ""; usage = "" }
  }

  # ── catalog lines ──
  function flush() {
    if (cmd != "")
      printf "command%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n", sep, cmd, sep, cdesc, sep, help, sep, file, sep, line, sep, kind, sep, group, sep, status
    cmd = ""
  }
  function value(s) {
    sub(/^#[ \t]*@[a-z]+:[ \t]*/, "", s); sub(/[ \t]+$/, "", s)
    return s
  }
  function command_line(   s, h) {
    if ($0 ~ /^#[ \t]*@kind:/) { flush(); kind = value($0); gsub(/[\/ \t]/, "-", kind); return }
    if ($0 ~ /^#[ \t]*@source:/) {
      if (cmd == "") return
      s = value($0)
      sub(/^~\//, ENVIRON["HOME"] "/", s)
      if (match(s, /:[0-9]+$/)) { file = substr(s, 1, RSTART - 1); line = substr(s, RSTART + 1) }
      else { file = s; line = 1 }
      return
    }
    if ($0 ~ /^#[ \t]*@group:/) { if (cmd != "") group = value($0); return }
    if ($0 ~ /^#[ \t]*@status:/) { if (cmd != "") status = value($0); return }
    if ($0 ~ /^#[ \t]*@help:/) {
      if (cmd == "") return
      # keep the indentation of the text: drop only the one space after the colon
      h = $0; sub(/^#[ \t]*@help: ?/, "", h); sub(/[ \t]+$/, "", h)
      help = help (help == "" ? "" : "\036") h
      return
    }
    if ($0 ~ /^#[ \t]+[^#═─ \t][^#]*[^# \t][ \t][ \t]+#[ \t]+[^ \t]/) {
      flush()
      match($0, /[ \t][ \t]+#[ \t]+/)
      cmd = substr($0, 2, RSTART - 2)
      sub(/^[ \t]+/, "", cmd); sub(/[ \t]+$/, "", cmd)
      cdesc = substr($0, RSTART + RLENGTH)
      sub(/[ \t]+$/, "", cdesc)
      help = ""; group = ""; status = ""; file = FILENAME; line = FNR
      return
    }
    # Anything else ends the entry: later directives do not attach to it
    flush()
  }

  FNR == 1 { fdesc = ""; usage = ""; flush(); kind = "" }
  { alias_line(); function_line(); command_line() }
  END { flush() }
  ' "${files[@]}"
}

# The scanned lines of one kind (A, function or command). Inside cf::collect the scan is done once and kept in
# _cf_scan; called alone (cf-doctor, tests) it scans for itself
cf::scanned() {
  local out
  if (( ${+_cf_scan} )); then out=$_cf_scan; else out=$(cf::scan); fi
  [[ -n $out ]] || return 0
  local -a rows=( ${(M)${(f)out}:#$1$CF_SEP*} )
  (( $#rows )) && print -rl -- $rows
  return 0
}
