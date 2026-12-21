// SPDX-FileCopyrightText: 2026 demrom
// SPDX-License-Identifier: BSD-3-Clause
//! Add engine-neutral store indexes after the pinned Binaryen Asyncify pass.
use std::{env, error::Error, fs, io::Write};
use wasm_encoder::{ExportKind, ExportSection, Module, RawSection, SectionId};
use wasmparser::{
    BlockType, Catch, DataKind, ElementKind, Encoding, ExternalKind, Operator, Parser, Payload,
    RefType, TypeRef, ValType, Validator, WasmFeatures,
};

const PREFIX: &str = "__ashell_fork_v1_";
const MAX_INITIAL_PAGES: u64 = (32 * 1024 * 1024) / 65536;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Exceptions {
    Disabled,
    Numeric,
    ImmediateRethrow,
}

fn index_store(input: &[u8], exceptions: Exceptions) -> Result<Vec<u8>, Box<dyn Error>> {
    let mut features = WasmFeatures::WASM2.difference(WasmFeatures::SIMD);
    if exceptions != Exceptions::Disabled {
        features.insert(WasmFeatures::EXCEPTIONS);
    }
    let types = Validator::new_with_features(features).validate_all(input)?;
    let module_types = types.as_ref();
    let mut exports = ExportSection::new();
    let mut start = None;
    let mut fork = false;
    let mut memory = false;
    let mut stack = false;
    let mut asyncify = [false; 5];
    use ValType::I32;
    let entry_points: [(&str, &[ValType], &[ValType]); 5] = [
        ("asyncify_start_unwind", &[I32], &[]),
        ("asyncify_stop_unwind", &[], &[]),
        ("asyncify_start_rewind", &[I32], &[]),
        ("asyncify_stop_rewind", &[], &[]),
        ("asyncify_get_state", &[], &[I32]),
    ];
    let mut entry = false;
    let mut imported_functions = 0;
    let check_signature = |index, parameters: &[ValType], results: &[ValType]| {
        let signature = types[module_types.core_function_at(index)].unwrap_func();
        signature.params() == parameters && signature.results() == results
    };
    for section in Parser::new(0).parse_all(input) {
        match section? {
            Payload::Version { encoding, .. } if encoding != Encoding::Module => {
                return Err("requires a core WASM module".into());
            }
            Payload::ImportSection(imports) => {
                for import in imports.into_imports() {
                    let import = import?;
                    if !matches!(import.ty, TypeRef::Func(_)) {
                        return Err("imported store resource".into());
                    }
                    if !matches!(import.module, "wasi_snapshot_preview1" | "ashell_v1") {
                        return Err(format!("unsupported import module: {}", import.module).into());
                    }
                    if (import.module, import.name) == ("ashell_v1", "process_fork") {
                        if fork || !check_signature(imported_functions, &[I32, I32], &[I32]) {
                            return Err("invalid ashell_v1.process_fork".into());
                        }
                        fork = true;
                    }
                    imported_functions += 1;
                }
            }
            Payload::MemorySection(memories) => {
                for candidate in memories {
                    if candidate?.initial > MAX_INITIAL_PAGES {
                        return Err("initial memory exceeds the 32 MiB fork budget".into());
                    }
                }
            }
            Payload::GlobalSection(globals) => {
                for (index, global) in globals.into_iter().enumerate() {
                    let global = global?.ty;
                    if global.mutable {
                        if !matches!(global.content_type, I32 | ValType::I64) {
                            return Err("mutable global is not i32 or i64".into());
                        }
                        exports.export(
                            &format!("{PREFIX}g{index}"),
                            ExportKind::Global,
                            index as u32,
                        );
                    }
                }
            }
            Payload::TableSection(tables) => {
                for (index, table) in tables.into_iter().enumerate() {
                    if table?.ty.element_type != RefType::FUNCREF {
                        return Err("table element type is not funcref".into());
                    }
                    exports.export(
                        &format!("{PREFIX}t{index}"),
                        ExportKind::Table,
                        index as u32,
                    );
                }
            }
            Payload::DataSection(data) => {
                for segment in data {
                    if matches!(segment?.kind, DataKind::Passive) {
                        return Err("passive data segment".into());
                    }
                }
            }
            Payload::ElementSection(elements) => {
                for segment in elements {
                    if matches!(segment?.kind, ElementKind::Passive) {
                        return Err("passive element segment".into());
                    }
                }
            }
            Payload::ExportSection(existing) => {
                for item in existing {
                    let item = item?;
                    if item.name.starts_with(PREFIX) {
                        return Err("reserved export prefix".into());
                    }
                    let kind = match item.kind {
                        ExternalKind::Func => ExportKind::Func,
                        ExternalKind::Table => ExportKind::Table,
                        ExternalKind::Memory => ExportKind::Memory,
                        ExternalKind::Global => ExportKind::Global,
                        _ => return Err("unsupported export kind".into()),
                    };
                    match item.name {
                        "_start" if item.kind == ExternalKind::Func => {
                            entry = item.index >= imported_functions
                                && check_signature(item.index, &[], &[]);
                        }
                        "memory" if item.kind == ExternalKind::Memory => memory = item.index == 0,
                        "__stack_pointer" if item.kind == ExternalKind::Global => {
                            let global = module_types.global_at(item.index);
                            stack = global.mutable && global.content_type == I32;
                        }
                        _ => {}
                    }
                    for (index, &(name, parameters, results)) in entry_points.iter().enumerate() {
                        if item.name == name {
                            asyncify[index] = item.kind == ExternalKind::Func
                                && item.index >= imported_functions
                                && check_signature(item.index, parameters, results);
                        }
                    }
                    exports.export(item.name, kind, item.index);
                }
            }
            Payload::TagSection(tags) => {
                // Tags are recreated by the verified image. Only numeric
                // payloads are allowed; the snapshot cannot carry references.
                for tag in tags {
                    if module_types[module_types.core_type_at_in_module(tag?.func_type_idx)]
                        .unwrap_func()
                        .params()
                        .iter()
                        .any(|value| matches!(value, ValType::Ref(_)))
                    {
                        return Err("exception tag payload contains a reference".into());
                    }
                }
            }
            Payload::StartSection { func, .. } => {
                if func < imported_functions {
                    return Err("imported core start function".into());
                }
                start = Some(func);
            }
            Payload::CodeSectionEntry(body) => {
                for local in body.get_locals_reader()? {
                    if matches!(local?.1, ValType::Ref(_)) {
                        return Err("reference local is not supported across fork".into());
                    }
                }
                // Each entry names a structured label and whether it must
                // flow directly into throw_ref when its block ends. The root
                // label, loops, ifs and try_table labels cannot catch refs.
                let mut labels = vec![(false, false)];
                let mut rethrow = false;
                for op in body.get_operators_reader()? {
                    let op = op?;
                    if exceptions == Exceptions::Numeric
                        && (matches!(op, Operator::ThrowRef)
                            || matches!(&op, Operator::TryTable { try_table }
                                if try_table.catches.iter().any(|catch| matches!(catch, Catch::OneRef { .. } | Catch::AllRef { .. }))))
                    {
                        return Err("exception references are not supported across fork".into());
                    }
                    if rethrow && !matches!(op, Operator::ThrowRef) {
                        return Err("exception reference catch is not supported across fork without immediate rethrow".into());
                    }
                    match op {
                        Operator::TableInit { .. } | Operator::MemoryInit { .. } => {
                            return Err(
                                "segment initialization needs snapshot lifetime tracking".into()
                            );
                        }
                        Operator::Block { blockty } => {
                            labels.push((
                                blockty == BlockType::Type(ValType::Ref(RefType::EXNREF)),
                                false,
                            ));
                        }
                        Operator::Loop { .. } | Operator::If { .. } => labels.push((false, false)),
                        Operator::End => rethrow = labels.pop().expect("validated control stack").1,
                        Operator::ThrowRef if rethrow => rethrow = false,
                        Operator::ThrowRef => {
                            return Err(
                                "throw_ref is not supported across fork without immediate catch"
                                    .into(),
                            );
                        }
                        Operator::TryTable { try_table } => {
                            for catch in try_table.catches {
                                match catch {
                                    Catch::OneRef { .. } => return Err(
                                        "exception reference catch is not supported across fork"
                                            .into(),
                                    ),
                                    Catch::AllRef { label } => {
                                        // Catch depths are relative to the surrounding
                                        // labels, before pushing the try_table itself.
                                        let index = labels.len() - 1 - label as usize;
                                        let target = &mut labels[index];
                                        if !target.0 {
                                            return Err("exception reference catch is not supported across fork without an exnref block".into());
                                        }
                                        target.1 = true;
                                    }
                                    _ => {}
                                }
                            }
                            labels.push((false, false));
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    }
    if !fork || !entry || !stack || !memory {
        return Err(
            "requires process_fork import and _start, memory and __stack_pointer exports".into(),
        );
    }
    for (valid, (name, _, _)) in asyncify.into_iter().zip(entry_points) {
        if !valid {
            return Err(format!("missing {name} or invalid signature").into());
        }
    }
    for index in 0..module_types.function_count() {
        let signature = types[module_types.core_function_at(index)].unwrap_func();
        if signature
            .params()
            .iter()
            .chain(signature.results())
            .any(|v| matches!(v, ValType::Ref(_)))
        {
            return Err("reference function parameter/result is not supported across fork".into());
        }
        // Include imported functions as well: a funcref table can contain one.
        exports.export(&format!("{PREFIX}f{index}"), ExportKind::Func, index);
    }
    exports.export(&format!("{PREFIX}memory"), ExportKind::Memory, 0);
    if let Some(index) = start {
        exports.export(&format!("{PREFIX}start"), ExportKind::Func, index);
    }
    let mut result = Module::new();
    for section in Parser::new(0).parse_all(input) {
        if let Some((id, range)) = section?.as_section() {
            if id == u8::from(SectionId::Export) {
                result.section(&exports);
            } else if id != u8::from(SectionId::Start) {
                result.section(&RawSection {
                    id,
                    // The parser reports u64 offsets into this validated byte slice.
                    data: &input[usize::try_from(range.start)?..usize::try_from(range.end)?],
                });
            }
        }
    }
    let result = result.finish();
    Validator::new_with_features(features).validate_all(&result)?;
    Ok(result)
}

fn main() -> Result<(), Box<dyn Error>> {
    let args = env::args_os().skip(1).collect::<Vec<_>>();
    let (exceptions, input, output) = match args.as_slice() {
        [input, output] => (Exceptions::Disabled, input, output),
        [option, input, output] if option == "--numeric-eh" => (Exceptions::Numeric, input, output),
        [option, input, output] if option == "--standard-eh" => {
            (Exceptions::ImmediateRethrow, input, output)
        }
        _ => {
            return Err(
                "usage: ashell-fork-profile [--numeric-eh|--standard-eh] ASYNCIFIED_INPUT NEW_OUTPUT".into(),
            );
        }
    };
    let output_bytes = index_store(&fs::read(input)?, exceptions)?;
    // Never overwrite the input or an already packed artifact.
    fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&output)?
        .write_all(&output_bytes)?;
    Ok(())
}
