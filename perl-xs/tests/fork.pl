use strict;
use warnings;
use Text::CSV_XS;
use Cpanel::JSON::XS;
use Config;
for my $feature (qw(d_fork d_waitpid i_syswait)) {
    die "Config reports $feature unavailable\n" unless $Config{$feature} eq 'define';
}
sub run {
    my $csv = Text::CSV_XS->new({binary=>1});
    $csv->parse(qq{42,"hello, XS","a""b"}) or die;
    my $val = decode_json(encode_json({ fields => [$csv->fields] }));
    die unless $val->{fields}[2] eq 'a"b' && $val->{fields}[1] eq 'hello, XS';
    print "PASS $_[0]\n";
}
$|=1;
run("initial");
my $pid=fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    run("child");
    exit 23;
}
waitpid($pid, 0)==$pid or die "wait: $!";
die "status $?" unless $? == 23*256;
run("parent");
