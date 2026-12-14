package WasmXS;
use strict;
use warnings;

my %loaded;
sub load {
    my ($package) = @_;
    die "Invalid WasmXS package\n" unless $package =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/a;
    return 1 if $loaded{$package};
    (my $path = $package) =~ s{::}{/}g;
    my ($leaf) = $path =~ m{([^/]+)\z};
    my $relative = "auto/$path/$leaf.wasm";
    for my $dir (@INC) {
        next if ref $dir;
        my $file = "$dir/$relative";
        next unless -f $file;
        open my $fh, '<:raw', $file or die "$file: $!\n";
        my $bytes = "";
        my $limit = 8 * 1024 * 1024;
        while (1) {
            my $remaining = $limit - length($bytes);
            my $count = read($fh, my $chunk, $remaining < 65536 ? $remaining + 1 : 65536);
            die "Cannot read $file: $!\n" unless defined $count;
            last unless $count;
            die "WasmXS file exceeds 8 MiB: $file\n" if $count > $remaining;
            $bytes .= $chunk;
        }
        die "Empty WasmXS file: $file\n" unless length $bytes;
        _boot($package, $bytes);
        return $loaded{$package} = 1;
    }
    die "Cannot find $relative in \@INC\n";
}
1;
