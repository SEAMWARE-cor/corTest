#!/bin/bash
# Copyright 2026 Seamware
#
# selfTest.sh - corTest and its tools, tested: every check runs the tool of this checkout on a repo of its own, made
# here in a temporary directory, and looks at the exit code and the output.
#
#   test/selfTest.sh           a line per check, 'N checks, M failed' last; exit code 1 if any failed
#
# COR_TEST_NO_REAP: a corTest run kills an earlier run's leftovers (of the same repo) - never from here.
#
here="$(cd "$(dirname "$0")" && pwd)"
tools="$(dirname "$here")"
work="$(mktemp -d "${TMPDIR:-/tmp}/corTestSelf.XXXXXX")"
checks=0
failed=0

export COR_TEST_NO_REAP=on COR_TEST_FOLLOW=off COR_TEST_LOG="$work/corTest.log" COR_TEST_BROKER_LOGS="$work/logs/*.log"
export CORJSON="${CORJSON:-$(command -v true)}"          # corTest does not run without the corJson tool; no check here gives it JSON
unset COR_TEST_FUNCTIONS COR_TEST_PARAMS COR_TEST_FEATURES CORTEST_SKIP COR_REGEN_TOOL

trap 'rm -rf "$work"' EXIT


# -----------------------------------------------------------------------------
#
# run <command...> - its output (stdout and stderr) in $out, its exit code in $rc
#
run() {
  out="$("$@" 2>&1)"
  rc=$?
}

ct() {
  run "$tools/corTest" --noColor "$@"
}

result() {                 # result <0: ok> <title>
  checks=$((checks + 1))
  if [ "$1" == 0 ]; then
    echo "ok    $2"
  else
    failed=$((failed + 1))
    echo "FAIL  $2 (exit code $rc)"
    sed 's/^/      | /' <<< "$out"
  fi
}

#
# expect <title> <exit code> [<text that must be in the output, or !text that must not>...]
#
expect() {
  local title="$1" wanted="$2" bad=0 text
  shift 2

  [ "$rc" == "$wanted" ] || bad=1
  for text in "$@"; do
    if [ "${text:0:1}" == "!" ]; then
      grep -qF -- "${text:1}" <<< "$out" && bad=1
    else
      grep -qF -- "$text" <<< "$out" || bad=1
    fi
  done

  result $bad "$title"
}

#
# repo <name> - an empty repo, and the working directory
#
repo() {
  mkdir -p "$work/$1/test/funcTests/cases"
  cd "$work/$1" || exit 1
  touch test/funcTests/corTestFunctions.sh       # what makes a directory a repo for corTest; it may be empty
}

#
# testMake <name> <RUN> <EXPECT> [<INIT> [<TEARDOWN> [<TAGS> [<comment>]]]]
#
testMake() {
  printf '%s\n--NAME--\nthe test %s\n\n--TAGS--\n%s\n\n--INIT--\n%s\n\n--RUN--\n%s\n\n--EXPECT--\n%s\n--TEARDOWN--\n%s\n' \
         "$7" "$1" "$6" "$4" "$2" "$3" "$5" > "test/funcTests/cases/$1.test"
}


# -----------------------------------------------------------------------------
#
# corDiff
#
diffOf() {                 # diffOf <reference> <input>
  run "$tools/corDiff" -r "$1" -i "$2"
}

cd "$here" || exit 1
diffOf reference.txt input_ok.txt;             expect "corDiff: REGEX and #SORT, matching"                      0
diffOf reference.txt input_fail.txt;           expect "corDiff: REGEX and #SORT, not matching"                  1 "WRONG"
diffOf regex_reference.txt regex_ok.txt;       expect "corDiff: several REGEXes on a line, parentheses"         0
diffOf regex_reference.txt regex_fail.txt;     expect "corDiff: several REGEXes on a line, not matching"        1
diffOf steps_reference.txt steps_regex.txt;    expect "corDiff: lines that match their REGEX are no difference" 1 "+Content-Length: 0" "!urn:E2"
diffOf steps_reference.txt steps_changed.txt;  expect "corDiff: a line changed, its step named"                 1 "02. Create E2" "-Location: /ngsi-ld/v1/entities/urn:E2" "+Location: /ngsi-ld/v1/entities/urn:E3" "!-Date"
diffOf steps_reference.txt steps_removed.txt;  expect "corDiff: a line missing"                                 1 "-Location: /ngsi-ld/v1/entities/urn:E1"
diffOf steps_reference.txt steps_insertion.txt; expect "corDiff: lines added - only they are a difference"      1 "@@" "!-Location"
diffOf steps_reference.txt no-such-file;       expect "corDiff: no such file"                                   2

