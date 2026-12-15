// SPDX-License-Identifier: 0BSD
// Exercise the real libc and overlay against a small Preview 1/broker fixture.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { WASI } = require('node:wasi');

const [modulePath, mode] = process.argv.slice(2);
const wasi = new WASI({ version: 'preview1', args: ['root-test', mode], returnOnExit: true });
const root = 2147483646;
const cwd = 2147483647;
const badf = 8, io = 29, nameTooLong = 37, noent = 44, noexec = 45, notdir = 54, notcapable = 76;
const directory = 3, regular = 4;
const tagged = mode === 'tagged' || mode === 'root-only';
let replaced = false;
let marker;
let current = '';
let pinned = false;
let execs = 0;
let instance;
const bytes = () => new Uint8Array(instance.exports.memory.buffer);
const view = () => new DataView(bytes().buffer);
const decode = (ptr, len) => Buffer.from(bytes().subarray(ptr, ptr + len)).toString();
const put = (ptr, value) => view().setUint32(ptr, value, true);

function lookup(fd, path) {
    if (fd === 4 && replaced) return { error: notdir };
    if (fd !== root && fd !== cwd && fd !== 4) return { error: badf };
    assert(!path.startsWith('/') && path.length > 0, 'host requires a relative path');
    if (fd === 4) assert(mode === 'legacy' || path === 'marker', 'abs path used low fd');
    if (mode === 'legacy') assert.notEqual(fd, root);
    if (mode === 'error') assert.fail('root probe error reached a host path operation');
    if (path.length > 255) return { error: nameTooLong };
    if (path === 'io-error') return { error: io };
    if (path === '../outside') return { error: notcapable };
    let name = path === '.' ? '' : path;
    if (fd === cwd && current === 'sub') name = path === '..' ? '' : 'sub/' + path;
    if (['', 'sub'].includes(name)) return { name, type: directory };
    if (['marker', 'sub/marker', 'image', 'bad-image'].includes(name)) return { name, type: regular };
    return { error: noent };
}

function image(fd, ptr, len) {
    const entry = lookup(fd, decode(ptr, len));
    if (entry.error) return -entry.error;
    if (entry.name !== 'image') return -noexec;
    assert.equal(replaced, tagged);
    return 0;
}

instance = new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync(modulePath)), {
    wasi_snapshot_preview1: {
        ...wasi.wasiImport,
        fd_prestat_get(fd, out) {
            if (fd !== 3 && (fd !== 4 || replaced || mode === 'root-only')) return badf;
            put(out, 0); // directory preopen
            put(out + 4, fd === 3 ? 5 : 1);
            return 0;
        },
        fd_prestat_dir_name(fd, out) {
            bytes().set(Buffer.from(fd === 3 ? '/stub' : '/'), out);
            return 0;
        },
        fd_fdstat_get(fd, out) {
            if (![4, root, cwd].includes(fd)) return wasi.wasiImport.fd_fdstat_get(fd, out);
            bytes().fill(0, out, out + 24);
            bytes()[out] = fd === 4 && replaced ? regular : directory;
            view().setBigUint64(out + 16, 2n, true); // FD_READ only.
            return 0;
        },
        path_open(fd, flags, ptr, len, oflags, rights, inherit, fdflags, out) {
            const entry = lookup(fd, decode(ptr, len));
            if (entry.error) return entry.error;
            assert.equal(entry.type, regular);
            assert.equal(rights, 2n, "open honors inheriting rights");
            marker = entry.name === 'sub/marker' ? 's' : 'm';
            put(out, 10);
            return 0;
        },
        path_filestat_get(fd, flags, ptr, len, out) {
            const entry = lookup(fd, decode(ptr, len));
            if (entry.error) return entry.error;
            bytes().fill(0, out, out + 64);
            bytes()[out + 16] = entry.type;
            return 0;
        },
        fd_read(fd, iov, count, out) {
            assert(count > 0 && view().getUint32(iov + 4, true) >= 1);
            assert(fd === 10 || (fd === 4 && replaced));
            bytes()[view().getUint32(iov, true)] = (fd === 4 ? 'u' : marker).charCodeAt(0);
            put(out, 1);
            return 0;
        },
        fd_close(fd) {
            assert.equal(fd, 10);
            return 0;
        },
    },
    ashell_v1: {
        process_has_root: () => mode === 'error' ? -io : Number(tagged),
        process_has_cwd: () => Number(pinned),
        process_dup2(from, to) {
            assert.equal(from, 0);
            assert.equal(to, 4);
            replaced = true;
            return 0;
        },
        process_chdir_at(fd, ptr, len) {
            const entry = lookup(fd, decode(ptr, len));
            if (entry.error) return -entry.error;
            if (entry.type !== directory) return -notdir;
            current = entry.name;
            pinned = true;
            return 0;
        },
        process_chmod_at(fd, ptr, len, permissions) {
            assert.equal(permissions, 0o600);
            const entry = lookup(fd, decode(ptr, len));
            return entry.error ? -entry.error : 0;
        },
        process_spawn_at(fd, ptr, len, args, argc, env, envc, actions, count, out) {
            const error = image(fd, ptr, len);
            if (error) return error;
            put(out, 23);
            return 0;
        },
        process_exec_at(fd, ptr, len) {
            const error = image(fd, ptr, len);
            if (error) return error;
            execs++;
            wasi.wasiImport.proc_exit(42);
        },
        process_spawn: () => -noent, // No signed command-table entry.
    },
});
const status = wasi.start(instance);
if (status !== 1) {
    const expected = mode === 'error' ? 0 : 42;
    assert.equal(status, expected);
    assert.equal(execs, Number(expected === 42));
    console.log(mode + ': passed (guest exit ' + status + ')');
}
process.exitCode = status === 1 ? 1 : 0;
