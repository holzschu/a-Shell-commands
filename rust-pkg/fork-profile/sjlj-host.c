#include "sjlj-indexed.h"
#include <assert.h>
#include <setjmp.h>
#include <stdio.h>
#include <string.h>

struct run;
struct w2c_ashell__v1 { struct run *run; };
struct w2c_wasi__snapshot__preview1 { struct run *run; };
struct run {
    w2c_sjlj module;
    struct w2c_ashell__v1 process;
    struct w2c_wasi__snapshot__preview1 wasi;
    u32 frame, length, fork_return, code;
    int entered, rewound;
    jmp_buf finished;
};

u32 w2c_ashell__v1_process_fork(struct w2c_ashell__v1 *api, u32 frame, u32 length) {
    struct run *r = api->run;
    w2c_sjlj *m = &r->module;
    u32 state = w2c_sjlj_asyncify_get_state(m);
    if (state == 2) {
        assert(frame == r->frame && length == r->length);
        assert(++r->rewound == 1);
        w2c_sjlj_asyncify_stop_rewind(m);
        return r->fork_return;
    }
    assert(state == 0 && ++r->entered == 1);
    assert(length >= 8 && (u64)frame + length <= w2c_sjlj_memory(m)->size);
    memcpy(w2c_sjlj_memory(m)->data + frame, (u32[]){frame + 8, frame + length}, 8);
    r->frame = frame;
    r->length = length;
    w2c_sjlj_asyncify_start_unwind(m, frame);
    return UINT32_MAX;
}

void w2c_wasi__snapshot__preview1_proc_exit(struct w2c_wasi__snapshot__preview1 *api, u32 code) {
    struct run *r = api->run;
    r->code = code;
    longjmp(r->finished, 1);
}

static void init(struct run *r) {
    r->process.run = r;
    r->wasi.run = r;
    wasm2c_sjlj_instantiate(&r->module, &r->process, &r->wasi);
}

static void enter(struct run *r) {
    r->code = UINT32_MAX;
    if (!setjmp(r->finished)) w2c_sjlj_0x5Fstart(&r->module);
}

static void rewind_run(struct run *r, u32 result) {
    r->fork_return = result;
    w2c_sjlj_asyncify_start_rewind(&r->module, r->frame);
    enter(r);
    printf("fork_result=%u unwind_entries=%d rewinds=%d exit=%u\n", result, r->entered, r->rewound, r->code);
    assert(r->rewound == 1 && r->code == (result == 0 ? 37 : 38));
    assert(w2c_sjlj_asyncify_get_state(&r->module) == 0);
}

int main(void) {
    wasm_rt_init();
    static struct run p, c;
    init(&p);
    enter(&p);
    assert(p.entered == 1 && p.rewound == 0 && p.code == UINT32_MAX);
    assert(w2c_sjlj_asyncify_get_state(&p.module) == 1);
    w2c_sjlj_asyncify_stop_unwind(&p.module);
    init(&c);
    wasm_rt_memory_t *pm = w2c_sjlj_memory(&p.module);
    wasm_rt_memory_t *cm = w2c_sjlj_memory(&c.module);
    assert(pm->data != cm->data && pm->size == cm->size);
    memcpy(cm->data, pm->data, pm->size);
    *w2c_sjlj_0x5F_ashell_fork_v1_g0(&c.module) = *w2c_sjlj_0x5F_ashell_fork_v1_g0(&p.module);
    *w2c_sjlj_0x5F_ashell_fork_v1_g1(&c.module) = *w2c_sjlj_0x5F_ashell_fork_v1_g1(&p.module);
    *w2c_sjlj_0x5F_ashell_fork_v1_g2(&c.module) = *w2c_sjlj_0x5F_ashell_fork_v1_g2(&p.module);
    c.frame = p.frame;
    c.length = p.length;
    rewind_run(&c, 0);
    assert(c.entered == 0);
    rewind_run(&p, 17);
    wasm2c_sjlj_free(&c.module);
    wasm2c_sjlj_free(&p.module);
    wasm_rt_free();
    return 0;
}
