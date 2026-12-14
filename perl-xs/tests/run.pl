use strict;
use warnings;
use Local::Pure;
print "pure ", Local::Pure::twice($ARGV[0]), "\n";
require Local::Late;
print "late ", Local::Late::affine($ARGV[0], -3), " ",
    Local::Late::counter(), " ", Local::Late::counter(), "\n";
