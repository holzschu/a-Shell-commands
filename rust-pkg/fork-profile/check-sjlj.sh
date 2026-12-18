#!/usr/bin/env bash
# Verify standardized SJLJ after Asyncify, indexing and wasm2c rewind.
set -euo pipefail
if [ "$#" -ne 4 ]; then
  printf 'Usage: %s PRODUCER ASHELL WASI_SDK WABT\n' "$0" >&2
  exit 2
fi
producer=$1 ashell=$2 sdk=$3 wabt=$4
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/ashell-fork-sjlj.XXXXXXXX")
printf 'SJLJ receipts: %s\n' "$work"
pin=$(<"$here/../process-overlay-version")
git -C "$ashell" archive "$pin" wasm-process | tar -xf - -C "$work"
cat > "$work/sjlj.c" <<'EOF'
#include <setjmp.h>
#include <unistd.h>

static jmp_buf saved;

int main(void) {
    volatile int result = 0;
    if (setjmp(saved) == 0) {
        pid_t pid = fork();
        if (pid < 0) return 42;
        result = pid == 0 ? 37 : 38;
        longjmp(saved, 1);
    }
    return result;
}
EOF
"$sdk/bin/clang" -Oz -mllvm -wasm-enable-sjlj -D_DEFAULT_SOURCE \
  -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -I"$work/wasm-process/include" \
  "$work/sjlj.c" "$work/wasm-process/fork.c" \
  -Wl,--export=__stack_pointer -lsetjmp -o "$work/raw.wasm"
wasm-opt "$work/raw.wasm" --all-features --disable-compact-imports --asyncify \
  --pass-arg=asyncify-imports@ashell_v1.process_fork --translate-to-exnref \
  -o "$work/standard.wasm"
wasm-tools validate "$work/standard.wasm"
if "$producer" "$work/standard.wasm" "$work/default.wasm" > "$work/default.err" 2>&1; then exit 1; fi
test ! -e "$work/default.wasm"
grep -F 'exceptions proposal not enabled' "$work/default.err"
if "$producer" --standard-eh "$work/raw.wasm" "$work/legacy.wasm" > "$work/legacy.err" 2>&1; then exit 1; fi
test ! -e "$work/legacy.wasm"
grep -F 'legacy_exceptions' "$work/legacy.err"
# Both modules below validate, but the opt-in profile forbids exception references.
wasm-tools print "$work/standard.wasm" > "$work/standard.wat"
reject() {
  local name=$1 field=$2 diagnosis=$3
  awk -v field="$field" '/^\)$/ { print field } { print }' "$work/standard.wat" > "$work/$name.wat"
  wasm-tools parse "$work/$name.wat" -o "$work/$name.wasm"
  wasm-tools validate "$work/$name.wasm"
  if "$producer" --standard-eh "$work/$name.wasm" "$work/$name.out" > "$work/$name.err" 2>&1; then exit 1; fi
  test ! -e "$work/$name.out"
  grep -F "$diagnosis" "$work/$name.err"
}
reject tag-ref '  (tag (param externref))' 'exception tag payload contains a reference'
reject catch-ref '  (func (block (result exnref) (try_table (catch_all_ref 0)) unreachable) drop)' \
  'exception reference catch is not supported across fork'
reject delayed-rethrow '  (func (block (result exnref) (try_table (catch_all_ref 0)) unreachable) nop throw_ref)' \
  'without immediate rethrow'
reject unpaired-rethrow '  (func ref.null exn throw_ref)' 'without immediate catch'
# A reference from catch_all_ref may flow straight into throw_ref. No call
# or stack capture can observe the reference between the catch and rethrow.
awk '/^\)$/ { print "  (func (block (result exnref) (try_table (catch_all_ref 0)) unreachable) throw_ref)" } { print }' \
  "$work/standard.wat" > "$work/immediate-rethrow.wat"
wasm-tools parse "$work/immediate-rethrow.wat" -o "$work/immediate-rethrow.wasm"
"$producer" --standard-eh "$work/immediate-rethrow.wasm" "$work/immediate-rethrow.indexed.wasm"
wasm-tools validate "$work/immediate-rethrow.indexed.wasm"
"$producer" --standard-eh "$work/standard.wasm" "$work/indexed.wasm"
wasm-tools validate "$work/indexed.wasm"
"$wabt/bin/wasm2c" -n sjlj "$work/indexed.wasm" -o "$work/sjlj-indexed.c"
rt=$wabt/share/wabt/wasm2c
cc -Oz -I"$work" -I"$wabt/include" -I"$rt" \
  "$here/sjlj-host.c" "$work/sjlj-indexed.c" \
  "$rt/wasm-rt-impl.c" "$rt/wasm-rt-mem-impl.c" "$rt/wasm-rt-exceptions-impl.c" -o "$work/run"
"$work/run" > "$work/run.out"
printf '%s\n' 'fork_result=0 unwind_entries=0 rewinds=1 exit=37' \
  'fork_result=17 unwind_entries=1 rewinds=1 exit=38' > "$work/expected"
diff -u "$work/expected" "$work/run.out"
printf 'fork-profile-standard-sjlj-ok\n'
