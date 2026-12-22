# command-finder/sources/function.zsh

# Describe a function with "# @desc: ..." and "# @usage: ..." comments right above it
# Only functions with @desc are listed, except in files whose path matches the awk regex
# CF_FUNCTION_ALL (empty by default), where every public function is listed.
# Internal functions (starting with _ or containing ::) are always skipped
# Output: function \x1f name \x1f description \x1f usage \x1f file \x1f line
cf::source_function() {
  cf::scanned function   # the awk is in sources/scan.zsh
}
