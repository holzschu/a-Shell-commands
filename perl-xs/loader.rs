// One isolated Wasmi instance per booted package. No WASI imports in the extension.
use std::{
    ffi::{CStr, CString},
    os::raw::c_char,
    slice,
};
use wasmi::{
    Caller, Config, Engine, Error, Linker, Module, Store, StoreLimits, StoreLimitsBuilder,
    TypedFunc,
};

const FUEL: u64 = 10_000_000;

struct State {
    limits: StoreLimits,
    prefix: String,
    subs: Vec<(CString, i32)>,
    args: Vec<i64>,
    booting: bool,
}

pub struct Extension {
    store: Store<State>,
    invoke: TypedFunc<(i32, i32), i64>,
    buffer: Option<(wasmi::Memory, usize)>,
}

fn register(mut caller: Caller<State>, addr: i32, len: i32, index: i32) -> Result<(), Error> {
    let bad = || Error::new("invalid XS registration");
    if !caller.data().booting || !(1..=255).contains(&len) || caller.data().subs.len() >= 256 {
        return Err(bad());
    }
    let mut bytes = vec![0; len as usize];
    let memory = caller
        .get_export("memory")
        .and_then(|e| e.into_memory())
        .ok_or_else(bad)?;
    memory.read(&caller, addr as usize, &mut bytes)?;
    let name = std::str::from_utf8(&bytes).map_err(|_| bad())?;
    let state = caller.data_mut();
    let sub = name.strip_prefix(&state.prefix).ok_or_else(bad)?;
    if sub.is_empty()
        || !sub.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'_')
        || state.subs.iter().any(|(s, _)| s.as_bytes() == bytes)
    {
        return Err(bad());
    }
    state
        .subs
        .push((CString::new(bytes).map_err(|_| bad())?, index));
    Ok(())
}

fn load(package: &str, bytes: &[u8]) -> Result<Extension, Error> {
    let mut config = Config::default();
    config.consume_fuel(true);
    let engine = Engine::new(&config);
    let module = Module::new(&engine, bytes)?;
    let mut linker = Linker::new(&engine);
    linker.func_wrap("xs", "register", register)?;
    linker.func_wrap("xs", "usage", || -> Result<(), Error> {
        Err(Error::new("wrong argument count"))
    })?;
    linker.func_wrap("xs", "arg", |caller: Caller<State>, n: i32| {
        caller
            .data()
            .args
            .get(n as usize)
            .copied()
            .ok_or_else(|| Error::new("invalid XS argument"))
    })?;
    let mut store = Store::new(
        &engine,
        State {
            limits: StoreLimitsBuilder::new()
                .memories(1)
                .tables(1)
                .memory_size(16 << 20)
                .table_elements(4096)
                .build(),
            prefix: format!("{package}::"),
            subs: Vec::new(),
            args: Vec::new(),
            booting: false,
        },
    );
    store.limiter(|s| &mut s.limits);
    store.set_fuel(FUEL)?;
    let instance = linker.instantiate_and_start(&mut store, &module)?;
    let invoke = instance.get_typed_func(&store, "xs_invoke")?;
    let boot = format!("boot_{}", package.replace("::", "__"));
    store.data_mut().booting = true;
    instance
        .get_typed_func::<i32, ()>(&store, &boot)?
        .call(&mut store, 0)?;
    store.data_mut().booting = false;
    if store.data().subs.is_empty() {
        return Err(Error::new("boot registered no XSUBs"));
    }
    let buffer = if instance.get_export(&store, "xs_byte_buffer").is_some() {
        let memory = instance
            .get_memory(&store, "memory")
            .ok_or_else(|| Error::new("missing XS memory"))?;
        let addr = instance
            .get_typed_func::<(), i32>(&store, "xs_byte_buffer")?
            .call(&mut store, ())?;
        Some((memory, addr as usize))
    } else {
        None
    };
    Ok(Extension {
        store,
        invoke,
        buffer,
    })
}

const BYTE_LIMIT: usize = 65536;

#[no_mangle]
pub extern "C" fn wx_byte_limit(ext: &Extension) -> usize {
    if ext.buffer.is_some() {
        BYTE_LIMIT
    } else {
        0
    }
}

impl Extension {
    fn call(&mut self, n: usize, args: &[i64]) -> Result<i64, Error> {
        let state = self.store.data_mut();
        let index = state.subs[n].1;
        state.args.clear();
        state.args.extend_from_slice(args);
        self.store.set_fuel(FUEL)?;
        self.invoke
            .call(&mut self.store, (index, args.len() as i32))
    }

    fn bytes(&mut self, n: usize, input: &[u8]) -> Result<&[u8], Error> {
        let (memory, addr) = self
            .buffer
            .ok_or_else(|| Error::new("missing XS byte buffer"))?;
        memory.write(&mut self.store, addr, input)?;
        let result = self.call(n, &[input.len() as i64])? as u64;
        let start = result as u32 as usize;
        let len = (result >> 32) as usize;
        let bad = || Error::new("invalid XS byte range");
        if len > BYTE_LIMIT {
            return Err(bad());
        }
        memory
            .data(&self.store)
            .get(start..start.checked_add(len).ok_or_else(bad)?)
            .ok_or_else(bad)
    }
}

// bridge.c checks len against wx_byte_limit, then copies the returned slice
// into a Perl scalar before any further guest call can invalidate it.
#[no_mangle]
pub unsafe extern "C" fn wx_bytes(
    ext: &mut Extension,
    n: usize,
    input: *const u8,
    len: usize,
    out: &mut *const u8,
    err: *mut u8,
) -> i32 {
    match ext.bytes(n, slice::from_raw_parts(input, len)) {
        Ok(bytes) => {
            *out = bytes.as_ptr();
            bytes.len() as i32
        }
        Err(e) => {
            diagnostic(err, e);
            -1
        }
    }
}

// Only bridge.c owns these handles. Return before Perl croaks across the FFI.
unsafe fn diagnostic(out: *mut u8, error: Error) {
    let text = error.to_string();
    let n = text.len().min(255);
    out.copy_from_nonoverlapping(text.as_ptr(), n);
    *out.add(n) = 0;
}

#[no_mangle]
pub unsafe extern "C" fn wx_load(
    name: *const c_char,
    bytes: *const u8,
    size: usize,
    err: *mut u8,
) -> *mut Extension {
    let package = CStr::from_ptr(name).to_str().unwrap_or("");
    match load(package, slice::from_raw_parts(bytes, size)) {
        Ok(ext) => Box::into_raw(Box::new(ext)),
        Err(e) => {
            diagnostic(err, e);
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub extern "C" fn wx_name(ext: &Extension, n: usize) -> *const c_char {
    ext.store
        .data()
        .subs
        .get(n)
        .map_or(std::ptr::null(), |(name, _)| name.as_ptr())
}

#[no_mangle]
pub unsafe extern "C" fn wx_call(
    ext: &mut Extension,
    n: usize,
    args: *const i64,
    argc: usize,
    out: &mut i64,
    err: *mut u8,
) -> bool {
    match ext.call(n, slice::from_raw_parts(args, argc)) {
        Ok(v) => {
            *out = v;
            true
        }
        Err(e) => {
            diagnostic(err, e);
            false
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn wx_free(ext: *mut Extension) {
    drop(Box::from_raw(ext));
}
