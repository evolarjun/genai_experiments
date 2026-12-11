#!/usr/bin/env perl
# t/amrdiff.t - Regression tests for amrdiff.pl

use strict;
use warnings;
use Test::More;
use File::Temp ();
use FindBin qw($Bin);
use File::Spec;

my $SCRIPT = File::Spec->catfile($Bin, '..', 'amrdiff.pl');
ok(-f $SCRIPT, "amrdiff.pl exists at $SCRIPT");
ok(-x $SCRIPT, "amrdiff.pl is executable");

sub run_cmd {
    my (@args) = @_;
    my ($out_fh, $out_fn) = File::Temp::tempfile(UNLINK => 1);
    my ($err_fh, $err_fn) = File::Temp::tempfile(UNLINK => 1);
    close $out_fh;
    close $err_fh;

    my $cmd = join(' ', map { (/\s/ || $_ eq '') ? qq("$_") : $_ } ($^X, $SCRIPT, @args));
    my $rc = system("$cmd > $out_fn 2> $err_fn");
    my $exit_code = $rc >> 8;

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

subtest "CLI and argument validation" => sub {
    my ($rc, $out, $err) = run_cmd();
    isnt($rc, 0, "No arguments exits with error");
    like($err, qr/two input files required/i, "Mentions two input files required");

    ($rc, $out, $err) = run_cmd("dummy.tsv");
    isnt($rc, 0, "Single argument exits with error");

    ($rc, $out, $err) = run_cmd("-h");
    is($rc, 0, "-h exits 0");
    like($out, qr/Usage:\s+amrdiff\.pl/i, "-h shows usage");

    ($rc, $out, $err) = run_cmd("--help");
    is($rc, 0, "--help exits 0");
    like($out, qr/Usage:\s+amrdiff\.pl/i, "--help shows usage");

    ($rc, $out, $err) = run_cmd("non_existent_1.tsv", "non_existent_2.tsv");
    is($rc, 2, "Non-existent files exit with code 2");
    is($out, '', "No stdout on missing files");
    unlike($out . $err, qr/Usage:/i, "No usage banner on missing files");
    like($err, qr/Error: File 'non_existent_1\.tsv' does not exist\./, "Mentions first missing file");
    like($err, qr/Error: File 'non_existent_2\.tsv' does not exist\./, "Mentions second missing file");
};

subtest "Input file validation" => sub {
    my $valid_tsv = "id\tval\n1\ta\n";
    my $f_valid   = write_temp_tsv($valid_tsv);

    # First file missing, second exists
    my ($rc, $out, $err) = run_cmd("missing_first.tsv", $f_valid);
    is($rc, 2, "First file missing exits 2");
    is($out, '', "First file missing produces empty stdout");
    like($err, qr/Error: File 'missing_first\.tsv' does not exist\./, "Reports missing first file");
    unlike($err, qr/\Q$f_valid\E/, "Does not report valid second file");
    unlike($out . $err, qr/Usage:/i, "No usage banner when first file missing");

    # First file exists, second missing
    ($rc, $out, $err) = run_cmd($f_valid, "missing_second.tsv");
    is($rc, 2, "Second file missing exits 2");
    is($out, '', "Second file missing produces empty stdout");
    like($err, qr/Error: File 'missing_second\.tsv' does not exist\./, "Reports missing second file");
    unlike($err, qr/\Q$f_valid\E/, "Does not report valid first file");

    # Both files missing
    ($rc, $out, $err) = run_cmd("missing_a.tsv", "missing_b.tsv");
    is($rc, 2, "Both files missing exits 2");
    is($out, '', "Both files missing produces empty stdout");
    like($err, qr/Error: File 'missing_a\.tsv' does not exist\./, "Reports missing_a.tsv");
    like($err, qr/Error: File 'missing_b\.tsv' does not exist\./, "Reports missing_b.tsv");

    # Missing file with --html emits no partial HTML
    ($rc, $out, $err) = run_cmd("--html", "missing_html.tsv", $f_valid);
    is($rc, 2, "Missing file with --html exits 2");
    is($out, '', "No partial HTML emitted on missing file");
    like($err, qr/Error: File 'missing_html\.tsv' does not exist\./, "Reports missing file with --html");

    # Broken symlink
    my $tmpdir = File::Temp::tempdir(CLEANUP => 1);
    my $broken_link = File::Spec->catfile($tmpdir, "broken.tsv");
    symlink(File::Spec->catfile($tmpdir, "no_such_target.tsv"), $broken_link)
        or die "Cannot create broken symlink: $!";
    ($rc, $out, $err) = run_cmd($broken_link, $f_valid);
    is($rc, 2, "Broken symlink exits 2");
    is($out, '', "Broken symlink produces empty stdout");
    like($err, qr/Error: File '\Q$broken_link\E' does not exist\./, "Broken symlink reported as not existing");

    # Directory input (directory + valid file, and missing + directory)
    ($rc, $out, $err) = run_cmd($tmpdir, $f_valid);
    is($rc, 2, "Directory + valid file exits 2");
    is($out, '', "Directory input produces empty stdout");
    like($err, qr/Error: '\Q$tmpdir\E' is a directory\./, "Reports directory error");
    unlike($err, qr/is empty/i, "Does not report directory as empty");

    ($rc, $out, $err) = run_cmd("missing_with_dir.tsv", $tmpdir);
    is($rc, 2, "Missing file + directory exits 2");
    is($out, '', "Missing file + directory produces empty stdout");
    like($err, qr/Error: File 'missing_with_dir\.tsv' does not exist\./, "Reports missing file alongside directory");
    like($err, qr/Error: '\Q$tmpdir\E' is a directory\./, "Reports directory alongside missing file");

    # Unreadable file
    subtest "Unreadable file check" => sub {
        plan skip_all => "Running as root; chmod 0000 still readable" if $< == 0;
        my $unreadable = File::Spec->catfile($tmpdir, "unreadable.tsv");
        open my $ufh, '>', $unreadable or die "Cannot create $unreadable: $!";
        print $ufh $valid_tsv;
        close $ufh;
        chmod 0000, $unreadable or die "chmod failed: $!";

        my ($urc, $uout, $uerr) = run_cmd($unreadable, $f_valid);
        chmod 0600, $unreadable;
        is($urc, 2, "Unreadable file exits 2");
        is($uout, '', "Unreadable file produces empty stdout");
        like($uerr, qr/Error: File '\Q$unreadable\E' is not readable\./, "Reports unreadable file");
    };

    # Readable FIFO / bash process substitution
    my $bash_out_fn = File::Spec->catfile($tmpdir, "bash_out.txt");
    my $bash_err_fn = File::Spec->catfile($tmpdir, "bash_err.txt");
    my $bash_cmd = qq{"$SCRIPT" --no-color <(printf 'id\\tval\\n1\\ta\\n') <(printf 'id\\tval\\n1\\tb\\n') > "$bash_out_fn" 2> "$bash_err_fn"};
    my $brc = system("bash", "-c", $bash_cmd);
    my $bexit = $brc >> 8;
    open my $bfh_out, '<', $bash_out_fn or die "Cannot read $bash_out_fn: $!";
    my $bout = do { local $/; <$bfh_out> } // '';
    close $bfh_out;
    is($bexit, 0, "Bash process substitution (FIFOs) exits 0");
    like($bout, qr/<\s+1\s+a.*>\s+1\s+b/s, "Bash process substitution produces diff output");
};

subtest "Identical files" => sub {
    my $tsv = "id\tgene\tchrom\tpos\n1\tblaTEM\tchr1\t100\n2\ttetA\tchr1\t200\n";
    my $f1 = write_temp_tsv($tsv);
    my $f2 = write_temp_tsv($tsv);

    my ($rc, $out, $err) = run_cmd($f1, $f2);
    is($rc, 0, "Exit 0 for identical files");
    like($out, qr/id\s+gene\s+chrom\s+pos/, "Header is displayed");
    unlike($out, qr/<|>/, "No diff markers < or > for identical files");
};

subtest "Cell and character level diffs" => sub {
    my $tsv1 = "id\tgene\tchrom\tpos\tqual\n"
             . "v1\tblaTEM-1\tchr1\t10234\t99\n"
             . "v2\ttetA\tchr1\t20500\t95\n";
    my $tsv2 = "id\tgene\tchrom\tpos\tqual\n"
             . "v1\tblaTEM-1\tchr1\t10243\t87\n"
             . "v2\ttetA\tchr1\t20500\t95\n";

    my $f1 = write_temp_tsv($tsv1);
    my $f2 = write_temp_tsv($tsv2);

    my ($rc, $out, $err) = run_cmd($f1, $f2);
    is($rc, 0, "Exit 0 on modified cell");
    like($out, qr/<.*v1.*102.*34.*99/s, "Found < line with old values");
    like($out, qr/>.*v1.*102.*43.*87/s, "Found > line with new values");

    # Verify bold/underline character diff ANSI escapes in changed cell
    like($out, qr/\e\[38;5;203;1;4m34/, "Old changed characters have bold/underline red escape");
    like($out, qr/\e\[38;5;77;1;4m43/, "New changed characters have bold/underline green escape");

    # Verify marker colors
    like($out, qr/\e\[38;5;203m<\s+/, "Old marker < is colored red");
    like($out, qr/\e\[38;5;77m>\s+/, "New marker > is colored green");

    # Verify unchanged cells on the changed line transition to plain text
    like($out, qr/\e\[0mv1\s+blaTEM-1/, "Unchanged cells on modified line are in plain text");
};

subtest "Row insertions and deletions" => sub {
    my $tsv1 = "id\tgene\n"
             . "1\tbla\n"
             . "2\ttet\n"
             . "3\tsul\n";
    my $tsv2 = "id\tgene\n"
             . "1\tbla\n"
             . "3\tsul\n"
             . "4\tqnr\n";

    my $f1 = write_temp_tsv($tsv1);
    my $f2 = write_temp_tsv($tsv2);

    my ($rc, $out, $err) = run_cmd($f1, $f2);
    is($rc, 0, "Exit 0 on add/delete");
    like($out, qr/<\s+2\s+tet/, "Found deleted row with < marker");
    like($out, qr/>\s+4\s+qnr/, "Found added row with > marker");
};

subtest "Context line control (-C)" => sub {
    my $header = "id\tval\n";
    my @rows1 = map { "$_\tv$_\n" } 1 .. 20;
    my @rows2 = @rows1;
    $rows2[9] = "10\tMODIFIED\n"; # Change row 10

    my $f1 = write_temp_tsv($header . join('', @rows1));
    my $f2 = write_temp_tsv($header . join('', @rows2));

    # Test -C 0: only diff rows, no unchanged context lines
    my ($rc0, $out0) = run_cmd("-C", "0", $f1, $f2);
    is($rc0, 0, "-C 0 exits 0");
    like($out0, qr/<.*10.*v10/, "-C 0 has old diff line");
    like($out0, qr/>.*10.*MODIFIED/, "-C 0 has new diff line");
    unlike($out0, qr/\b9\s+v9\b/, "-C 0 does not show row 9 context");
    unlike($out0, qr/\b11\s+v11\b/, "-C 0 does not show row 11 context");
    like($out0, qr/\.\.\. 9 identical lines \.\.\./, "-C 0 folds 9 identical lines before");
    like($out0, qr/\.\.\. 10 identical lines \.\.\./, "-C 0 folds 10 identical lines after");

    # Test -C 2: shows 2 lines before (8, 9) and 2 lines after (11, 12)
    my ($rc2, $out2) = run_cmd("-C", "2", $f1, $f2);
    is($rc2, 0, "-C 2 exits 0");
    like($out2, qr/\b8\s+v8\b/, "-C 2 shows row 8 context");
    like($out2, qr/\b9\s+v9\b/, "-C 2 shows row 9 context");
    like($out2, qr/\b11\s+v11\b/, "-C 2 shows row 11 context");
    like($out2, qr/\b12\s+v12\b/, "-C 2 shows row 12 context");
    unlike($out2, qr/\b7\s+v7\b/, "-C 2 does not show row 7 (folded)");
    unlike($out2, qr/\b13\s+v13\b/, "-C 2 does not show row 13 (folded)");

sub strip_ansi {
    my ($str) = @_;
    $str =~ s/\e\[[0-9;]*m//g;
    return $str;
}

    # Test -C -1: shows all lines without folding
    my ($rc_all, $out_all) = run_cmd("-C", "-1", $f1, $f2);
    is($rc_all, 0, "-C -1 exits 0");
    unlike($out_all, qr/\.\.\. identical lines \.\.\./, "-C -1 has no folded lines");
    my $clean_all = strip_ansi($out_all);
    for my $r (1 .. 20) {
        like($clean_all, qr/\b$r\s+(v$r|MODIFIED)\b/, "-C -1 contains row $r");
    }
};

subtest "ANSI optimization and --no-color" => sub {
    my $header = "id\tcolA\tcolB\n";
    my $r1 = "1\tfoo\tbar\n";
    my $r2 = "2\tbaz\tqux\n";
    my $f1 = write_temp_tsv($header . $r1 . $r2);
    my $f2 = write_temp_tsv($header . $r1 . "2\tbaz\tMODIFIED\n");

    # Test --no-color
    my ($rc_nc, $out_nc) = run_cmd("--no-color", $f1, $f2);
    is($rc_nc, 0, "--no-color exits 0");
    unlike($out_nc, qr/\e\[[0-9;]*m/, "--no-color outputs zero ANSI escape codes");

    # Test ANSI state minimization: context line has exactly 2 escape codes (start dim and EOL reset)
    my ($rc_ansi, $out_ansi) = run_cmd($f1, $f2);
    my @lines = split /\r?\n/, $out_ansi;
    # Line 2 is the unchanged context line for row 1
    my $ctx_line = $lines[1];
    my @escapes = ($ctx_line =~ /\e\[[0-9;]*m/g);
    is(scalar(@escapes), 2, "Unchanged context row emits exactly 2 ANSI codes across all columns");
    like($ctx_line, qr/^\e\[38;5;244m/, "Context row starts with dim code");
    like($ctx_line, qr/\e\[0m$/, "Context row ends with reset code");
};

subtest "Side-by-side view (-y)" => sub {
    my $tsv1 = "id\tgene\n1\tbla\n2\ttet\n";
    my $tsv2 = "id\tgene\n1\tbla\n2\tvan\n";
    my $f1 = write_temp_tsv($tsv1);
    my $f2 = write_temp_tsv($tsv2);

    my ($rc, $out) = run_cmd("-y", $f1, $f2);
    is($rc, 0, "-y exits 0");
    my $clean_y = strip_ansi($out);
    like($clean_y, qr/\s+\|\s+/, "-y output contains vertical divider ' | '");
    like($clean_y, qr/^\s+id\s+gene\s+\|\s+id\s+gene/m, "-y duplicates header on both panes");
    like($clean_y, qr/\b3\s+2\s+tet\s+\|\s+3\s+2\s+van/, "-y shows diff on paired panes");
    like($out, qr/\|\s+\e\[38;5;77m\s*3\s+/, "-y right pane line number is colored green");
};

subtest "HTML output (--html)" => sub {
    my $tsv1 = "id\tgene\n1\tblaTEM\n";
    my $tsv2 = "id\tgene\n1\tblaSHV\n";
    my $f1 = write_temp_tsv($tsv1);
    my $f2 = write_temp_tsv($tsv2);

    my ($rc, $out) = run_cmd("--html", $f1, $f2);
    is($rc, 0, "--html exits 0");
    like($out, qr/<!doctype html>/i, "HTML header present");
    like($out, qr/<div class="diff-container"><pre>/, "Pre container present");
    like($out, qr/<span class="del">/, "Contains span class='del'");
    like($out, qr/<span class="del_ch">TEM<\/span>/, "Contains character diff span class='del_ch'");
    like($out, qr/<span class="add_ch">SHV<\/span>/, "Contains character diff span class='add_ch'");
    like($out, qr/<\/pre><\/div>\s*<\/body>\s*<\/html>/, "HTML footer present");
};

subtest "Tab-delimited output (-t, --tab, --tsv)" => sub {
    my $tsv1 = "id\tgene\tcount\n"
             . "1\tblaTEM-1\t10\n"
             . "2\ttetA\t20\n"
             . "3\tsul1\t30\n";
    my $tsv2 = "id\tgene\tcount\n"
             . "1\tblaTEM-1\t10\n"
             . "2\ttetA\t25\n"
             . "4\tqnrS\t40\n";
    my $f1 = write_temp_tsv($tsv1);
    my $f2 = write_temp_tsv($tsv2);

    # Mutual exclusivity checks
    my ($rc_ty, $out_ty, $err_ty) = run_cmd("-t", "-y", $f1, $f2);
    isnt($rc_ty, 0, "-t and -y exits with error");
    like($err_ty, qr/--tab and --side-by-side cannot be used together/i, "Errors on -t with -y");

    my ($rc_th, $out_th, $err_th) = run_cmd("--tab", "--html", $f1, $f2);
    isnt($rc_th, 0, "--tab and --html exits with error");
    like($err_th, qr/--tab and --html cannot be used together/i, "Errors on --tab with --html");

    # Test pure text TSV with --no-color
    my ($rc_t, $out_t, $err_t) = run_cmd("-t", "--no-color", "-C", "-1", $f1, $f2);
    is($rc_t, 0, "-t with --no-color exits 0");
    my @lines = split /\r?\n/, $out_t;
    # Check header
    is($lines[0], "\tid\tgene\tcount", "Header starts with tab (empty indicator)");
    # Check unchanged context
    is($lines[1], "\t1\tblaTEM-1\t10", "Unchanged row starts with tab (empty indicator)");
    # Check modified row (< and >)
    is($lines[2], "<\t2\ttetA\t20", "Deleted row starts with < followed by tab");
    is($lines[3], ">\t2\ttetA\t25", "Added row starts with > followed by tab");
    # Check row 3 deleted, row 4 added
    is($lines[4], "<\t3\tsul1\t30", "Removed row 3 starts with < followed by tab");
    is($lines[5], ">\t4\tqnrS\t40", "Added row 4 starts with > followed by tab");

    # Verify every line has exactly 4 tab-delimited columns (indicator + 3 data columns)
    for my $idx (0 .. $#lines) {
        my @cols = split /\t/, $lines[$idx], -1;
        is(scalar(@cols), 4, "Line $idx has exactly 4 tab-delimited columns");
    }

    # Verify --tab and --tsv produce identical output
    my ($rc_tab, $out_tab) = run_cmd("--tab", "--no-color", "-C", "-1", $f1, $f2);
    is($out_tab, $out_t, "--tab produces same output as -t");

    my ($rc_tsv, $out_tsv) = run_cmd("--tsv", "--no-color", "-C", "-1", $f1, $f2);
    is($out_tsv, $out_t, "--tsv produces same output as -t");

    # Test fold formatting with context folding
    my ($rc_fold, $out_fold) = run_cmd("-t", "--no-color", "-C", "0", $f1, $f2);
    is($rc_fold, 0, "-t with folds exits 0");
    like($out_fold, qr/^# \.\.\. 1 identical line \.\.\.$/m, "Folds start with '# ' in tab mode");

    # Test ANSI colors in tab mode (by default)
    my ($rc_col, $out_col) = run_cmd("-t", $f1, $f2);
    is($rc_col, 0, "-t with default colors exits 0");
    like($out_col, qr/\e\[38;5;203m</, "< marker is colored red");
    like($out_col, qr/\e\[38;5;77m>/, "> marker is colored green");
    like($out_col, qr/\e\[38;5;203;1;4m0/, "Char diff 0 has bold/underlined red");
    like($out_col, qr/\e\[38;5;77;1;4m5/, "Char diff 5 has bold/underlined green");
};

subtest "Smoke tests on real test_data files" => sub {
    my $data_dir = File::Spec->catdir($Bin, '..', 'test_data');
    plan skip_all => "test_data directory not found" unless -d $data_dir;

    # Test set 1: GCA_006131345.1
    my $g1_old = File::Spec->catfile($data_dir, 'GCA_006131345.1.amrfinder_old');
    my $g1_new = File::Spec->catfile($data_dir, 'GCA_006131345.1.amrfinder_new');
    if (-f $g1_old && -f $g1_new) {
        my ($rc, $out) = run_cmd($g1_old, $g1_new);
        is($rc, 0, "GCA_006131345.1 diff exits 0");
        like($out, qr/oqxA/, "Detects oqxA difference in GCA_006131345.1");
        like($out, qr/qacE/, "Detects qacE difference in GCA_006131345.1");

        my ($rc_y, $out_y) = run_cmd("-y", $g1_old, $g1_new);
        is($rc_y, 0, "GCA_006131345.1 side-by-side exits 0");
        like($out_y, qr/ \| /, "GCA_006131345.1 side-by-side has divider");

        my ($rc_h, $out_h) = run_cmd("--html", $g1_old, $g1_new);
        is($rc_h, 0, "GCA_006131345.1 HTML exits 0");
        like($out_h, qr/<!doctype html>/, "GCA_006131345.1 HTML generated");

        # Ignore columns where qacE differs: Start, Target length, % Coverage of reference, % Identity to reference, Alignment length
        my ($rc_ig, $out_ig) = run_cmd("-I", "Start,Target length,% Coverage of reference,% Identity to reference,Alignment length", $g1_old, $g1_new);
        is($rc_ig, 0, "GCA_006131345.1 with -I exits 0");
        like($out_ig, qr/oqxA/, "Still detects oqxA difference");
        unlike($out_ig, qr/<.*qacE/, "qacE difference is suppressed with -I");
        unlike($out_ig, qr/>.*qacE/, "qacE difference is suppressed with -I");
    }

    # Test set 2: GCA_029070155.1 (deleted row)
    my $g2_old = File::Spec->catfile($data_dir, 'GCA_029070155.1.amrfinder_old');
    my $g2_new = File::Spec->catfile($data_dir, 'GCA_029070155.1.amrfinder_new');
    if (-f $g2_old && -f $g2_new) {
        my ($rc, $out) = run_cmd($g2_old, $g2_new);
        is($rc, 0, "GCA_029070155.1 diff exits 0");
        like($out, qr/<\s+NA.*ere\(A\)/, "Detects deleted row ere(A)");
    }

    # Test set 3: GCA_043566345.1 (added row / changed point mutation)
    my $g3_old = File::Spec->catfile($data_dir, 'GCA_043566345.1.amrfinder_old');
    my $g3_new = File::Spec->catfile($data_dir, 'GCA_043566345.1.amrfinder_new');
    if (-f $g3_old && -f $g3_new) {
        my ($rc, $out) = run_cmd($g3_old, $g3_new);
        is($rc, 0, "GCA_043566345.1 diff exits 0");
        like($out, qr/mexR/, "Detects mexR difference in GCA_043566345.1");
    }
};

subtest "Ignore column option (-I, --ignore-column)" => sub {
    # 1. Validation tests
    my $tsv_base = "id\tgene\tcount\n1\tA\t10\n2\tB\t20\n";
    my $tsv_diff = "id\tgene\tcount\n1\tA\t15\n2\tB\t20\n";
    my $f1 = write_temp_tsv($tsv_base);
    my $f2 = write_temp_tsv($tsv_diff);

    my ($rc, $out, $err) = run_cmd("-I", "nonexistent", $f1, $f2);
    isnt($rc, 0, "Non-existent column name exits with error");
    like($err, qr/Column 'nonexistent' not found in header/, "Error message names missing column");

    ($rc, $out, $err) = run_cmd("-I", "0", $f1, $f2);
    isnt($rc, 0, "0 index exits with error");
    like($err, qr/Column index '0' must be >= 1/, "Error message mentions >= 1");

    ($rc, $out, $err) = run_cmd("-I", "-1", $f1, $f2);
    isnt($rc, 0, "Negative index exits with error");
    like($err, qr/Column index '-1' must be >= 1/, "Error message mentions >= 1");

    ($rc, $out, $err) = run_cmd("-I", "99", $f1, $f2);
    isnt($rc, 0, "Out-of-range index exits with error");
    like($err, qr/Column index '99' out of range/, "Error message mentions out of range");

    ($rc, $out, $err) = run_cmd("-I", "", $f1, $f2);
    isnt($rc, 0, "Empty column spec exits with error");
    like($err, qr/Empty column name or index/, "Error message mentions empty column name");

    # Mismatched header between files
    my $tsv_mismatch = "id\tdifferent\tcount\n1\tA\t10\n";
    my $f_mis = write_temp_tsv($tsv_mismatch);
    ($rc, $out, $err) = run_cmd("-I", "gene", $f1, $f_mis);
    isnt($rc, 0, "Mismatched header between files exits with error");
    like($err, qr/does not match/, "Error message mentions header mismatch");

    # 2. Diff suppression and folding when only ignored column differs
    ($rc, $out, $err) = run_cmd("-I", "count", $f1, $f2);
    is($rc, 0, "Exits 0 when ignoring count column");
    unlike($out, qr/<|>/, "No diff markers < or > when ignoring the only differing column");
    like($out, qr/\.\.\. 2 identical lines \.\.\./, "Folds identical rows when differences are ignored");

    # 3. Numeric 1-based index support
    ($rc, $out, $err) = run_cmd("-I", "3", $f1, $f2);
    is($rc, 0, "Exits 0 when ignoring column by index 3");
    unlike($out, qr/<|>/, "No diff markers when using 1-based index");
    like($out, qr/\.\.\. 2 identical lines \.\.\./, "Folds rows when using 1-based index");

    # 4. Comma-separated list and whitespace tolerance
    my $tsv_multi1 = "id\tgene\tcount\tcomment\n1\tA\t10\tfoo\n";
    my $tsv_multi2 = "id\tgene\tcount\tcomment\n1\tA\t15\tbar\n";
    my $fm1 = write_temp_tsv($tsv_multi1);
    my $fm2 = write_temp_tsv($tsv_multi2);

    ($rc, $out, $err) = run_cmd("-I", "count, comment", $fm1, $fm2);
    is($rc, 0, "Exits 0 with comma-separated list and spaces");
    unlike($out, qr/<|>/, "Suppresses differences in both comma-separated columns");

    # Repeatable -I flag
    ($rc, $out, $err) = run_cmd("-I", "count", "-I", "comment", $fm1, $fm2);
    is($rc, 0, "Exits 0 with multiple -I flags");
    unlike($out, qr/<|>/, "Suppresses differences across multiple -I flags");

    # 5. Context line (-C -1) styling for ignored differences on unchanged rows:
    # Character-level diff within field is underlined with dimmed underline (\e[38;5;244;4m)
    my $tsv_ctx1 = "id\tval\n1\tabc10xyz\n";
    my $tsv_ctx2 = "id\tval\n1\tabc20xyz\n";
    my $fc1 = write_temp_tsv($tsv_ctx1);
    my $fc2 = write_temp_tsv($tsv_ctx2);

    ($rc, $out, $err) = run_cmd("-C", "-1", "-I", "val", $fc1, $fc2);
    is($rc, 0, "Exits 0 with -C -1 and -I");
    unlike($out, qr/<|>/, "Row is unchanged context row");
    like($out, qr/\e\[38;5;244;4m1/, "Differing middle character '1' in context row has dimmed underline");
    like($out, qr/abc/, "Prefix 'abc' is present");
    like($out, qr/xyz/, "Suffix 'xyz' is present");

    # 6. Changed row styling:
    # When non-ignored column differs, row is changed (< and >).
    # Differing non-ignored column has red/green diff.
    # Differing ignored column has plain text with plain underline (\e[4m), NOT red/green.
    my $tsv_ch1 = "id\tval\tstatus\n1\tabc10xyz\tFAIL\n";
    my $tsv_ch2 = "id\tval\tstatus\n1\tabc20xyz\tPASS\n";
    my $fch1 = write_temp_tsv($tsv_ch1);
    my $fch2 = write_temp_tsv($tsv_ch2);

    ($rc, $out, $err) = run_cmd("-I", "val", $fch1, $fch2);
    is($rc, 0, "Exits 0 on changed row with ignored column");
    like($out, qr/<.*FAIL/, "Found < line with FAIL");
    like($out, qr/>.*PASS/, "Found > line with PASS");
    # Check that status has red/green diffs
    like($out, qr/\e\[38;5;203;1;4mFAIL/, "status FAIL has bold underlined red");
    like($out, qr/\e\[38;5;77;1;4mPASS/, "status PASS has bold underlined green");
    # Check that differing char in ignored column has plain underline (\e[4m), NOT red/green
    like($out, qr/\e\[4m1\e\[0m/, "Ignored char '1' on < line has plain underline");
    like($out, qr/\e\[4m2\e\[0m/, "Ignored char '2' on > line has plain underline");
    unlike($out, qr/\e\[38;5;203;1;4m1/, "Ignored char '1' does NOT have red diff attribute");
    unlike($out, qr/\e\[38;5;77;1;4m2/, "Ignored char '2' does NOT have green diff attribute");

    # 7. Side-by-side mode (-y) with ignored column
    ($rc, $out, $err) = run_cmd("-y", "-C", "-1", "-I", "val", $fc1, $fc2);
    is($rc, 0, "-y with -I exits 0");
    like($out, qr/ \| /, "Side-by-side divider present");
    like($out, qr/\e\[38;5;244;4m1.*\|.*\e\[38;5;244;4m2/s, "Left pane shows file 1 val with dimmed underline, right pane shows file 2 val with dimmed underline");

    # 8. HTML mode (--html)
    ($rc, $out, $err) = run_cmd("--html", "-C", "-1", "-I", "val", $fc1, $fc2);
    is($rc, 0, "--html with -I exits 0");
    like($out, qr/<span class="dim_u">1<\/span>/, "HTML contains dim_u span for context ignored diff");
    like($out, qr/ignore-column=val/, "HTML meta includes ignore-column");

    ($rc, $out, $err) = run_cmd("--html", "-I", "val", $fch1, $fch2);
    is($rc, 0, "--html on changed row with -I exits 0");
    like($out, qr/<span class="plain_u">1<\/span>/, "HTML contains plain_u span for changed row ignored diff");

    # 9. --no-color mode
    ($rc, $out, $err) = run_cmd("--no-color", "-I", "val", $fch1, $fch2);
    is($rc, 0, "--no-color with -I exits 0");
    unlike($out, qr/\e\[/, "Zero ANSI escapes with --no-color");

    # 10. Duplicate column headers: ignores all columns with matching name
    my $tsv_dup1 = "id\tscore\tscore\n1\t10\t100\n";
    my $tsv_dup2 = "id\tscore\tscore\n1\t20\t200\n";
    my $fdup1 = write_temp_tsv($tsv_dup1);
    my $fdup2 = write_temp_tsv($tsv_dup2);

    ($rc, $out, $err) = run_cmd("-I", "score", $fdup1, $fdup2);
    is($rc, 0, "Exits 0 when ignoring duplicate column header name");
    unlike($out, qr/<|>/, "Both columns named 'score' are ignored");
};

done_testing();
