# command-finder/sources/alias.zsh

# Only aliases defined in CF_PATHS and still active; the description is the trailing comment, the value comes from $aliases
# Output: alias \x1f name \x1f description \x1f expansion \x1f file \x1f line
cf::source_alias() {
  local name desc file line raw value
  local -A seen fallback entry
  # cf::scan reads the files: the description follows the first # outside quotes, the raw value is before it
  cf::scanned A |
  while IFS=$CF_SEP read -r _ name desc file line raw; do
    (( $+aliases[$name] )) || continue
    # An alias defined in several places (e.g. with and without eza): keep the one whose value matches the active value;
    # if none matches (unusual quoting), keep the first
    if [[ ${(Q)raw} == "$aliases[$name]" ]]; then
      (( $+seen[$name] )) && (( ! $+fallback[$name] )) && continue
      unset "fallback[$name]"
    else
      (( $+seen[$name] )) && continue
      fallback[$name]=1
    fi
    seen[$name]=1
    value=${aliases[$name]//[$'\t\n'$CF_SEP]/ }
    entry[$name]="alias$CF_SEP$name$CF_SEP$desc$CF_SEP$value$CF_SEP$file$CF_SEP$line"
  done
  (( ! $#entry )) || print -rl -- "${(@v)entry}"
}
