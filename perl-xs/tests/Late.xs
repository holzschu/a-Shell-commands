#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

MODULE = Local::Late    PACKAGE = Local::Late
PROTOTYPES: DISABLE

IV
affine(IV x, IV y)
    CODE:
        RETVAL = 3*x + y;
    OUTPUT:
        RETVAL

IV
counter()
    CODE:
        static IV count;
        RETVAL = ++count;
    OUTPUT:
        RETVAL
