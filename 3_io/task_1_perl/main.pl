use strict;
use warnings;
use utf8;
use Encode qw(decode encode FB_CROAK);
use File::Spec;
use File::Basename qw(dirname basename);
use Cwd qw(abs_path);
use File::Temp qw(tempfile);
use if $^O eq 'MSWin32', 'Win32';

sub read_utf8 {
    my ($path) = @_;
    open my $file, '<:raw', $path or die "Cannot open '$path': $!\n";
    local $/;
    my $bytes = <$file>;
    close $file or die "Cannot close '$path': $!\n";
    my $text = decode('UTF-8', $bytes // '', FB_CROAK);
    $text =~ s/^\x{FEFF}//;
    return $text;
}

sub path_key {
    my ($path) = @_;
    my $full = abs_path($path);
    if (!defined $full) {
        my $parent = abs_path(dirname($path));
        defined $parent && -d $parent or die "Output directory does not exist.\n";
        $full = File::Spec->catfile($parent, basename($path));
    }
    return $^O eq 'MSWin32' ? lc($full) : $full;
}

sub load_fragments {
    my ($manifest) = @_;
    my $text = read_utf8($manifest);
    my @fragments;
    for my $line (split /\r?\n/, $text) {
        $line =~ s/^\s+|\s+$//g;
        next if $line eq '' || $line =~ /^#/;
        my $base = dirname(File::Spec->rel2abs($manifest));
        $base = decode('cp' . Win32::GetACP(), $base, FB_CROAK) if $^O eq 'MSWin32';
        my $path = File::Spec->rel2abs($line, $base);
        # Windows Perl's file operations use the ANSI filesystem interface.
        $path = Win32::GetANSIPathName($path) if $^O eq 'MSWin32';
        -f $path or die "Missing fragment: $line\n";
        push @fragments, {name => $line, path => $path, text => read_utf8($path)};
    }
    @fragments or die "Manifest contains no fragments.\n";
    return @fragments;
}

sub build_document {
    my (@fragments) = @_;
    my ($document, $report) = ('', "fragment\tlines\n");
    for my $fragment (@fragments) {
        my $text = $fragment->{text};
        $text =~ s/\r\n/\n/g;
        my $lines = () = $text =~ /\n/g;
        $lines++ if length($text) && $text !~ /\n\z/;
        $document .= '# ' . basename($fragment->{name}) . "\n\n" . $text;
        $document .= "\n" if length($text) && $text !~ /\n\z/;
        $document .= "\n";
        $report .= "$fragment->{name}\t$lines\n";
    }
    return ($document, $report);
}

sub write_results {
    my ($output, $document, $report) = @_;
    my @destinations = ($output, "$output.report.txt");
    my @payloads = ($document, $report);
    my (@temporary, @created);
    eval {
        for my $i (0..1) {
            my ($file, $name) = tempfile('assemble-XXXXXX', DIR => dirname($destinations[$i]), UNLINK => 0);
            push @temporary, $name;
            binmode $file, ':raw';
            print {$file} encode('UTF-8', $payloads[$i], FB_CROAK) or die "Cannot write result: $!\n";
            close $file or die "Cannot close result: $!\n";
        }
        for my $i (0..1) {
            -e $destinations[$i] and die "Result already exists: $destinations[$i]\n";
            rename $temporary[$i], $destinations[$i] or die "Cannot save result: $!\n";
            push @created, $destinations[$i];
        }
        1;
    } or do {
        my $error = $@;
        unlink $_ for grep { -e $_ } (@temporary, @created);
        die $error;
    };
}

sub run {
    if (@ARGV == 1 && $ARGV[0] eq '--help') {
        print "Usage: perl main.pl <manifest.txt> <output.txt>\n"; return;
    }
    @ARGV == 2 or die "Usage: perl main.pl <manifest.txt> <output.txt>\n";
    my ($manifest, $output) = @ARGV;
    my @fragments = load_fragments($manifest);
    my %inputs = map { path_key($_) => 1 } ($manifest, map { $_->{path} } @fragments);
    for my $target ($output, "$output.report.txt") {
        $inputs{path_key($target)} and die "Output must not replace an input file.\n";
        -e $target and die "Result already exists: $target\n";
    }
    print "Fragments:\n";
    print '  ' . $_->{name} . "\n" for @fragments;
    print "Assemble? [y/N]: ";
    my $answer = <STDIN> // '';
    $answer =~ s/^\s+|\s+$//g;
    if (lc($answer) ne 'y' && lc($answer) ne 'yes') { print "Cancelled.\n"; return; }
    my ($document, $report) = build_document(@fragments);
    write_results($output, $document, $report);
    print "Saved: $output\nReport: $output.report.txt\n";
}

binmode STDOUT, ':encoding(UTF-8)';
binmode STDERR, ':encoding(UTF-8)';
$| = 1;
eval { run(); 1 } or do { my $error = $@ || 'Unknown error'; print STDERR "Error: $error"; exit 2; };
