#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

typedef struct Extension Extension;
extern Extension *wx_load(const char *, const unsigned char *, size_t, char *);
extern const char *wx_name(const Extension *, size_t);
extern bool wx_call(Extension *, size_t, const IV *, size_t, IV *, char *);
extern size_t wx_byte_limit(const Extension *);
extern int wx_bytes(Extension *, size_t, const char *, size_t, const char **, char *);
extern void wx_free(Extension *);

typedef struct {
    Extension *extension;
    size_t index;
} Binding;

static void release_extension(pTHX_ void *ptr) {
    Binding *bindings = ptr;
    wx_free(bindings[0].extension);
    Safefree(bindings);
}

static XS(invoke_wasm) {
    dXSARGS;
    Binding *binding = XSANY.any_ptr;
    IV args[64], result = 0;
    char err[256];
    size_t limit = wx_byte_limit(binding->extension);
    if (limit) {
        if (items != 1)
            croak_xs_usage(cv, "bytes");
        STRLEN len;
        const char *input = SvPVbyte(ST(0), len);
        const char *output = NULL;
        if (len > limit)
            croak("WasmXS input exceeds %zu bytes", limit);
        int size = wx_bytes(binding->extension, binding->index, input, len, &output, err);
        if (size < 0)
            croak("WasmXS call failed: %s", err);
        ST(0) = sv_2mortal(newSVpvn(output, size));
        XSRETURN(1);
    }
    if (items > 64)
        croak("WasmXS supports at most 64 arguments");
    for (I32 i = 0; i < items; i++)
        args[i] = SvIV(ST(i));
    if (!wx_call(binding->extension, binding->index, args, items, &result, err))
        croak("WasmXS call failed: %s", err);
    XSRETURN_IV(result);
}

XS(boot_wasm_file) {
    dXSARGS;
    if (items != 2)
        croak_xs_usage(cv, "package, bytes");
    STRLEN len;
    /* Fetching a tied byte scalar can modify the original package scalar. */
    SV *name = sv_2mortal(newSVsv(ST(0)));
    const char *package = SvPV_nolen(name);
    const unsigned char *bytes = (const unsigned char *)SvPVbyte(ST(1), len);
    char err[256];
    Extension *ext = wx_load(package, bytes, len, err);
    if (!ext)
        croak("WasmXS boot failed for %s: %s", package, err);

    size_t count = 0;
    while (wx_name(ext, count))
        count++;
    Binding *bindings;
    Newx(bindings, count, Binding);
    bindings[0].extension = ext;
    call_atexit(release_extension, bindings);
    for (size_t i = 0; i < count; i++) {
        bindings[i] = (Binding){ext, i};
        CV *sub = newXS(wx_name(ext, i), invoke_wasm, __FILE__);
        CvXSUBANY(sub).any_ptr = &bindings[i];
    }
    XSRETURN_YES;
}
