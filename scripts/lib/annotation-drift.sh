# shellcheck shell=bash
# annotation-drift.sh — classify the drift lines the Ubuntu packaging's
# `annotations --check` prints when the built .config disagrees with the
# packaged annotations. Sourced; pure functions, no side effects.
#
# The build overrides the packaging's pinned compiler (COMPILER_OVERRIDE or a
# newer native gcc). Compiler-capability symbols — CONFIG_CC_* — get their
# value from compiler feature tests (probes flip to y; flag-valued options
# like CONFIG_CC_OPT_INLINE_MEMSET take their compiler's flag string), so
# their drift is the compiler's doing, not a real config change: it is
# auto-repaired via the packaging's own annotations --write with the observed
# value. Two boundaries keep the repair honest:
#   - CONFIG_CC_HAS_* probes repair only to y — a probe flipping OFF under
#     the (newer) build compiler is not a capability bump.
#   - CONFIG_CC_OPTIMIZE_* stay fatal: they are USER-selectable choices
#     (init/Kconfig -O2 vs -Os vs -O3), not compiler feature tests.
# Anything outside the CONFIG_CC_* class is a real config change and must
# hard-fail the build.
#
# The quoted string values are stored verbatim: the drift line prints the
# .config representation ("..."), and the packaging tool's parsers keep those
# double quotes on BOTH sides (KConfig wraps the .config token in single
# quotes for literal_eval; Annotation literal_evals the policy dict, where
# the quotes are content) — so the comparison only agrees if the written
# value keeps them. Callers must pass the value with --write="$value" (equals
# form): a leading '-' would be parsed as a flag by the tool's argparse.
#
# parse_check_config_drift <output-of-annotations---check>
#   Prints one "option=value" pair per REPAIRABLE drift, and returns:
#     0  drift found, all of it repairable
#     1  no drift at all
#     2  drift found but NOT repairable (details on stderr)
parse_check_config_drift() {
  local out="$1" opt new repairable='' bad=0
  # Real line shape (from the first real builds):
  #   check-config: CONFIG_CC_HAS_KASAN_SW_TAGS changed from - to y: policy<...>)
  #   check-config: CONFIG_CC_OPT_INLINE_MEMSET changed from - to "-finline-stringops=memset": policy<...>)
  while IFS= read -r line; do
    # FROM may be a quoted string with spaces (e.g. a compiler version text);
    # TO runs to the line's ": policy<" boundary so string values keep spaces
    opt=$(printf '%s' "$line" | sed -nE 's/^check-config: (CONFIG_[A-Z0-9_]*) changed from ("[^"]*"|[^ ]*) to .*/\1/p')
    if [ -z "$opt" ]; then
      # a drift-shaped line the parser cannot extract must be FATAL, never
      # silently skipped: a silent skip returns 1 ("no drift") and the caller
      # dies with the misleading "prepare failed without config drift"
      case "$line" in
        'check-config: CONFIG_'*)
          echo "annotation-drift: unparseable config drift line is NOT auto-repairable: $line" >&2
          bad=1
          ;;
      esac
      continue
    fi
    new=$(printf '%s' "$line" | sed -nE 's/^check-config: '"$opt"' changed from ("[^"]*"|[^ ]*) to (.*): policy<.*$/\2/p')
    if [ -z "$new" ]; then
      echo "annotation-drift: unparseable config drift line is NOT auto-repairable: $line" >&2
      bad=1
      continue
    fi
    case "$opt" in
      CONFIG_CC_HAS_*)
        if [ "$new" = "y" ]; then
          repairable+="$opt=y"$'\n'
        else
          echo "annotation-drift: CONFIG_CC_HAS_* probe drifted to '$new' (only 'y' is repairable): $line" >&2
          bad=1
        fi
        ;;
      CONFIG_CC_OPTIMIZE_*)
        echo "annotation-drift: optimize-policy drift is a user config choice, NOT auto-repairable: $line" >&2
        bad=1
        ;;
      CONFIG_CC_*)
        # string values keep their quotes: --write stores verbatim and both
        # parsers compare the quoted form (see header)
        repairable+="$opt=$new"$'\n'
        ;;
      *)
        echo "annotation-drift: non-compiler config drift is NOT auto-repairable: $line" >&2
        bad=1
        ;;
    esac
  done <<EOF
$out
EOF
  # any non-repairable drift is fatal even if other probes were parseable:
  # the caller must never proceed past a build the packaging check rejects
  if [ "$bad" != 0 ]; then
    return 2
  fi
  if [ -n "$repairable" ]; then
    printf '%s' "$repairable"
    return 0
  fi
  return 1
}
