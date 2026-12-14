/* Compile xsubpp output with the target Perl headers. Only values
 * cross the memory boundary. Function pointers stay in the guest table. */
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

__attribute__((import_module("xs"), import_name("register")))
extern void xs_register(const char *, size_t, XSUBADDR_t);
__attribute__((import_module("xs"), import_name("arg")))
extern IV xs_arg(int);
__attribute__((import_module("xs"), import_name("usage"), noreturn))
extern void xs_usage(void);

static int xs_items;
static IV xs_stack[64];

__attribute__((export_name("xs_invoke")))
IV xs_invoke(XSUBADDR_t sub, int count) {
    xs_items = count;
    for (int i = 0; i < count; ++i) xs_stack[i] = xs_arg(i);
    sub(NULL);
    return xs_stack[0];
}

#undef dXSBOOTARGSXSAPIVERCHK
#define dXSBOOTARGSXSAPIVERCHK int items = 0
#define Perl_xs_boot_epilog(ax) ((void)0)
#define Perl_newXS_deffile(name, sub) xs_register(name, sizeof(name) - 1, sub)
#undef dXSARGS
#define dXSARGS int items = xs_items
#undef croak_xs_usage
#define croak_xs_usage(cv, params) xs_usage()
#undef ST
#define ST(i) xs_stack[i]
#undef SvIV
#define SvIV(slot) (slot)
#undef dXSTARG
#define dXSTARG IV targ
#undef TARGi
#define TARGi(value, taint) (targ = (value))
#undef XSRETURN
#define XSRETURN(n) do { _Static_assert((n) == 1, "one IV result required"); return; } while (0)
