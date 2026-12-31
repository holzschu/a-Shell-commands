// SPDX-License-Identifier: 0BSD
// Exercise the real libc and overlay against a small Preview 1/broker fixture.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { WASI } = require('node:wasi');

const [modulePath, mode] = process.argv.slice(2);
const wasi = new WASI({ version: 'preview1', args: ['root-test', mode], returnOnExit: true });
const root = 2147483646;
const cwd = 2147483647;
const badf = 8, io = 29, nameTooLong = 37, noent = 44, noexec = 45, notdir = 54, range = 68, notcapable = 76;
const directory = 3, regular = 4;
const legacy = mode === 'legacy' || mode === 'legacy-cwd';
const tagged = mode === 'tagged' || mode === 'root-only' || mode === 'script';
const replaced = new Set();
let marker;
let current = '';
let pinned = mode === 'error';
let execs = 0;
let instance;
const bytes = () => new Uint8Array(instance.exports.memory.buffer);
const view = () => new DataView(bytes().buffer);
const decode = (ptr, len) => Buffer.from(bytes().subarray(ptr, ptr + len)).toString();
const put = (ptr, value) => view().setUint32(ptr, value, true);

function lookup(fd, path) {
    if (replaced.has(fd)) return { error: notdir };
    if (fd !== root && fd !== cwd && fd !== 4) return { error: badf };
    assert(!path.startsWith('/') && path.length > 0, 'host requires a relative path');
    if (fd === 4) assert(legacy || path === 'marker', 'abs path used low fd');
    if (legacy) assert.notEqual(fd, root);
    if (mode === 'error') assert.fail('root probe error reached a host path operation');
    if (path.length > 255) return { error: nameTooLong };
    if (path === 'io-error') return { error: io };
    // Between chdir and the first subsequent lookup, rename the ancestor and
    // put a different tree at its old name. The cwd handle follows the move.
    if (current === 'before/sub') current = 'after/sub';
    if (fd === cwd && current === 'lost') return { error: noent };
    const components = fd === cwd && current ? current.split("/") : [];
    const floor = tagged ? 0 : components.length;
    for (const component of path.split("/")) {
        if (!component || component === ".") continue;
        if (component === "..") {
            if (components.length === floor) return { error: notcapable };
            components.pop();
        } else if (component === "link" && components.join("/") === "sub") {
            components.push("nested", "deeper");
        } else {
            components.push(component);
        }
    }
    const name = components.join("/");
    if (['', 'sub', 'before/sub', 'lost', 'd'.repeat(160)].includes(name)) return { name, type: directory };
    if (['marker', 'before/marker', 'after/marker', 'sub/marker', 'sub/nested/marker', 'image', 'bad-image', 'Library/bin/entry'].includes(name)) return { name, type: regular };
    return { error: noent };
}

function image(fd, ptr, len) {
    const entry = lookup(fd, decode(ptr, len));
    if (entry.error) return -entry.error;
    if (entry.name !== 'image') return -noexec;
    assert.equal(replaced.size, tagged ? 7 : 0);
    return 0;
}

instance = new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync(modulePath)), {
    wasi_snapshot_preview1: {
        ...wasi.wasiImport,
        fd_prestat_get(fd, out) {
            if (replaced.has(fd)) return badf;
            if (fd !== 3 && (fd !== 4 || mode === 'root-only')) return badf;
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
            bytes()[out] = replaced.has(fd) ? regular : directory;
            view().setBigUint64(out + 16, 2n, true); // FD_READ only.
            return 0;
        },
        path_open(fd, flags, ptr, len, oflags, rights, inherit, fdflags, out) {
            const entry = lookup(fd, decode(ptr, len));
            if (entry.error) return entry.error;
            assert.equal(entry.type, regular);
            assert.equal(rights, 2n, "open honors inheriting rights");
            marker = { 'before/marker': 'x', 'after/marker': 'y', 'sub/marker': 's', 'sub/nested/marker': 'n' }[entry.name] || 'm';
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
            assert(fd === 10 || replaced.has(fd));
            bytes()[view().getUint32(iov, true)] = (replaced.has(fd) ? 'u' : marker).charCodeAt(0);
            put(out, 1);
            return 0;
        },
        fd_close(fd) {
            assert.equal(fd, 10);
            return 0;
        },
    },
    ashell_v1: {
        process_control: () => -58, // No optional process controls (ENOTSUP).
        process_has_root: () => mode === 'error' ? -io : Number(tagged),
        process_has_cwd: () => Number(pinned),
        process_getcwd(out, capacity) {
            if (!tagged || !pinned) return -badf;
            if (current === 'lost') return -noent;
            const path = Buffer.from("/" + current + "\0");
            if (path.length > capacity) return -range;
            bytes().set(path, out);
            return 0;
        },
        process_dup2(from, to) {
            assert.equal(from, 0);
            assert(to >= 3 && to <= 9);
            replaced.add(to);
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
        process_stat_at(fd, ptr, len, follow, out) {
            const path = decode(ptr, len);
            const entry = lookup(fd, path);
            if (entry.error) return -entry.error;
            assert.equal(fd, tagged ? root : 4, 'absolute stat selector');
            assert.equal(follow, 1);
            const isDirectory = entry.type === directory;
            const data = view();
            bytes().fill(0, out, out + 104);
            // ashell_v1 stat snapshot: inode, size, mode, owner and group.
            data.setBigUint64(out + 8, isDirectory ? 2n : 42n, true);
            data.setBigInt64(out + 32, isDirectory ? 0n : 1n, true);
            put(out + 80, isDirectory ? 0o40750 : 0o100640);
            put(out + 84, 1234);
            put(out + 88, 2345);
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
        process_spawn(ptr, len, args, argc, env, envc, actions, count, flags, out) {
            if (mode !== 'script' || decode(ptr, len) !== '/Library/bin/entry') return -noent;
            assert.equal(argc, 2);
            assert.equal(decode(view().getUint32(args + 8, true), view().getUint32(args + 12, true)), 'two words');
            if (flags === 0) {
                put(out, 37);
                return 0;
            }
            assert.equal(flags, 4); // ASHELL_SPAWN_FORK_EXEC
            execs++;
            wasi.wasiImport.proc_exit(42);
        },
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
