# vim: ts=4 sw=4 et sm ai smd sc bg=dark
# perltidy -i=4 -vt=1 -vtc=0 -lp -cti=1 -cab=1 -nbbc -csc -b
#######################################################################
# SPDX-License-Identifier: GPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Christopher Cashell <topher+github@zyp.org>
#######################################################################
# 25-config-drop-in-dirs.t - Tests for conf.d/, track.d/, notifier.d/
#   drop-in directory discovery, sorted-order processing, and per-dir
#   section restrictions.
#

use v5.20;
use warnings;
use utf8;
use Test::More;
use FindBin qw($RealBin);
use File::Spec;
use File::Temp qw(tempdir);
use lib File::Spec->catdir($RealBin, '..', 'lib');

use_ok('ChangeTrack::Config');

sub write_file {
    my ($dir, $name, $content) = @_;
    my $path = "$dir/$name";
    open(my $fh, '>', $path) or die "Cannot write $path: $!";
    print {$fh} $content;
    close($fh);
    return $path;
}

sub base_dir {
    my $dir = tempdir(CLEANUP => 1);
    write_file($dir, 'main.conf',
        "[global]\nvcs = git\noutput_dir = /tmp\n\n[track]\n/etc/hosts\n");
    return $dir;
}

########################################################################
# Non-Existent Drop-in Dirs Silently Skipped
########################################################################
{
    my $dir = base_dir();
    my $cfg = eval { ChangeTrack::Config->load("$dir/main.conf") };
    ok(defined $cfg, 'Config loads fine when no drop-in dirs exist');
}

########################################################################
# notifier.d/ Processed and Adds Notifier Instances
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/notifier.d" or die $!;
    write_file("$dir/notifier.d", 'email.conf',
        "[notifier:email:default]\nenabled = true\nto = admin\@example.com\n");

    my $cfg   = ChangeTrack::Config->load("$dir/main.conf");
    my $insts = $cfg->notifiers->{email};
    is(scalar @$insts, 1, 'notifier.d/email.conf contributes one instance');
    is($insts->[0]{to}[0], 'admin@example.com', 'to field from notifier.d drop-in');
}

########################################################################
# track.d/ Processed and Adds Tracks
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/track.d" or die $!;
    write_file("$dir/track.d", 'app.conf', "[track]\n/var/log/app.log\n");

    my $cfg   = ChangeTrack::Config->load("$dir/main.conf");
    my @paths = map { $_->{path} } @{ $cfg->tracks };
    ok(grep { $_ eq '/var/log/app.log' } @paths, 'track.d/app.conf adds track entry');
}

########################################################################
# conf.d/ Processed and Extends Global Array Keys
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/conf.d" or die $!;
    write_file("$dir/conf.d", 'extra.conf', "[global]\npush_remote = origin\n");

    my $cfg = ChangeTrack::Config->load("$dir/main.conf");
    my $pr  = $cfg->global('push_remote') // [];
    ok(grep { $_ eq 'origin' } @$pr, 'conf.d/extra.conf extends global push_remote list');
}

########################################################################
# conf.d/ Overrides Scalar Global Keys from Base Config
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/conf.d" or die $!;
    write_file("$dir/conf.d", 'local.conf',
        "[global]\nvcs = rcs\noutput_dir = /var/lib/changetrack-ng\ninterval = 60\n");

    my $cfg = ChangeTrack::Config->load("$dir/main.conf");
    is($cfg->global('vcs'),        'rcs',                      'conf.d/local.conf overrides vcs');
    is($cfg->global('output_dir'), '/var/lib/changetrack-ng',  'conf.d/local.conf overrides output_dir');
    is($cfg->global('interval'),   60,                         'conf.d/local.conf overrides interval');
}

########################################################################
# Scalar Global Key Conflict Across Two conf.d Files Is Fatal
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/conf.d" or die $!;
    write_file("$dir/conf.d", '10-first.conf',  "[global]\nvcs = rcs\n");
    write_file("$dir/conf.d", '20-second.conf', "[global]\nvcs = fossil\n");

    my $ok = eval { ChangeTrack::Config->load("$dir/main.conf"); 1 };
    ok(!$ok, 'Scalar global key set in two conf.d drop-in files is fatal');
    like($@, qr/vcs.*already set|already set.*vcs/i,
        'Error message names conflicting key');
}

########################################################################
# Shipped changetrack-ng.conf with conf.d/ Override
########################################################################
{
    my $dir = tempdir(CLEANUP => 1);
    my $shipped_conf = File::Spec->catfile($RealBin, '..', 'etc', 'changetrack-ng.conf');
    ok(-f $shipped_conf, 'Shipped etc/changetrack-ng.conf exists');

    my $temp_conf = "$dir/changetrack-ng.conf";
    open(my $in, '<', $shipped_conf) or die "Cannot read $shipped_conf: $!";
    open(my $out, '>', $temp_conf)   or die "Cannot write $temp_conf: $!";
    while (my $line = <$in>) {
        print {$out} $line;
    }
    close($in);
    close($out);

    mkdir "$dir/conf.d" or die $!;
    write_file("$dir/conf.d", 'override.conf', "[global]\ninterval = 30\n");

    my $cfg = ChangeTrack::Config->load($temp_conf);
    is($cfg->global('interval'), '30',
        'conf.d/override.conf overrides interval from shipped config');
}

