# vim: ts=4 sw=4 et sm ai smd sc bg=dark
# perltidy -i=4 -vt=1 -vtc=0 -lp -cti=1 -cab=1 -nbbc -csc -b
#######################################################################
# SPDX-License-Identifier: GPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Christopher Cashell <topher+github@zyp.org>
#######################################################################
# 41-revert-symlink-safety.t - Tests for race-free parent directory
#   pinning, untrusted symlink refusal, and leaf symlink safety in
#   restore_mirror_path, validate_restore_path, and Runner revert.
#

use v5.20;
use warnings;
use utf8;
use Test::More;
use Cwd qw(getcwd);
use FindBin qw($RealBin);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use POSIX ();
use lib File::Spec->catdir($RealBin, '..', 'lib');

use_ok('ChangeTrack::Util', qw(sync_mirror_path restore_mirror_path validate_restore_path));
use_ok('ChangeTrack::Runner');

sub write_file {
    my ($path, $data) = @_;
    open(my $fh, '>:raw', $path) or die "open $path: $!";
    print {$fh} $data;
    close($fh) or die "close $path: $!";
}

sub slurp {
    my ($path) = @_;
    open(my $fh, '<:raw', $path) or die "open $path: $!";
    local $/;
    my $data = <$fh>;
    close($fh);
    return $data;
}

