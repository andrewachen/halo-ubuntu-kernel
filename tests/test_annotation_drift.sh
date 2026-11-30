# annotation-drift parser tests — sourced by run-tests.sh.
. scripts/lib/annotation-drift.sh

DRIFT_SAMPLE='check-config: loading annotations from /src/debian.hwe-7.0/config/annotations
check-config: CONFIG_CC_HAS_KASAN_SW_TAGS changed from - to y: policy<{'"'"'amd64'"'"': '"'"'-'"'"', '"'"'arm64'"'"': '"'"'y'"'"'}>)
check-config: CONFIG_CC_HAS_MIN_FUNCTION_ALIGNMENT changed from - to y: policy<{'"'"'amd64'"'"': '"'"'-'"'"', '"'"'arm64'"'"': '"'"'-'"'"', '"'"'armhf'"'"': '"'"'-'"'"', '"'"'ppc64el'"'"': '"'"'-'"'"', '"'"'riscv64'"'"': '"'"'-'"'"', '"'"'s390x'"'"': '"'"'-'"'"'}>)
check-config: CONFIG_CC_HAS_SANE_FUNCTION_ALIGNMENT changed from - to y: policy<{'"'"'amd64'"'"': '"'"'-'"'"', '"'"'arm64'"'"': '"'"'-'"'"', '"'"'armhf'"'"': '"'"'-'"'"', '"'"'ppc64el'"'"': '"'"'-'"'"', '"'"'riscv64'"'"': '"'"'-'"'"', '"'"'s390x'"'"': '"'"'-'"'"'}>)
check-config: 3 config options have changed'

test_drift_parses_real_cc_has_sample() {
  local out rc
  out=$(parse_check_config_drift "$DRIFT_SAMPLE"); rc=$?
  assert_eq "$rc" 0 "repairable drift returns 0" &&
    assert_eq "$out" "$(printf 'CONFIG_CC_HAS_KASAN_SW_TAGS=y\nCONFIG_CC_HAS_MIN_FUNCTION_ALIGNMENT=y\nCONFIG_CC_HAS_SANE_FUNCTION_ALIGNMENT=y')" "three probes parsed"
}

test_drift_no_drift_returns_1() {
  local out rc sample
  sample=$(printf 'check-config: loading annotations from /x\ncheck-config: no config options have changed\n')
  out=$(parse_check_config_drift "$sample"); rc=$?
  assert_eq "$rc" 1 "no drift returns 1" && assert_eq "$out" "" "no pairs printed"
}

test_drift_rejects_non_probe_drift() {
  # even with repairable probes present, one non-probe drift must make the
  # verdict fatal (rc=2) and print NOTHING repairable — the caller must abort
  local out rc d sample
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  sample=$(printf '%s\ncheck-config: CONFIG_KASAN_SW_TAGS changed from - to y: policy<...>\n' "$DRIFT_SAMPLE")
  out=$(parse_check_config_drift "$sample" 2>"$d/err"); rc=$?
  assert_eq "$rc" 2 "non-probe drift is fatal" && assert_eq "$out" "" "no repairable output on fatal verdict" &&
    grep -q "NOT auto-repairable" "$d/err"
}

test_drift_rejects_probe_to_n() {
  local out rc d sample
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  sample=$(printf 'check-config: CONFIG_CC_HAS_KASAN_SW_TAGS changed from y to n: policy<...>\n')
  out=$(parse_check_config_drift "$sample" 2>"$d/err"); rc=$?
  assert_eq "$rc" 2 "probe drifting to n is fatal" && assert_eq "$out" "" "nothing repairable printed"
}

# Real noble failure (2026-11-25 onward, ABI 38 -> 44.44 + gcc-14 override):
# three CC_HAS_* probes to y, plus a string-valued compiler option. Every
# CONFIG_CC_* symbol's value comes from compiler feature tests, so the whole
# class is compiler-capability drift and repairs to the observed value.
DRIFT_SAMPLE_44='check-config: loading annotations from /src/debian.hwe-7.0/config/annotations
check-config: CONFIG_CC_HAS_KASAN_SW_TAGS changed from - to y: policy<{'"'"'amd64'"'"': '"'"'-'"'"', '"'"'arm64'"'"': '"'"'y'"'"'}>)
check-config: CONFIG_CC_HAS_MIN_FUNCTION_ALIGNMENT changed from - to y: policy<{'"'"'amd64'"'"': '"'"'-'"'"', '"'"'arm64'"'"': '"'"'-'"'"', '"'"'armhf'"'"': '"'"'-'"'"', '"'"'ppc64el'"'"': '"'"'-'"'"', '"'"'riscv64'"'"': '"'"'-'"'"', '"'"'s390x'"'"': '"'"'-'"'"'}>)
check-config: CONFIG_CC_HAS_SANE_FUNCTION_ALIGNMENT changed from - to y: policy<{'"'"'amd64'"'"': '"'"'-'"'"', '"'"'arm64'"'"': '"'"'-'"'"', '"'"'armhf'"'"': '"'"'-'"'"', '"'"'ppc64el'"'"': '"'"'-'"'"', '"'"'riscv64'"'"': '"'"'-'"'"', '"'"'s390x'"'"': '"'"'-'"'"'}>)
check-config: CONFIG_CC_OPT_INLINE_MEMSET changed from - to "-finline-stringops=memset": policy<{'"'"'amd64'"'"': '"'"'-'"'"', '"'"'arm64'"'"': '"'"'-'"'"', '"'"'armhf'"'"': '"'"'-'"'"', '"'"'ppc64el'"'"': '"'"'-'"'"', '"'"'riscv64'"'"': '"'"'-'"'"', '"'"'s390x'"'"': '"'"'-'"'"'}>)
check-config: 4 config options have changed'