printf 'a\nb\n' > "$work/ab"; printf 'b\na\n' > "$work/ba"; printf '#SORT_START\na\nb\n#SORT_END\n' > "$work/sab"; printf 'a REGEX([0-9]+) b\n' > "$work/re"
printf 'a 12 b\n' > "$work/re1"; printf 'a 12 bc\n' > "$work/re2"; printf 'xa 12 b\n' > "$work/re3"; : > "$work/empty"
diffOf "$work/ab" "$work/ba";                  expect "corDiff: another order, not in a #SORT block"            1
diffOf "$work/sab" "$work/ba";                 expect "corDiff: another order, in a #SORT block"                0
diffOf "$work/re" "$work/re1";                 expect "corDiff: a REGEX in a line"                              0
diffOf "$work/re" "$work/re2";                 expect "corDiff: text after what a REGEX line expects"           1
diffOf "$work/re" "$work/re3";                 expect "corDiff: text before what a REGEX line expects"          1
diffOf "$work/ab" "$work/empty";               expect "corDiff: nothing where something is expected"            1
diffOf "$work/empty" "$work/ab";               expect "corDiff: something where nothing is expected"            1
diffOf "$work/empty" "$work/empty";            expect "corDiff: nothing, as expected"                           0


# -----------------------------------------------------------------------------
#
# corTest - passing, failing, and what a failure leaves
#
mkdir "$work/none" && cd "$work/none" || exit 1
ct;                                            expect "no repo here"                                            1 "no test repo here"

repo basic
testMake good 'echo hello; echo "at $(date)"' $'hello\nat REGEX(.*)'
ct;                                            expect "a test that passes"                                      0 "good" "1 tests: 1 passed"
result "$(ls test/funcTests/cases | grep -v '\.test$' | wc -l)"                                                      "a test that passes leaves no files"
ct --keep;                                     expect "--keep"                                                  0 "1 passed"
result "$([ -f test/funcTests/cases/good.out ]; echo $?)"                                                            "--keep: the output is kept"

testMake wrong 'echo hello' 'goodbye'
ct;                                            expect "one passes, one fails"                                   1 "2 tests: 1 passed, 1 failed" "wrong.test"
result "$([ -s test/funcTests/cases/wrong.diff ] && [ -f test/funcTests/cases/wrong.out ]; echo $?)"                 "a failure leaves its output and the difference"
ct good;                                       expect "one test, by its name"                                   0 "1 tests: 1 passed"
ct test/funcTests/cases/good.test;             expect "one test, by its file"                                   0 "1 tests: 1 passed"
ct test/funcTests/cases;                       expect "a directory of tests"                                    1 "2 tests"
ct nosuchtest;                                 result "$([ "$rc" != 0 ]; echo $?)"                                   "a test that does not exist is an error"
ct --nosuchoption;                             result "$([ "$rc" != 0 ]; echo $?)"                                   "an option that does not exist is an error"
ct -u;                                         expect "the usage"                                               0 "--skip-tags" "--maxTries"


#
# The sections
#
repo sections
testMake order 'cat f' $'init\nrun' 'echo init > f; echo run >> f' 'cat f > torndown; rm f'
ct;                                            expect "INIT, RUN, TEARDOWN - in that order"                     0 "1 passed"
result "$([ -f torndown ] && [ ! -f f ]; echo $?)"                                                                   "TEARDOWN has run"
testMake order 'echo x' 'y' '' 'touch torndown2'
ct;                                            expect "a failing test"                                          1 "1 failed"
result "$([ -f torndown2 ]; echo $?)"                                                                                "TEARDOWN runs after a failure too"

repo stderr
testMake runerr 'echo out; echo oops >&2' 'out'
ct;                                            expect "something on RUN's stderr is a failure"                  1 "stderr"
repo initerr
testMake initerr 'echo out' 'out' 'echo oops >&2'
ct;                                            expect "something on INIT's stderr is a failure"                 1 "INIT"

repo malformed
testMake noteardown 'echo x' 'x'
sed -i '/^--TEARDOWN--$/d' test/funcTests/cases/noteardown.test
ct;                                            expect "a test without --TEARDOWN-- is refused"                  1 "TEARDOWN" "!1 passed"
testMake noteardown 'touch ran; echo x' 'x'
sed -i '/^--TEARDOWN--$/d' test/funcTests/cases/noteardown.test
ct;                                            result "$([ ! -f ran ]; echo $?)"                                     "... and has not been run"