########################################################################
# Files Processed in Sorted Order (track.d/)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/track.d" or die $!;
    write_file("$dir/track.d", 'b-second.conf', "[track]\n/etc/second\n");
    write_file("$dir/track.d", 'a-first.conf',  "[track]\n/etc/first\n");

    my $cfg   = ChangeTrack::Config->load("$dir/main.conf");
    my @paths = map { $_->{path} } @{ $cfg->tracks };
    my ($ia)  = grep { $paths[$_] eq '/etc/first'  } 0 .. $#paths;
    my ($ib)  = grep { $paths[$_] eq '/etc/second' } 0 .. $#paths;
    ok(defined($ia) && defined($ib) && $ia < $ib,
        'a-first.conf processed before b-second.conf (sorted order)');
}

########################################################################
# Only *.conf Files Picked Up (not *.ini, *.bak, no-ext)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/notifier.d" or die $!;
    write_file("$dir/notifier.d", 'valid.conf',
        "[notifier:file:default]\nenabled = true\npath = /tmp/ct.log\n");
    write_file("$dir/notifier.d", 'ignored.ini',
        "[notifier:file:extra]\nenabled = true\npath = /tmp/ct2.log\n");

    my $cfg   = ChangeTrack::Config->load("$dir/main.conf");
    my $insts = $cfg->notifiers->{file};
    is(scalar @$insts, 1, 'Only .conf files from notifier.d are processed');
}

########################################################################
# notifier.d/ May Not Contain [global] Section (fatal)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/notifier.d" or die $!;
    write_file("$dir/notifier.d", 'bad.conf', "[global]\nvcs = git\n");

    my $ok = eval { ChangeTrack::Config->load("$dir/main.conf"); 1 };
    ok(!$ok, 'notifier.d/ file with [global] section is a fatal parse error');
    like($@, qr/not allowed/i, 'Error message mentions restriction');
}

########################################################################
# track.d/ May Not Contain [notifier:*] Section (fatal)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/track.d" or die $!;
    write_file("$dir/track.d", 'bad.conf',
        "[notifier:email]\nenabled = true\nto = x\@example.com\n");

    my $ok = eval { ChangeTrack::Config->load("$dir/main.conf"); 1 };
    ok(!$ok, 'track.d/ file with [notifier:*] section is a fatal parse error');
    like($@, qr/not allowed/i, 'Error message mentions restriction');
}

########################################################################
# conf.d/ May Not Contain [track] Section (fatal)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/conf.d" or die $!;
    write_file("$dir/conf.d", 'bad.conf', "[track]\n/etc/passwd\n");

    my $ok = eval { ChangeTrack::Config->load("$dir/main.conf"); 1 };
    ok(!$ok, 'conf.d/ file with [track] section is a fatal parse error');
    like($@, qr/not allowed/i, 'Error message mentions restriction');
}

########################################################################
# track.d/ Supports Both [track] and [ignore] Sections
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/track.d" or die $!;
    write_file("$dir/track.d", 'combo.conf',
        "[track]\n/var/log/app.log\n\n[ignore]\n*.tmp\n*.log.bak\n");

    my $cfg   = ChangeTrack::Config->load("$dir/main.conf");
    my @paths = map { $_->{path} } @{ $cfg->tracks };
    ok(grep { $_ eq '/var/log/app.log' } @paths, 'track.d/ combo file adds track entry');
    is_deeply($cfg->ignore, ['*.tmp', '*.log.bak'], 'track.d/ combo file adds ignore patterns');
}

########################################################################
# ignore.d/ Adds [ignore] Patterns
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/ignore.d" or die $!;
    write_file("$dir/ignore.d", 'filters.conf', "[ignore]\n*.pid\n*.sock\n");

    my $cfg = ChangeTrack::Config->load("$dir/main.conf");
    is_deeply($cfg->ignore, ['*.pid', '*.sock'], 'ignore.d/filters.conf populates ignore list');
}

########################################################################
# ignore.d/ May Not Contain [track] Section (fatal)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/ignore.d" or die $!;
    write_file("$dir/ignore.d", 'bad.conf', "[track]\n/etc/shadow\n");

    my $ok = eval { ChangeTrack::Config->load("$dir/main.conf"); 1 };
    ok(!$ok, 'ignore.d/ file with [track] section is a fatal parse error');
    like($@, qr/\[track\] section is not allowed in a 'ignore'-restricted file/,
        'Error message mentions ignore restriction');
}

########################################################################
# ignore.d/ May Not Contain [global] Section (fatal)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/ignore.d" or die $!;
    write_file("$dir/ignore.d", 'bad.conf', "[global]\nvcs = git\n");

    my $ok = eval { ChangeTrack::Config->load("$dir/main.conf"); 1 };
    ok(!$ok, 'ignore.d/ file with [global] section is a fatal parse error');
    like($@, qr/\[global\] section is not allowed in a 'ignore'-restricted file/,
        'Error message mentions ignore restriction');
}

########################################################################
# conf.d/ May Not Contain [ignore] Section (fatal)
########################################################################
{
    my $dir = base_dir();
    mkdir "$dir/conf.d" or die $!;
    write_file("$dir/conf.d", 'bad_ignore.conf', "[ignore]\n*.swp\n");

    my $ok = eval { ChangeTrack::Config->load("$dir/main.conf"); 1 };
    ok(!$ok, 'conf.d/ file with [ignore] section is a fatal parse error');
    like($@, qr/\[ignore\] section is not allowed in a 'global'-restricted file/,
        'Error message mentions global restriction');
}

done_testing();
