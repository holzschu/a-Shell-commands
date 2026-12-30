#!/bin/bash
# Run a built Lynx module with a WasmKit runner that uses cwd/ as the guest root.
set -euo pipefail

runner=${1:?pass the absolute path to the WasmKit runner}
module=${2:?pass the absolute path to lynx.wasm}
work=${3:?pass a new directory for the fixture and receipts}

here=$(cd "$(dirname "$0")" && pwd)
app=${ASHELL_SOURCE:-"$here/../process-overlay"}
pin=$(<"$here/../rust-pkg/process-overlay-version")
mkdir "$work"
mkdir -p "$work/cwd/terminfo/78"
git -C "$app" show "${pin}:terminfo/78/xterm-256color" > "$work/cwd/terminfo/78/xterm-256color"
cd "$work"
mkdir -p cwd/scratch
printf '<html><body>Lynx local startup fixture</body></html>\n' > cwd/page.html
printf 'STARTFILE:file:///missing.html\n' > cwd/lynx.cfg
mkdir -p cwd/usr/local/etc
cp cwd/lynx.cfg cwd/usr/local/etc/lynx.cfg
printf 'STARTFILE:file:///page.html\n' > cwd/custom.cfg
: > cwd/empty.cfg

run() {
    local row=$1 status=0
    shift
    env -i HOME=/host TERM=xterm "$@" > "$row.stdout" 2> "$row.stderr" || status=$?
    printf '%s\n' "$status" > "$row.status"
    printf '%s exit=%s\n' "$row" "$status"
}

run control TMPDIR=./ "$runner" "$module" -cfg=./empty.cfg -dump ./page.html
run defaults TMPDIR=/host/tmp "$runner" "$module" -dump ./page.html
run unset "$runner" "$module" -dump ./page.html
run empty TMPDIR=/host/tmp "$runner" "$module" -cfg=./empty.cfg -dump ./page.html

run start-page TMPDIR=/host/tmp "$runner" "$module" -dump
run explicit LYNX_TEMP_SPACE=./scratch TMPDIR=/host/tmp "$runner" "$module" -cfg=./custom.cfg -dump
run env-config TMPDIR=./ LYNX_CFG=./custom.cfg "$runner" "$module" -dump
run explicit-tmp LYNX_TEMP_SPACE=./scratch TMPDIR=/host/tmp "$runner" "$module" -dump LYNXCFG:/
run valid-tmp TMPDIR=./scratch "$runner" "$module" -dump LYNXCFG:/
run bad-config TMPDIR=./ "$runner" "$module" -cfg=./absent.cfg -dump ./page.html
run bad-temp LYNX_TEMP_SPACE=./absent/child TMPDIR=./ "$runner" "$module" -dump ./page.html

for row in control defaults unset empty explicit env-config; do
    test "$(cat "$row.status")" = 0
    grep -Fxq '   Lynx local startup fixture' "$row.stdout"
done
for row in valid-tmp explicit-tmp; do
    test "$(cat "$row.status")" = 0
    grep -Fq "Using compiled defaults." "$row.stdout"
    # The debug host traces guest file opens. The page is gone after exit.
    grep -Eq 'path_open: path = (\./)?scratch/[^ ]+TMP\.html' "$row.stderr"
done
test "$(cat start-page.status)" = 0
grep -Fq 'file:///page.html' start-page.stdout
for row in defaults start-page empty; do
    if grep -Fq '/host/tmp' "$row.stderr"; then
        exit 1
    fi
done
test "$(cat bad-config.status)" = 1
grep -Fq 'Configuration file "./absent.cfg" is not available.' bad-config.stderr
test "$(cat bad-temp.status)" = 1
grep -Fq './absent/child/: No such directory' bad-temp.stderr
# Wait for the rendered start page before sending Lynx's unconditional quit key.
terminal() {
    expect -f - "$runner" "$module" "$@" <<'EXPECT'
set timeout 30
lassign $argv runner module
set extra [lrange $argv 2 end]
spawn -noecho /usr/bin/env -i HOME=/host TMPDIR=/host/tmp TERM=xterm-256color {*}$extra $runner $module
expect {
    -exact "Welcome" { send -- "Q\r" }
    eof { exit 1 }
    timeout { exit 1 }
}
expect {
    eof {}
    timeout { exit 1 }
}
set result [wait]
if {[lindex $result 2] != 0 || [lindex $result 3] != 0 || [llength $result] != 4} {
    exit 1
}
EXPECT
}
terminal > terminal.log 2>&1
terminal TERMINFO=/terminfo/ > terminfo.log 2>&1
grep -Eq 'path_open: path = terminfo/([.]/|/)*78/xterm-256color ' terminfo.log
echo 'PASS Lynx startup, local dump, and explicit paths'
