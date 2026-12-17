use v5.42.3;
use strict;
use warnings;
use DynaLoader ();
use Text::CSV_XS 1.65;

die "Text::CSV_XS was not loaded from a WASM side module\n"
    unless grep { m{(?:^|/)auto/Text/CSV_XS/CSV_XS\.wasm\z} } @DynaLoader::dl_shared_objects;

my $csv = Text::CSV_XS->new({ binary => 1 }) or die "Cannot create a CSV parser\n";
$csv->parse('42,"hello, XS","a""b"') or die "Cannot parse CSV: " . $csv->error_diag . "\n";
die "Wrong CSV fields\n" unless join('|', $csv->fields) eq '42|hello, XS|a"b';
print "PASS: Text::CSV_XS $Text::CSV_XS::VERSION loaded and parsed CSV\n";
