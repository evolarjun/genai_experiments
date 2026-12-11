#!/usr/bin/env perl
# t/cdiff.t - Regression tests for cdiff wrapper script

use strict;
use warnings;
use Test::More;
use File::Temp ();
use FindBin qw($Bin);
use File::Spec;

my $CDIFF = File::Spec->catfile($Bin, '..', 'cdiff');
ok(-f $CDIFF, "cdiff exists at $CDIFF");
ok(-x $CDIFF, "cdiff is executable");

sub run_cdiff {
    my ($exe, @args) = @_;
    my ($out_fh, $out_fn) = File::Temp::tempfile(UNLINK => 1);
    my ($err_fh, $err_fn) = File::Temp::tempfile(UNLINK => 1);
    close $out_fh;
    close $err_fh;

    my $pid = fork();
    die "fork failed: $!" unless defined $pid;
    if ($pid == 0) {
        open STDOUT, '>', $out_fn or die "Redirect STDOUT failed: $!";
        open STDERR, '>', $err_fn or die "Redirect STDERR failed: $!";
        exec($exe, @args) or die "exec '$exe' failed: $!";
    }
    waitpid($pid, 0);
    my $exit_code = $? >> 8;

    open my $rfh_out, '<', $out_fn or die "Cannot read $out_fn: $!";
    my $stdout = do { local $/; <$rfh_out> } // '';
    close $rfh_out;

    open my $rfh_err, '<', $err_fn or die "Cannot read $err_fn: $!";
    my $stderr = do { local $/; <$rfh_err> } // '';
    close $rfh_err;

    return ($exit_code, $stdout, $stderr);
}

sub write_temp_tsv {
    my ($content) = @_;
    my ($fh, $filename) = File::Temp::tempfile(SUFFIX => '.tsv', UNLINK => 1);
    print $fh $content;
    close $fh;
    return $filename;
}

my $f1 = write_temp_tsv("id\tgene\tcount\n1\tblaTEM\t10\n2\ttetA\t20\n");
my $f2 = write_temp_tsv("id\tgene\tcount\n1\tblaTEM\t10\n2\ttetA\t25\n");