test_drift_repairs_real_abi44_sample() {
  local out rc
  out=$(parse_check_config_drift "$DRIFT_SAMPLE_44"); rc=$?
  assert_eq "$rc" 0 "all-CC drift returns 0" &&
    assert_eq "$out" "$(printf 'CONFIG_CC_HAS_KASAN_SW_TAGS=y\nCONFIG_CC_HAS_MIN_FUNCTION_ALIGNMENT=y\nCONFIG_CC_HAS_SANE_FUNCTION_ALIGNMENT=y\nCONFIG_CC_OPT_INLINE_MEMSET="-finline-stringops=memset"')" "four pairs, string value keeps its quotes"
}

test_drift_repairs_cc_string_option_to_observed_value() {
  local out rc sample
  sample=$(printf 'check-config: CONFIG_CC_IMPLICIT_FALLTHROUGH changed from - to "-Wimplicit-fallthrough=5": policy<...>\n')
  out=$(parse_check_config_drift "$sample"); rc=$?
  assert_eq "$rc" 0 "CC_* string drift is repairable" &&
    assert_eq "$out" 'CONFIG_CC_IMPLICIT_FALLTHROUGH="-Wimplicit-fallthrough=5"' "observed value keeps its quotes"
}

test_drift_rejects_cc_optimize_policy_drift() {
  # CONFIG_CC_OPTIMIZE_FOR_* are USER-selectable choices (init/Kconfig -O2 vs
  # -Os), not compiler feature tests — their drift is a real config change
  local out rc d sample
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  sample=$(printf 'check-config: CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE changed from y to n: policy<...>\n')
  out=$(parse_check_config_drift "$sample" 2>"$d/err"); rc=$?
  assert_eq "$rc" 2 "optimize-policy drift is fatal" && assert_eq "$out" "" "nothing repairable printed" &&
    grep -q "NOT auto-repairable" "$d/err"
}

test_drift_repairs_to_value_containing_spaces() {
  # a future flag-valued CC option may carry multiple flags: the value must
  # be captured whole (up to the drift line's ": policy<" boundary)
  local out rc sample
  sample=$(printf 'check-config: CONFIG_CC_OPT_FUTURE changed from - to "-mfoo -mbar": policy<{'"'"'amd64'"'"': '"'"'-'"'"'}>\n')
  out=$(parse_check_config_drift "$sample"); rc=$?
  assert_eq "$rc" 0 "space-valued drift is repairable" &&
    assert_eq "$out" 'CONFIG_CC_OPT_FUTURE="-mfoo -mbar"' "value captured whole, quotes kept"
}

test_drift_parses_quoted_from_value() {
  # a FROM value with spaces (e.g. a compiler version string) must not make
  # the line unparseable
  local out rc sample
  sample=$(printf 'check-config: CONFIG_CC_VERSION_TEXT changed from "gcc (Ubuntu 13.3.0) 13.3.0" to "gcc (Ubuntu 14.2.0) 14.2.0": policy<{'"'"'amd64'"'"': '"'"'-'"'"'}>\n')
  out=$(parse_check_config_drift "$sample"); rc=$?
  assert_eq "$rc" 0 "quoted FROM value parses" &&
    assert_eq "$out" 'CONFIG_CC_VERSION_TEXT="gcc (Ubuntu 14.2.0) 14.2.0"' "TO value keeps its quotes"
}

test_drift_fatal_on_unparseable_drift_line() {
  # a drift-shaped line the parser cannot extract must be FATAL, never
  # silently skipped: a silent skip returns 1 ("no drift") and the build dies
  # with the misleading "prepare failed without config drift"
  local out rc d sample
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  sample=$(printf 'check-config: CONFIG_CC_FUTURE changed from - to\n')
  out=$(parse_check_config_drift "$sample" 2>"$d/err"); rc=$?
  assert_eq "$rc" 2 "unparseable drift line is fatal" && assert_eq "$out" "" "nothing repairable printed" &&
    grep -q "NOT auto-repairable" "$d/err"
}

test_drift_ignores_non_check_lines() {
  local out rc sample
  sample=$(printf 'make[1]: Entering directory\nsome random build noise\n')
  out=$(parse_check_config_drift "$sample"); rc=$?
  assert_eq "$rc" 1 "noise is not drift"
}
