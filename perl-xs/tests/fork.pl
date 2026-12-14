use strict;
use warnings;
use Local::Pure;
require Local::Late;
require Local::Bytes;
{
    package ChangePackage;
    our $name = "Original";
    sub TIESCALAR { bless {}, shift }
    sub FETCH { $name = "Modified"; return "invalid" }
    tie my $bytes, __PACKAGE__;
    eval { WasmXS::_boot($name, $bytes) };
    die "lost package name: $@" unless $@ =~ /boot failed for Original:/;
}
my $value = Local::Late::affine(15, -3);
die "XS" unless $value == 42 && Local::Bytes::reverse_bytes("ko") eq "ok";
print "xs=$value pure=", Local::Pure::twice(15), "\n";
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    exec("echo", "perl-child", "two words;", q($HOME));
    die "exec: $!";
}
waitpid($pid, 0) == $pid or die "wait: $!";
die "exit $?" if $?;
print "perl-parent\n";
