/* Unary byte-string ABI. Only guest offsets and lengths cross the boundary. */
static char xs_input[65536 + 1], xs_output[65536 + 1];
static SV xs_in, xs_out;
static XPV xs_in_body, xs_out_body;
static SV *xs_slot;

__attribute__((export_name("xs_byte_buffer")))
char *xs_byte_buffer(void) {
    SvANY(&xs_in) = &xs_in_body;
    SvANY(&xs_out) = &xs_out_body;
    SvPV_set(&xs_in, xs_input);
    SvPV_set(&xs_out, xs_output);
    return xs_input;
}

static SV *xs_new_bytes(const char *src, STRLEN len) {
    if (len >= sizeof(xs_output)) __builtin_trap();
    __builtin_memcpy(xs_output, src, len);
    xs_output[len] = 0;
    SvCUR_set(&xs_out, len);
    return &xs_out;
}

#undef dXSARGS
#define dXSARGS int items = xs_items; xs_slot = &xs_in; \
    SvCUR_set(&xs_in, xs_stack[0]); xs_input[xs_stack[0]] = 0
#undef ST
#define ST(i) xs_slot
#undef SvPVbyte
#define SvPVbyte(sv, len) ((len) = SvCUR(sv), SvPVX(sv))
#undef newSVpvn
#define newSVpvn(src, len) xs_new_bytes(src, len)
#undef sv_2mortal
#define sv_2mortal(sv) (sv)
#undef XSRETURN
#define XSRETURN(n) do { \
    _Static_assert((n) == 1, "one byte-string result required"); \
    xs_stack[0] = ((UV)SvCUR(xs_slot) << 32) | (uintptr_t)SvPVX(xs_slot); \
    return; \
} while (0)
