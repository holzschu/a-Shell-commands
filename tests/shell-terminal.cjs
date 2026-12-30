// Run a built shell through its normal CLI with a Preview 1 terminal fixture.
// Usage: node --no-warnings tests/shell-terminal.cjs bash|zsh WASM
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const { WASI } = require('node:wasi');

const [shell, image, mode, ...args] = process.argv.slice(2);
if (!mode) {
    assert(['bash', 'zsh'].includes(shell));
    const startup = shell === 'bash' ? ['--noprofile', '--norc'] : ['-f'];
    const run = (mode, input, ...args) => {
        const result = spawnSync(process.execPath, [
            '--no-warnings', __filename, shell, image, mode, ...startup, ...args,
        ], { input, encoding: 'utf8', timeout: 5000 });
        if (result.error) throw result.error;
        assert.equal(result.status, 0, result.stderr);
        return result;
    };
    const piped = run('pipe', 'printf "pipe:%s\\n" "$-"\n');
    assert.match(piped.stdout, /^pipe:[^i\n]*\n$/);
    assert.equal(piped.stderr, '');

    const command = run('tty', '', '-c', 'printf "batch:%s\\n" "$-"');
    assert.match(command.stdout, /^batch:[^i\n]*\n$/);
    assert.equal(command.stderr, '');

    const terminal = run('tty', [
        'PS1="ashell-""probe> "; printf "interactive:%s\\n" "$-"',
        'probe() { printf "completion:%s\\n" "$1"; }',
        shell === 'bash' ? 'complete -W unique-completion probe' :
            "compctl -k '(unique-completion)' probe",
        'probe unique-c\t',
        'printf "editing:%s\\n" ediX\x7fted',
        ...(shell === 'zsh' ? ['exec 2>&1', 'PS1="after-""redirect> "'] : []),
        'exit 0',
        '',
    ].join('\n'));
    assert.match(terminal.stderr, /ashell-probe> /);
    if (shell === 'zsh') {
        assert.match(terminal.stderr, /after-redirect> /);
        assert.doesNotMatch(terminal.stdout, /after-redirect> /);
    }
    assert.match(terminal.stdout, /^interactive:[^\n]*i/m);
    assert.match(terminal.stdout, /^completion:unique-completion$/m, terminal.stderr);
    assert.match(terminal.stdout, /^editing:edited$/m);
    console.log(`PASS ${shell} automatic prompt, editing, Tab completion, pipe and -c`);
    return;
}

const wasi = new WASI({
    version: 'preview1', args: [shell, ...args],
    env: { HOME: '/', TERM: 'xterm-256color' },
    preopens: { '/': process.cwd() }, returnOnExit: true,
});
const moduleImage = new WebAssembly.Module(fs.readFileSync(image));
const ashell = {};
// Keep Node's underlying stdio alive while the guest still has aliases.
const aliases = new Map([[0, 0], [1, 1], [2, 2]]);
const resolve = (fd) => aliases.get(fd) ?? (fd < 3 ? -1 : fd);
const terminal = (fd) => mode === 'tty' && resolve(fd) >= 0 && resolve(fd) <= 2;
const wasiImports = { ...wasi.wasiImport };
for (const name of ['fd_read', 'fd_filestat_get', 'fd_fdstat_set_flags']) {
    wasiImports[name] = (fd, ...args) => wasi.wasiImport[name](resolve(fd), ...args);
}
// The app reads display output on stdout and stderr only. Writes to a
// duplicate of the input socket do not reach the user's terminal.
wasiImports.fd_write = (fd, ...args) =>
    resolve(fd) === 0 ? 8 : wasi.wasiImport.fd_write(resolve(fd), ...args);
wasiImports.fd_fdstat_get = (fd, out) => {
    const status = wasi.wasiImport.fd_fdstat_get(resolve(fd), out);
    if (status === 0 && terminal(fd)) {
        const data = memory();
        // The transport can be a socket even when the host exposes a terminal.
        data[out] = 6; // socket stream
        data.writeBigUInt64LE(data.readBigUInt64LE(out + 8) | 66n, out + 8);
    }
    return status;
};
wasiImports.fd_close = (fd) => aliases.delete(fd) ? 0 : wasi.wasiImport.fd_close(fd);

const noEntry = -44;
const notImplemented = -52;
const notTerminal = -59;
const pid = 42;
// Darwin-compatible termios wire record used by the pinned process overlay.
const attrs = Buffer.alloc(44);
attrs.writeUInt32LE(0x100, 0); // ICRNL
attrs.writeUInt32LE(0x3, 4);   // OPOST | ONLCR
attrs.writeUInt32LE(0x300, 8); // CS8
attrs.writeUInt32LE(0x588, 12); // ECHO | ISIG | ICANON | IEXTEN
for (const [index, value] of [[0, 4], [3, 127], [5, 21], [8, 3], [9, 28], [16, 1]]) {
    attrs[16 + index] = value;
}
attrs.writeUInt32LE(38400, 36);
attrs.writeUInt32LE(38400, 40);
const memory = () => Buffer.from(instance.exports.memory.buffer);
for (const { module, name } of WebAssembly.Module.imports(moduleImage)) {
    if (module === 'ashell_v1') ashell[name] = () => notImplemented;
}
Object.assign(ashell, {
    process_control(op) {
        if ([0, 1, 2, 4].includes(op)) return pid;
        if ([3, 6, 7, 10, 11, 12].includes(op)) return 0;
        return notImplemented;
    },
    process_identity(ptr) {
        memory().fill(0, ptr, ptr + 16);
        return 0;
    },
    process_has_root: () => 0,
    process_has_cwd: () => 0,
    process_stat_at: () => noEntry,
    process_fstat(fd, ptr) {
        const data = memory();
        data.fill(0, ptr, ptr + 104);
        data.writeUInt32LE(terminal(fd) ? 0o20600 : 0o10600, ptr + 80);
        return 0;
    },
    process_exec_at: () => noEntry,
    process_fd_flags: () => 0,
    process_dup(source, minimum) {
        if (resolve(source) < 0) return -8;
        let target = Math.max(100, minimum);
        while (aliases.has(target)) target++;
        aliases.set(target, resolve(source));
        return target;
    },
    process_dup2(source, target) {
        if (resolve(source) < 0) return -8;
        aliases.set(target, resolve(source));
        return 0;
    },
    process_tty(op, fd, value, ptr) {
        if (!terminal(fd)) return notTerminal;
        switch (op) {
        case 0: attrs.copy(memory(), ptr); return 0;
        case 1: memory().copy(attrs, 0, ptr, ptr + attrs.length); return 0;
        case 2: return pid;
        case 3: return 0;
        default: return notImplemented;
        }
    },
});

const instance = new WebAssembly.Instance(moduleImage, {
    wasi_snapshot_preview1: wasiImports,
    ashell_v1: ashell,
});
process.exitCode = wasi.start(instance);
