#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#ifdef __wasm__
#include "bytes.h"
#endif

MODULE = Local::Bytes    PACKAGE = Local::Bytes
PROTOTYPES: DISABLE

SV *
reverse_bytes(SV *input)
    PREINIT:
        STRLEN len;
        const char *src;
        char *dst;
    CODE:
        src = SvPVbyte(input, len);
        RETVAL = newSVpvn(src, len);
        dst = SvPVX(RETVAL);
        for (STRLEN i = 0; i < len; ++i)
            dst[i] = src[len - 1 - i];
    OUTPUT:
        RETVAL
