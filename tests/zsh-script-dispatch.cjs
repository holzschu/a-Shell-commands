// Run a real Zsh WASM image against a Preview 1 filesystem and a narrow
// native-command broker fixture. Usage: node --no-warnings FILE ZSH.wasm
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { WASI } = require('node:wasi');

const [image, cwd, command] = process.argv.slice(2);
if (!cwd) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'zsh-script-dispatch-'));
    const body = '[ "$#" -eq 2 ] || exit 99\nread -r line\nprintf "%s|%s|%s|%s\\n" "$0" "$1" "$2" "$line"\nexit 23\n';
    const files = {
        wrapper: '#!/bin/sh\n' + body,
        option: '#!/bin/sh -e\ncase $- in *e*) ;; *) exit 98 ;; esac\n' + body,
        spaced: '#! /bin/sh -e\ncase $- in *e*) ;; *) exit 98 ;; esac\n' + body,
        plain: body,
        denied: '#!/bin/sh\nexit 0\n',
        missingInterpreter: '#!/bin/missing\nexit 0\n',
        input: 'redirected input\n',
    };
    try {
        for (const [name, content] of Object.entries(files)) {
            fs.writeFileSync(path.join(dir, name), content, { mode: name === 'denied' ? 0o644 : 0o755 });
        }
        const run = (line) => {
            const result = spawnSync(process.execPath, [
                '--no-warnings', __filename, path.resolve(image), dir, line,
            ], { encoding: 'utf8', timeout: 5000 });
            if (result.error) throw result.error;
            return result;
        };
        for (const prefix of ['', 'exec ']) {
            for (const name of ['wrapper', 'option', 'spaced', 'plain']) {
                const wrapper = run(`${prefix}./${name} 'two words' '' < ./input`);
                assert.equal(wrapper.status, 23, name + ': ' + wrapper.stderr);
                assert.equal(wrapper.stdout, `./${name}|two words||redirected input\n`);
                assert.equal(wrapper.stderr, '');
            }
        }
        for (const [name, status, message] of [
            ['denied', 126, /permission denied/i],
            ['missingInterpreter', 126, /exec format error/i],
            ['absent', 127, /no such file/i],
        ]) {
            const result = run(`exec ./${name}`);
            assert.equal(result.status, status, result.stderr);
            assert.match(result.stderr, message);
            assert.equal(result.stdout, '');
        }
        console.log('PASS Zsh shebang dispatch, argv, redirected stdin and exec errors');
    } finally {
        for (const name of Object.keys(files)) fs.rmSync(path.join(dir, name), { force: true });
        fs.rmdirSync(dir);
    }
    return;
}

const wasi = new WASI({
    version: 'preview1', args: ['zsh', '-f', '-c', command],
    env: { HOME: '/', APPDIR: '/app', PATH: '/app/bin' },
    preopens: { '/': cwd }, returnOnExit: true,
});
const moduleImage = new WebAssembly.Module(fs.readFileSync(image));
const aliases = new Map([[0, 0], [1, 1], [2, 2]]);
const opened = new Map();
const resolve = (fd) => aliases.get(fd) ?? fd;
const memory = () => Buffer.from(instance.exports.memory.buffer);
const decode = (ptr, len) => memory().toString('utf8', ptr, ptr + len);
const noEntry = -44, noExec = -45, access = -2, notImplemented = -52;
const imports = { ...wasi.wasiImport };
imports.path_open = (fd, flags, ptr, len, ...rest) => {
    const status = wasi.wasiImport.path_open(fd, flags, ptr, len, ...rest);
    if (!status) opened.set(memory().readUInt32LE(rest.at(-1)), decode(ptr, len));
    return status;
};
for (const name of ['fd_read', 'fd_fdstat_get', 'fd_filestat_get', 'fd_fdstat_set_flags']) {
    imports[name] = (fd, ...args) => wasi.wasiImport[name](resolve(fd), ...args);
}
imports.fd_close = (fd) => {
    if (aliases.delete(fd) || [...aliases.values()].includes(fd)) return 0;
    opened.delete(fd);
    return wasi.wasiImport.fd_close(fd);
};
const ashell = {};
for (const { module, name } of WebAssembly.Module.imports(moduleImage)) {
    if (module === 'ashell_v1') ashell[name] = () => notImplemented;
}
const file = (fd, ptr, len) => {
    const name = decode(ptr, len).replace(/^\.\//, '');
    return (fd === 3 || fd === 2147483647) && !name.includes('/') ? path.join(cwd, name) : null;
};
Object.assign(ashell, {
    process_control: (op) => [0, 1, 2, 4].includes(op) ? 42 : 0,
    process_identity(ptr) {
        memory().fill(0, ptr, ptr + 16);
        return 0;
    },
    process_has_root: () => 0,
    process_has_cwd: () => 0,
    process_tty: () => -59,
    process_fd_flags: () => 0,
    process_dup(source, minimum) {
        let target = Math.max(100, minimum);
        while (aliases.has(target)) target++;
        aliases.set(target, resolve(source));
        return target;
    },
    process_dup2(source, target) {
        aliases.set(target, resolve(source));
        return 0;
    },
    process_stat_at(fd, ptr, len, follow, out) {
        const name = file(fd, ptr, len);
        const info = name && fs.statSync(name, { throwIfNoEntry: false });
        if (!info) return noEntry;
        const data = memory();
        data.fill(0, out, out + 104);
        data.writeUInt32LE(info.mode, out + 80);
        return 0;
    },
    process_exec_at(fd, ptr, len) {
        const name = file(fd, ptr, len);
        const info = name && fs.statSync(name, { throwIfNoEntry: false });
        if (!info) return noEntry;
        return info.mode & 0o111 ? noExec : access;
    },
    process_spawn(ptr, len, args, argc, env, envc, actions, count, flags) {
        if (decode(ptr, len) !== '/app/bin/sh') return noEntry;
        assert.equal(flags, 4); // Native replacement through the signed command table.
        const argv = [];
        for (let i = 0; i < argc; i++) {
            const item = args + i * 8;
            argv.push(decode(memory().readUInt32LE(item), memory().readUInt32LE(item + 4)));
        }
        assert.equal(argv.shift(), '/app/bin/sh');
        const redirected = opened.get(resolve(0));
        assert(redirected, 'the interpreter must inherit the redirected input fd');
        const child = spawnSync('/bin/sh', argv, {
            cwd, input: fs.readFileSync(path.join(cwd, redirected)), stdio: ['pipe', 'inherit', 'inherit'],
        });
        if (child.error) throw child.error;
        assert.notEqual(child.status, null);
        return wasi.wasiImport.proc_exit(child.status);
    },
});
const instance = new WebAssembly.Instance(moduleImage, {
    wasi_snapshot_preview1: imports, ashell_v1: ashell,
});
process.exitCode = wasi.start(instance);
