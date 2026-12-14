use strict;
use warnings;
use Text::CSV_XS;
use Cpanel::JSON::XS;

$| = 1;
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    my $csv = Text::CSV_XS->new();
    $csv->parse('perl-child,"two words;"') or die;
    my $fields = decode_json(encode_json([$csv->fields]));
    exec("echo", @$fields, q($HOME));
    die "exec: $!";
}
waitpid($pid, 0) == $pid or die "wait: $!";
die "exit $?" if $?;
print "perl-parent\n";