repo progress
testMake slow $'[ -e /dev/fd/3 ] && echo "half way" >&3\necho done' 'done'
ct;                                            expect "file descriptor 3 is the console, not the output"        0 "half way" "1 passed"


# -----------------------------------------------------------------------------
#
# Which tests run
#
repo select
for t in a b c d; do testMake $t "echo $t >> ran; echo $t" $t '' '' "all tag$t"; done
sel() {                    # sel <title> <the tests that run, in order> <options...>
  local title="$1" wanted="$2"
  shift 2
  : > ran
  ct "$@"
  local got="$(tr -d '\n' < ran)"
  [ "$got" == "$wanted" ]; local bad=$?
  [ $bad == 0 ] || out="ran '$got', not '$wanted'"$'\n'"$out"
  result $bad "$title"
}
sel "all of them"               abcd
sel "--fromIx"                  cd    --fromIx 3
sel "--toIx"                    ab    --toIx 2
sel "--fromIx and --toIx"       bc    --fromIx 2 --toIx 3
sel "--ix"                      acd   --ix 1,3-4
sel "--skip"                    ad    --skip 2-3
sel "--skipNames"               bcd   --skipNames a
sel "--skipNames, a glob"       ''    --skipNames '*'
sel "--skipNames, a glob of some" ab  --skipNames '[cd].test'
CORTEST_SKIP="b cases/c" sel "CORTEST_SKIP" ad
sel "--tags"                    bd    --tags tagb,tagd
sel "--skip-tags"               acd   --skip-tags tagb
sel "--match"                   c     --match 'c.test'
sel "--filter"                  a     --filter 'a*.test'
sel "--dryrun runs nothing"     ''    --dryrun
ct --skip 2;                                   expect "a skipped test is counted as skipped"                    0 "3 passed" "1 skipped"
ct --dryrun -v;                                expect "--dryrun -v names the tests"                             0 "the test a" "the test d"

testMake b 'echo b >> ran; echo wrong' b
sel "--stopOnError"             ab    --stopOnError
ct --stopOnError;                              result "$([ "$rc" != 0 ]; echo $?)"                                   "--stopOnError: the exit code says it failed"

repo retry
testMake flaky 'echo x >> tries; [ "$(wc -l < tries)" -ge 3 ] && echo ok || echo no' ok
ct --maxTries 2;                               expect "--maxTries: not enough of them"                          1 "1 failed"
rm tries
ct --maxTries 3;                               expect "--maxTries: the third passes"                            0 "1 passed"


# -----------------------------------------------------------------------------
#
# The repo's own functions, options and features
#
repo own
cat > test/funcTests/corTestFunctions.sh <<'EOF'
greet() { echo "hello $WHO"; }
EOF
cat > test/funcTests/corTestParams.sh <<'EOF'
corCliParamAdd "--who" "WHO" "world" "whom to greet" "WHO"
export COR_TEST_FEATURES="FAST SMALL"
EOF
testMake greeting 'greet' 'hello world'
ct;                                            expect "the repo's function, its option's default"               0 "1 passed"
ct --who moon;                                 expect "the repo's option"                                       1 "1 failed"
ct -u;                                         expect "the usage shows the repo's option"                       0 "--who"

testMake greeting 'echo x' x '' '' '' '# REQUIRE_FEATURE: FAST SMALL'
testMake other    'echo x' x '' '' '' '# REQUIRE_FEATURE: FAST BIG'
testMake third    'echo x' x '' '' '' '# SKIP_FEATURE: SMALL'
ct;                                            expect "REQUIRE_FEATURE and SKIP_FEATURE: not in the run at all"  0 "1 tests: 1 passed" "!skipped"
testMake greeting 'echo x' x '' '' '' '# REQUIRE_WHO: world sun'
testMake other    'echo x' x '' '' '' '# REQUIRE_WHO: moon'
testMake third    'echo x' x '' '' '' '# SKIP_WHO: world'
ct;                                            expect "REQUIRE_<option> is out of the run, SKIP_<option> skipped" 0 "1 passed" "1 skipped"


# -----------------------------------------------------------------------------
#
# --regen: an empty --EXPECT-- filled from the output
#
repo regen
testMake new $'echo one\necho two' ''
ct --regen;                                    result "$(sed -n '/^--EXPECT--$/,/^--TEARDOWN--$/p' test/funcTests/cases/new.test | tr '\n' ' ' | grep -q '^--EXPECT-- one two *--TEARDOWN-- $'; echo $?)" "--regen fills an empty --EXPECT--"
ct;                                            expect "... and the test passes"                                 0 "1 passed"


echo "$checks checks, $failed failed"
[ "$failed" == 0 ]