sub has_cmd {
    my ($cmd) = @_;
    for my $dir (split /:/, ($ENV{PATH} // '')) {
        return 1 if length($dir) && -x "$dir/$cmd";
    }
    return 0;
}

my $tmp = tempdir(CLEANUP => 1);
my $cwd_before = getcwd();

my $mirror = "$tmp/source.mirror";
write_file($mirror, "restored payload\n");

my $link_src = "$tmp/link.src";
symlink('safe-target', $link_src) or die "symlink: $!";
my $link_mirror = "$tmp/link.mirror";
is(sync_mirror_path($link_src, $link_mirror), 'symlink', 'prepared symlink snapshot mirror');

########################################################################
# Direct Util Checks: Untrusted Parent Symlinks & Traversal
########################################################################
{
    my $victim = "$tmp/victim";
    mkdir $victim or die "mkdir $victim: $!";
    my $victim_existing = "$victim/existing.txt";
    write_file($victim_existing, "original victim\n");

    my $link_parent = "$tmp/link_parent";
    symlink($victim, $link_parent) or die "symlink: $!";

    # 1. Refuse regular file restore through untrusted parent symlink
    my $ok = eval { restore_mirror_path($mirror, "$link_parent/existing.txt"); 1 };
    ok(!$ok, 'restore_mirror_path refuses regular file restore through untrusted parent symlink');
    like($@, qr/unsafe parent symlink/i, 'error mentions unsafe parent symlink');
    is(slurp($victim_existing), "original victim\n", 'pre-existing victim file untouched');

    my $ok_new = eval { restore_mirror_path($mirror, "$link_parent/injected.txt"); 1 };
    ok(!$ok_new, 'restore_mirror_path refuses creating new file through untrusted parent symlink');
    ok(!-e "$victim/injected.txt", 'no file created in victim directory');

    # 2. Refuse symlink snapshot restore through untrusted parent symlink
    my $ok_sym = eval { restore_mirror_path($link_mirror, "$link_parent/bad.link"); 1 };
    ok(!$ok_sym, 'restore_mirror_path refuses symlink snapshot restore through untrusted parent symlink');
    like($@, qr/unsafe parent symlink/i, 'symlink restore error mentions unsafe parent symlink');
    ok(!-e "$victim/bad.link" && !-l "$victim/bad.link", 'no symlink created in victim directory');

    # 3. Refuse nested missing subdir beneath untrusted parent symlink
    my $ok_sub = eval { restore_mirror_path($mirror, "$link_parent/sub/deep.txt"); 1 };
    ok(!$ok_sub, 'restore_mirror_path refuses nested missing subdir under untrusted parent symlink');
    ok(!-e "$victim/sub", 'missing subdir was not created inside victim directory');

    # 4. Refuse dangling parent symlink
    my $dangling_target = "$tmp/nonexistent_target";
    my $dangling_link   = "$tmp/dangling_parent";
    symlink($dangling_target, $dangling_link) or die "symlink: $!";
    my $ok_dang = eval { restore_mirror_path($mirror, "$dangling_link/out.txt"); 1 };
    ok(!$ok_dang, 'restore_mirror_path refuses dangling parent symlink');
    like($@, qr/unsafe parent symlink/i, 'dangling symlink error mentions unsafe parent symlink');
    ok(!-e $dangling_target, 'dangling symlink target directory was not created');

    # 5. Reject '..' traversal and trailing slash
    for my $bad ("$tmp/../evil.txt", "$tmp/victim/..", "$tmp/victim/") {
        ok(!eval { restore_mirror_path($mirror, $bad); 1 },
            "restore_mirror_path rejects '$bad'");
        ok(!eval { validate_restore_path($bad); 1 },
            "validate_restore_path rejects '$bad'");
    }

    # 6. validate_restore_path passes on normal/missing dirs and rejects untrusted symlinks
    ok(validate_restore_path("$victim/ok.txt"), 'validate_restore_path passes on normal directory');
    ok(validate_restore_path("$tmp/future/missing/ok.txt"),
        'validate_restore_path passes when missing parent has no symlinks');
    ok(!eval { validate_restore_path("$link_parent/ok.txt"); 1 },
        'validate_restore_path rejects untrusted parent symlink');
    like($@, qr/unsafe parent symlink/i, 'validate_restore_path error mentions unsafe parent symlink');

    # 9. Parent process CWD is preserved across both passing and failing calls
    my $normal_dir = "$tmp/normal_dir";
    mkdir $normal_dir or die "mkdir: $!";
    is(restore_mirror_path($mirror, "$normal_dir/ok.txt"), 'file', 'restore to normal dir succeeds');
    is(getcwd(), $cwd_before, 'parent CWD unchanged after successful restore_mirror_path');

    eval { restore_mirror_path($mirror, "$link_parent/fail.txt"); 1 };
    is(getcwd(), $cwd_before, 'parent CWD unchanged after failed restore_mirror_path');

    validate_restore_path("$normal_dir/ok.txt");
    is(getcwd(), $cwd_before, 'parent CWD unchanged after successful validate_restore_path');

    eval { validate_restore_path("$link_parent/fail.txt"); 1 };
    is(getcwd(), $cwd_before, 'parent CWD unchanged after failed validate_restore_path');

    # 10. Search-only (0111) parent directory traversal (e.g. 0711 /tmp/user for non-root)
    my $search_only = "$tmp/search_only";
    my $search_sub  = "$search_only/sub";
    mkdir $search_only or die "mkdir: $!";
    mkdir $search_sub  or die "mkdir: $!";
    symlink($victim, "$search_sub/link") or die "symlink: $!";
    chmod 0111, $search_only or die "chmod: $!";

    my $so_ok = eval {
        ok(validate_restore_path("$search_sub/ok.txt"),
            'validate_restore_path traverses search-only (0111) parent dir');
        is(restore_mirror_path($mirror, "$search_sub/ok.txt"), 'file',
            'restore_mirror_path traverses search-only (0111) parent dir');
        is(slurp("$search_sub/ok.txt"), "restored payload\n",
            'file restored beneath search-only (0111) parent dir');
        ok(!eval { restore_mirror_path($mirror, "$search_sub/link/bad.txt"); 1 },
            'untrusted symlink beneath search-only (0111) parent dir is still refused');
        like($@, qr/unsafe parent symlink/i,
            'error beneath search-only dir mentions unsafe parent symlink');
        1;
    };
    my $so_err = $@;
    chmod 0700, $search_only; # restore so File::Temp cleanup succeeds
    die $so_err unless $so_ok;
}

########################################################################
# End-to-End PoC & Leaf Symlink Replacement (Git and RCS)
########################################################################
sub run_e2e_poc {
    my ($vcs) = @_;
    my $case_dir = tempdir(CLEANUP => 1);
    my $outdir   = "$case_dir/store";
    my $app_dir  = "$case_dir/app.d";
    my $old_dir  = "$case_dir/old.d";
    my $vic_dir  = "$case_dir/victim.d";
    mkdir $app_dir or die "mkdir: $!";
    mkdir $vic_dir or die "mkdir: $!";

    my $tracked = "$app_dir/env.sh";
    write_file($tracked, "echo tracked\n");
    chmod 0644, $tracked or die "chmod: $!";

    my $secret = "$vic_dir/secret.txt";
    write_file($secret, "do not touch\n");
    chmod 0600, $secret or die "chmod: $!";

    my ($cfh, $cfg_path) = tempfile(SUFFIX => '.ini', UNLINK => 1);
    print {$cfh} "[global]\nvcs = $vcs\noutput_dir = $outdir\n\n[track]\nDIRECTORY $app_dir\n";
    close($cfh);

    my $r1 = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    my $rep1 = $r1->run;
    my $rev1 = $rep1->{revision} // $rep1->changes->[0]{revision};
    ok(defined $rev1 && length $rev1, "$vcs PoC: initial revision recorded");

    # Swap tracked directory for symlink to victim directory
    rename($app_dir, $old_dir) or die "rename: $!";
    symlink($vic_dir, $app_dir) or die "symlink: $!";

    my $r2 = ChangeTrack::Runner->new(config => $cfg_path, quiet => 1);
    ok(!eval { $r2->validate_revert($tracked, $rev1); 1 },
        "$vcs PoC: validate_revert refuses swapped parent symlink before prompt");
    like($@, qr/unsafe parent symlink/i, "$vcs PoC: validate_revert error mentions unsafe parent symlink");

    ok(!eval { $r2->revert_path($tracked, $rev1); 1 },
        "$vcs PoC: revert_path refuses swapped parent symlink");
    like($@, qr/unsafe parent symlink/i, "$vcs PoC: revert_path error mentions unsafe parent symlink");
    ok(!-e "$vic_dir/env.sh", "$vcs PoC: victim directory has no env.sh written");

    # Restore real directory and test leaf symlink replacement
    unlink($app_dir) or die "unlink symlink: $!";
    rename($old_dir, $app_dir) or die "rename back: $!";
    unlink($tracked) or die "unlink tracked: $!";
    symlink($secret, $tracked) or die "symlink leaf: $!";

    ok(eval { $r2->revert_path($tracked, $rev1); 1 },
        "$vcs leaf symlink: revert_path succeeds ($@)");
    ok(-f $tracked && !-l $tracked, "$vcs leaf symlink: replaced with regular file");
    is(slurp($tracked), "echo tracked\n", "$vcs leaf symlink: restored original content");
    is(slurp($secret), "do not touch\n", "$vcs leaf symlink: victim file content untouched");
    is((stat($secret))[2] & 07777, 0600, "$vcs leaf symlink: victim file mode preserved");
}

SKIP: {
    skip 'git binary not available', 11 unless has_cmd('git');
    run_e2e_poc('git');
}

SKIP: {
    skip 'RCS ci/co binaries not available', 11 unless has_cmd('ci') && has_cmd('co');
    run_e2e_poc('rcs');
}

########################################################################
# Root-Only Symlink Trust Policy Tests
########################################################################
SKIP: {
    skip 'requires root privileges (euid 0)', 5 unless $> == 0;

    my $rtmp = tempdir(CLEANUP => 1);
    chmod 0755, $rtmp or die "chmod: $!";
    chown 0, 0, $rtmp or die "chown: $!";

    my $target_dir = "$rtmp/target";
    mkdir $target_dir, 0755 or die "mkdir: $!";
    chown 0, 0, $target_dir or die "chown: $!";

    # 1. Root-owned symlink inside root:root 0755 dir succeeds
    my $trusted_link = "$rtmp/trusted_link";
    symlink($target_dir, $trusted_link) or die "symlink: $!";
    chown 0, 0, $trusted_link; # best effort; already created by root
    is(restore_mirror_path($mirror, "$trusted_link/ok.txt"), 'file',
        'root: root-owned symlink in root:root 0755 dir is allowed');

    # 2. Symlink inside non-root-owned dir (65534:65534) is refused
    my $user_dir = "$rtmp/user_dir";
    mkdir $user_dir, 0755 or die "mkdir: $!";
    chown 65534, 65534, $user_dir or die "chown: $!";
    my $user_dir_link = "$user_dir/link";
    symlink($target_dir, $user_dir_link) or die "symlink: $!";
    ok(!eval { restore_mirror_path($mirror, "$user_dir_link/bad1.txt"); 1 },
        'root: symlink inside non-root-owned dir is refused');

    # 3. Symlink inside root:root 0775 (group-writable, non-sticky) dir is refused
    my $gw_dir = "$rtmp/gw_dir";
    mkdir $gw_dir, 0775 or die "mkdir: $!";
    chmod 0775, $gw_dir or die "chmod: $!";
    chown 0, 0, $gw_dir or die "chown: $!";
    my $gw_link = "$gw_dir/link";
    symlink($target_dir, $gw_link) or die "symlink: $!";
    ok(!eval { restore_mirror_path($mirror, "$gw_link/bad2.txt"); 1 },
        'root: symlink inside root:root 0775 non-sticky dir is refused');

    # 4. Non-root-owned symlink inside root:root 1777 sticky dir is refused
    my $sticky_dir = "$rtmp/sticky_dir";
    mkdir $sticky_dir, 01777 or die "mkdir: $!";
    chmod 01777, $sticky_dir or die "chmod: $!";
    chown 0, 0, $sticky_dir or die "chown: $!";
    my $sticky_link = "$sticky_dir/nonroot_link";
    my $pid = fork();
    die "fork failed: $!" unless defined $pid;
    if ($pid == 0) {
        POSIX::setgid(65534);
        POSIX::setuid(65534);
        my $ok = symlink($target_dir, $sticky_link);
        POSIX::_exit($ok ? 0 : 1);
    }
    waitpid($pid, 0);
    is($?, 0, 'root: created non-root symlink in 1777 sticky dir');
    ok(!eval { restore_mirror_path($mirror, "$sticky_link/bad3.txt"); 1 },
        'root: non-root-owned symlink in root:root 1777 sticky dir is refused');
}

done_testing();
