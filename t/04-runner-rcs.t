# vim: ts=4 sw=4 et sm ai smd sc bg=dark
# perltidy -i=4 -vt=1 -vtc=0 -lp -cti=1 -cab=1 -nbbc -csc -b
#######################################################################
# SPDX-License-Identifier: GPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Christopher Cashell <topher+github@zyp.org>
#######################################################################
# 04-runner-rcs.t - Tests for runner rcs.
#

use v5.20;
use warnings;
use utf8;
use Test::More;
use FindBin qw($RealBin);
use File::Spec;
use File::Temp qw(tempfile tempdir);
use lib File::Spec->catdir($RealBin, '..', 'lib');

# Skip if rcs tooling not available
my $CI_BIN = do {
    my $found;
    for my $dir (split /:/, ($ENV{PATH} // '/usr/bin:/usr/local/bin')) {
        if (-x "$dir/ci") { $found = "$dir/ci"; last }
    }
    $found;
};
plan skip_all => 'rcs tools (ci/rcsdiff) not found in PATH' unless $CI_BIN;

use_ok('ChangeTrack::Runner');

my $output_dir  = tempdir(CLEANUP => 1);
my $tracked_dir = tempdir(CLEANUP => 1);

# Helper: write a config file pointing at our temp dirs
sub write_config {
    my ($extra_tracks) = @_;
    my ($cfh, $cpath) = tempfile(SUFFIX => '.ini', UNLINK => 1);
    print $cfh "[global]\nvcs = rcs\noutput_dir = $output_dir\n\n[track]\n";
    print $cfh "$_\n" for @{ $extra_tracks // [] };
    close($cfh);
    return $cpath;
}

########################################################################
# Setup: Create A Test File
########################################################################
my $file1 = "$tracked_dir/app.conf";
open(my $fh, '>', $file1) or die $!;
print $fh "color = blue\nsize = 10\n";
close($fh);
chmod(0644, $file1);

my $cfg_path = write_config([$file1]);

########################################################################
# First Run: New File Detected
########################################################################
{
    my $runner = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $report = $runner->run;

    ok($report->has_changes, 'first run: has changes');
    is(scalar @{ $report->changes }, 1, 'first run: one change entry');
    is($report->changes->[0]{path}, $file1, 'first run: correct file path');
    ok($report->changes->[0]{is_new}, 'first run: marked as new');
    ok(-d "$output_dir/RCS", 'first run: RCS dir exists');
}

########################################################################
# Second Run: No Changes
########################################################################
{
    my $runner = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $report = $runner->run;

    ok(!$report->has_changes, 'second run: no changes');
    is($report->files_tracked, 1, 'second run: one file tracked');
}

########################################################################
# Modify Content -> Change Detected
########################################################################
{
    open(my $fh, '>', $file1) or die $!;
    print $fh "color = red\nsize = 10\n";
    close($fh);

    my $runner = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $report = $runner->run;

    ok($report->has_changes, 'content change: detected');
    my $c = $report->changes->[0];
    ok(!$c->{is_new},     'content change: not marked new');
    ok(@{ $c->{diff} } > 0, 'content change: diff lines present');
    like(join("\n", @{ $c->{diff} }), qr/red/, 'content change: diff contains new value');
}

########################################################################
# No Changes On Repeat Run After Content Change
########################################################################
{
    my $runner = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $report = $runner->run;
    ok(!$report->has_changes, 'after content change: second run is clean');
}

########################################################################
# Metadata-Only Change (Permission)
########################################################################
{
    chmod(0600, $file1);

    my $runner = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $report = $runner->run;

    ok($report->has_changes, 'perm change: detected');
    my $c = $report->changes->[0];
    ok($c->{meta_change}, 'perm change: meta_change populated');
    like($c->{meta_change}, qr/mode/, 'perm change: meta mentions mode');
    ok(defined $c->{revision}, 'perm change: per-change revision populated for RCS checkin');
    like($c->{revision}, qr/^[0-9.]+$/, 'perm change: revision format matches RCS revision');
}

########################################################################
# No Changes After Metadata Already Updated
########################################################################
{
    my $runner = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $report = $runner->run;
    ok(!$report->has_changes, 'after perm update: second run is clean');
}

########################################################################
# Removed File
########################################################################
{
    unlink $file1 or die "Cannot remove test file: $!";

    my $runner = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $report = $runner->run;

    ok($report->has_changes, 'removed: detected');
    my $c = $report->changes->[0];
    ok($c->{is_removed}, 'removed: is_removed flag set');
    is($c->{path}, $file1, 'removed: correct path');
}

########################################################################
# DIRECTORY Tracking
########################################################################
{
    my $dir2     = tempdir(CLEANUP => 1, DIR => $tracked_dir);
    my $output2  = tempdir(CLEANUP => 1);
    my $dirfile1 = "$dir2/a.conf";
    my $dirfile2 = "$dir2/b.conf";

    open(my $fh, '>', $dirfile1) or die $!;
    print $fh "a=1\n"; close($fh);
    open($fh, '>', $dirfile2) or die $!;
    print $fh "b=2\n"; close($fh);

    my ($cfh, $cpath) = tempfile(SUFFIX => '.ini', UNLINK => 1);
    print $cfh "[global]\nvcs = rcs\noutput_dir = $output2\n\n[track]\nDIRECTORY $dir2\n";
    close($cfh);

    my $runner = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    my $report = $runner->run;

    ok($report->has_changes,           'DIRECTORY: changes detected');
    is($report->files_tracked, 2,      'DIRECTORY: two files tracked');
    is(scalar @{$report->changes}, 2,  'DIRECTORY: two change entries');

    my @paths = map { $_->{path} } @{ $report->changes };
    is_deeply(\@paths, [sort @paths], 'DIRECTORY: change entries are emitted in deterministic sorted order');
}

########################################################################
# Track Recipients Are Propagated Into Report Changes
########################################################################
{
    my $output4 = tempdir(CLEANUP => 1);
    my $file4   = "$tracked_dir/notify-test.conf";

    open(my $fh, '>', $file4) or die $!;
    print $fh "x=1\n";
    close($fh);

    my ($cfh, $cpath) = tempfile(SUFFIX => '.ini', UNLINK => 1);
    print $cfh "[global]\nvcs = rcs\noutput_dir = $output4\n\n[track]\n$file4 : default\@example.com\n";
    close($cfh);

    my $runner = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    my $report = $runner->run;

    ok($report->has_changes, 'RECIPIENTS: initial change detected');
    is_deeply($report->changes->[0]{recipients}, ['default@example.com'],
        'RECIPIENTS: track recipients propagated to report change');
}

########################################################################
# BINARY File Handling
########################################################################
{
    my $dir3    = tempdir(CLEANUP => 1, DIR => $tracked_dir);
    my $output3 = tempdir(CLEANUP => 1);
    my $textf   = "$dir3/plain.txt";
    my $binf    = "$dir3/archive.blob";

    open(my $fh, '>', $textf) or die $!;
    print $fh "hello\n";
    close($fh);

    open($fh, '>:raw', $binf) or die $!;
    print $fh "\x00\x01\x02\x03BINARY";
    close($fh);

    my ($cfh, $cpath) = tempfile(SUFFIX => '.ini', UNLINK => 1);
    print $cfh "[global]\nvcs = rcs\noutput_dir = $output3\n\n[track]\nDIRECTORY $dir3\n";
    close($cfh);

    my $runner = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    my $report = $runner->run;

    ok($report->has_changes, 'BINARY: text file still tracked');
    is(scalar @{ $report->changes }, 1, 'BINARY: only text file recorded as change');
    is($report->changes->[0]{path}, $textf, 'BINARY: recorded change is text file path');
    ok(grep { /Skipping binary file: \Q$binf\E/ } @{ $report->warnings },
        'BINARY: binary file is skipped with warning');

    my $runner2 = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    my $report2 = $runner2->run;
    ok(!$report2->has_changes, 'BINARY: second run has no content changes');
    ok(!grep { /Skipping binary file: \Q$binf\E/ } @{ $report2->warnings },
        'BINARY: unchanged binary file is not warned repeatedly');
}

########################################################################
# File_Meta Populated By Runner
########################################################################
{
    my $output5 = tempdir(CLEANUP => 1);
    my $file5   = "$tracked_dir/meta-test.conf";

    open(my $fh, '>', $file5) or die $!;
    print $fh "x=1\n";
    close($fh);
    chmod(0644, $file5);

    my ($cfh, $cpath) = tempfile(SUFFIX => '.ini', UNLINK => 1);
    print $cfh "[global]\nvcs = rcs\noutput_dir = $output5\n\n[track]\n$file5\n";
    close($cfh);

    # First run: register baseline
    my $runner = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    $runner->run;

    # Modify file so second run detects a change. The new content must differ
    # in byte size from the baseline: the runner's mtime+size fast-path skip
    # (Metadata::can_skip_content_diff) would otherwise suppress detection when
    # both runs fall within the same integer second and the size is unchanged.
    open($fh, '>', $file5) or die $!;
    print $fh "x=value2\n";
    close($fh);

    my $runner2 = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    my $report2 = $runner2->run;

    ok($report2->has_changes, 'file_meta test: change detected on second run');
    my $c = $report2->changes->[0];
    ok(defined $c->{file_meta},           'file_meta: key present on change record');
    ok(defined $c->{file_meta}{mode},     'file_meta.mode: populated by runner');
    ok(defined $c->{file_meta}{mtime},    'file_meta.mtime: populated by runner');
}

########################################################################
# Revert_Path Restores Historical Metadata (RCS)
########################################################################
{
    my $output_rev  = tempdir(CLEANUP => 1);
    my $tracked_rev = tempdir(CLEANUP => 1);
    my $test_f      = "$tracked_rev/rev_perm.conf";
    open(my $tfh, '>', $test_f) or die $!;
    print {$tfh} "perm test\n";
    close($tfh);
    chmod(0640, $test_f);

    my ($cfh, $cpath) = tempfile(SUFFIX => '.ini', UNLINK => 1);
    print {$cfh} "[global]\nvcs = rcs\noutput_dir = $output_rev\n\n[track]\n$test_f\n";
    close($cfh);

    my $runner1 = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    my $rep1 = $runner1->run;
    my $rev1 = $rep1->changes->[0]{revision};
    ok(defined $rev1, 'RCS revert test: initial revision captured');

    # Change permission 0640 -> 0600 and commit
    chmod(0600, $test_f);
    my $runner2 = ChangeTrack::Runner->new(config => $cpath, quiet => 1);
    my $rep2 = $runner2->run;
    my $rev2 = $rep2->changes->[0]{revision};
    is((stat($test_f))[2] & 07777, 0600, 'RCS revert test: mode changed to 0600');

    # Revert to rev1
    $runner2->revert_path($test_f, $rev1);
    is((stat($test_f))[2] & 07777, 0640, 'RCS revert_path: historical 0640 mode restored');
}

done_testing();