subtest "Non-TTY execution and flag forwarding" => sub {
    my ($rc, $out, $err) = run_cdiff($CDIFF, $f1, $f2);
    is($rc, 0, "cdiff exits 0 on valid files");
    my $clean_out = $out;
    $clean_out =~ s/\e\[[0-9;]*m//g;
    like($clean_out, qr/<\s+2\s+tetA.*20/s, "stdout has old row");
    like($clean_out, qr/>\s+2\s+tetA.*25/s, "stdout has new row");
    is($err, '', "stderr is empty on valid diff");

    # Flag forwarding: -y, -I, -h, --no-color
    ($rc, $out, $err) = run_cdiff($CDIFF, "-y", "--no-color", $f1, $f2);
    is($rc, 0, "cdiff -y --no-color exits 0");
    like($out, qr/ \| /, "Forwards -y side-by-side flag");
    unlike($out, qr/\e\[/, "Forwards --no-color flag");

    ($rc, $out, $err) = run_cdiff($CDIFF, "-I", "count", $f1, $f2);
    is($rc, 0, "cdiff -I count exits 0");
    unlike($out, qr/<|>/, "Forwards -I flag to ignore differing column");

    ($rc, $out, $err) = run_cdiff($CDIFF, "-h");
    is($rc, 0, "cdiff -h exits 0");
    like($out, qr/Usage:\s+amrdiff\.pl/, "Forwards -h help flag");

    # Error propagation: missing files
    ($rc, $out, $err) = run_cdiff($CDIFF, "missing_1.tsv", "missing_2.tsv");
    is($rc, 2, "cdiff exits 2 on missing files");
    is($out, '', "cdiff stdout is empty on missing files");
    like($err, qr/Error: File 'missing_1\.tsv' does not exist\./, "stderr reports first missing file");
    like($err, qr/Error: File 'missing_2\.tsv' does not exist\./, "stderr reports second missing file");

    # Error propagation: wrong argument count
    ($rc, $out, $err) = run_cdiff($CDIFF, $f1);
    is($rc, 1, "cdiff exits 1 on wrong argument count");
    like($err, qr/two input files required/i, "stderr reports argument count error");
};

subtest "Symlink invocation" => sub {
    my $tmpdir = File::Temp::tempdir(CLEANUP => 1);
    my $abs_cdiff = File::Spec->rel2abs($CDIFF);
    my $link1 = File::Spec->catfile($tmpdir, "cdiff_link1");
    my $link2 = File::Spec->catfile($tmpdir, "cdiff_link2");
    symlink($abs_cdiff, $link1) or die "symlink 1 failed: $!";
    symlink($link1, $link2)     or die "symlink 2 failed: $!";

    my ($rc, $out, $err) = run_cdiff($link2, "--no-color", $f1, $f2);
    is($rc, 0, "Symlinked cdiff exits 0 on valid diff");
    like($out, qr/<\s+2\s+tetA\s+20/, "Symlinked cdiff produces expected diff");

    ($rc, $out, $err) = run_cdiff($link2, "no_such_a.tsv", $f2);
    is($rc, 2, "Symlinked cdiff exits 2 on missing file");
    is($out, '', "Symlinked cdiff stdout is empty on missing file");
    like($err, qr/Error: File 'no_such_a\.tsv' does not exist\./, "Symlinked cdiff reports missing file");
};

subtest "TTY execution skips less on error and invokes less on success" => sub {
    plan skip_all => "IO::Pty not available" unless eval { require IO::Pty; 1 };

    my $tmpdir = File::Temp::tempdir(CLEANUP => 1);
    my $bin_dir = File::Spec->catdir($tmpdir, "bin");
    mkdir $bin_dir or die "mkdir $bin_dir failed: $!";

    my $args_marker  = File::Spec->catfile($tmpdir, "less_args.txt");
    my $stdin_marker = File::Spec->catfile($tmpdir, "less_stdin.txt");
    my $fake_less    = File::Spec->catfile($bin_dir, "less");

    open my $lfh, '>', $fake_less or die "Cannot write $fake_less: $!";
    print $lfh <<"SH";
#!/usr/bin/env bash
printf '%s\\n' "\$*" > "$args_marker"
cat > "$stdin_marker"
exit 0
SH
    close $lfh;
    chmod 0755, $fake_less or die "chmod failed: $!";

    my $run_in_pty = sub {
        my (@args) = @_;
        unlink $args_marker, $stdin_marker;

        my $pty   = IO::Pty->new();
        my $slave = $pty->slave();
        my ($err_fh, $err_fn) = File::Temp::tempfile(UNLINK => 1);
        close $err_fh;

        my $pid = fork();
        die "fork failed: $!" unless defined $pid;
        if ($pid == 0) {
            $pty->make_slave_controlling_terminal();
            open STDOUT, '>&', $slave or die "Cannot dup STDOUT to PTY slave: $!";
            open STDERR, '>', $err_fn  or die "Cannot redirect STDERR: $!";
            close $slave;
            close $pty;
            $ENV{PATH} = "$bin_dir:$ENV{PATH}";
            exec($CDIFF, @args) or die "exec $CDIFF failed: $!";
        }
        close $slave;

        my $pty_out = '';
        my $buf;
        while (1) {
            my $n = sysread($pty, $buf, 4096);
            last unless defined $n && $n > 0;
            $pty_out .= $buf;
        }
        waitpid($pid, 0);
        my $exit_code = $? >> 8;
        close $pty;

        open my $rfh_err, '<', $err_fn or die "Cannot read $err_fn: $!";
        my $stderr = do { local $/; <$rfh_err> } // '';
        close $rfh_err;

        return ($exit_code, $pty_out, $stderr);
    };

    # 1. Failure in TTY: less must NOT be invoked, stderr must have errors, exit must be 2
    my ($rc_fail, $pty_fail, $err_fail) = $run_in_pty->("tty_missing_1.tsv", "tty_missing_2.tsv");
    is($rc_fail, 2, "TTY failure exits 2");
    ok(!-e $args_marker, "less was NOT invoked when amrdiff.pl failed");
    like($err_fail, qr/Error: File 'tty_missing_1\.tsv' does not exist\./, "TTY stderr shows first missing file");
    like($err_fail, qr/Error: File 'tty_missing_2\.tsv' does not exist\./, "TTY stderr shows second missing file");

    # 2. Success in TTY: less MUST be invoked with -SR and receive diff output on stdin
    my ($rc_ok, $pty_ok, $err_ok) = $run_in_pty->("--no-color", $f1, $f2);
    is($rc_ok, 0, "TTY success exits 0");
    is($err_ok, '', "TTY success produces empty stderr");
    ok(-e $args_marker, "less WAS invoked on success");

    open my $afh, '<', $args_marker or die "Cannot read $args_marker: $!";
    my $less_args = do { local $/; <$afh> } // '';
    close $afh;
    like($less_args, qr/-SR/, "less received -SR flags");

    open my $sfh, '<', $stdin_marker or die "Cannot read $stdin_marker: $!";
    my $less_stdin = do { local $/; <$sfh> } // '';
    close $sfh;
    like($less_stdin, qr/<\s+2\s+tetA\s+20/, "less received old row on stdin");
    like($less_stdin, qr/>\s+2\s+tetA\s+25/, "less received new row on stdin");
};

done_testing();
