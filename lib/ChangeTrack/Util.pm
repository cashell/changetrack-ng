# vim: ts=4 sw=4 et sm ai smd sc bg=dark
# perltidy -i=4 -vt=1 -vtc=0 -lp -cti=1 -cab=1 -nbbc -csc -b
#######################################################################
# SPDX-License-Identifier: GPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Christopher Cashell <topher+github@zyp.org>
#######################################################################
# ChangeTrack::Util - Shared utility functions: hostname, fqdn, run_cmd
#   (IPC::Open3), sync/restore mirror paths, set_debug flag.
#

package ChangeTrack::Util;

use v5.20;
use warnings;
use utf8;
=head1 NAME

ChangeTrack::Util - shared utility functions for changetrack-ng

=head1 SYNOPSIS

    use ChangeTrack::Util qw(hostname fqdn run_cmd sync_mirror_path restore_mirror_path validate_restore_path set_debug);

    my $h   = hostname();
    my $fqn = fqdn();
    my $res = run_cmd(cmd => ['git', 'status', '--short']);
    die $res->{stderr} if !$res->{success};

=head1 DESCRIPTION

Provides shared utility functions used across all changetrack-ng modules.
All external command execution goes through C<run_cmd()>, which uses
C<IPC::Open3> with list-form arguments to guarantee no shell interpolation.

=head1 FUNCTIONS

=over 4

=item hostname()

Return the short (non-qualified) system hostname, falling back to
C<'localhost'> if unavailable.  Result is cached after the first call.

=item fqdn()

Return the fully-qualified domain name of the local host.  Tries
C<Sys::Hostname> first, then a reverse DNS lookup, then C<Net::Domain>,
falling back to the short hostname.  Result is cached.

=item run_cmd(cmd => \@cmd [, input => $str] [, desc => $str] [, timeout => $secs])

Execute I<@cmd> safely using C<IPC::Open3> with concurrent
C<IO::Select>-based reading of stdout and stderr.  Arguments:

=over 4

=item C<cmd> (required) -- arrayref of command and arguments; never shell-interpolated.

=item C<input> (optional) -- string to send to the command's stdin.

=item C<desc> (optional) -- human-readable label used in debug/error messages.

=item C<timeout> (optional) -- wall-clock seconds.  Acts as a watchdog: if it
expires the child is killed (C<TERM> then C<KILL>) and the result is flagged
C<timed_out>.  Applies across stdin transmission and handle closure as well as
stdout/stderr capture.  Defaults to C<$ChangeTrack::Util::DEFAULT_TIMEOUT> (120s) so a
hung command cannot hang a scheduled run; pass C<0> to disable the cap.
stdout/stderr are always drained until EOF so a slow-but-progressing command
is never truncated.

=back

Returns a hashref with keys: C<success> (bool), C<stdout> (string),
C<stderr> (string), C<exit_code> (integer; signal termination is reported as
C<128 + signal>), C<timed_out> (bool).

When C<$ChangeTrack::Util::DEBUG> is set, emits C<[DEBUG] exec:> lines
to STDERR for every command invoked.

=item sync_mirror_path($src, $dst)

Copy I<$src> into the mirror path I<$dst>.  For regular files this is a
plain file copy.  For symlinks this writes a deterministic text snapshot
record containing the link target (identified by the
C<__CHANGETRACK_NG_SYMLINK_TARGET__=> prefix).

=item validate_restore_path($dst)

Verify that restoring to I<$dst> does not traverse C<..> or any untrusted
parent-directory symlink.  Traversal runs in a forked child using
C<O_RDONLY | O_DIRECTORY | O_NOFOLLOW> and C<fchdir(2)>, so the caller's
working directory is never modified.  Symlink parent components are allowed
only when owned by root inside a root-owned directory that is either
non-group/world-writable or has the sticky bit set.  Missing parent
directories below a valid prefix pass validation.  Returns 1 on success;
croaks on unsafe paths.

=item restore_mirror_path($mirror, $dst [, \%opts])

Restore I<$dst> from the mirror file I<$mirror>.  Parent directories are
pinned step-by-step in a forked child with C<O_DIRECTORY | O_NOFOLLOW> and
C<fchdir(2)>, refusing untrusted parent symlinks and C<..> components, and
creating missing parent directories safely in place.  If I<$mirror> is a
symlink snapshot record, creates a temporary symlink in the pinned parent
directory and atomically renames it onto I<$dst>.  Otherwise copies raw bytes
from a pre-opened handle for I<$mirror> directly into a newly created
C<O_CREAT | O_EXCL | O_NOFOLLOW> temporary file handle, applies ownership
(C<fchown>) before mode (C<fchmod>) on that handle, and atomically renames
it onto I<$dst>.  Optional I<%$opts> keys:

=over 4

=item C<metadata> -- hashref with historical/target C<mode>, C<uid>, C<gid>,
C<is_symlink>, C<type> (or C<undef> to fall back to existing regular-file
metadata or C<default_mode>).

=item C<default_mode> -- fallback mode when C<metadata> is present for a
non-regular entry or missing (default C<0644> when C<metadata> key exists).

=back

Returns C<'symlink'> or C<'file'>.

=item set_debug($bool)

Enable (1) or disable (0) debug-level command tracing.  Sets the module
global C<$ChangeTrack::Util::DEBUG> flag read by C<run_cmd()>.

=item redact_secrets($string)

Return a copy of I<$string> with credentials masked for safe logging:
URI userinfo (C<scheme://user:pass@host> becomes C<scheme://***@host>) and
token-like C<key=value> parameters (C<token>, C<secret>, C<password>, etc.).
Host and path are preserved so diagnostics remain useful.

=item redact_url($url)

Return I<$url> reduced to C<scheme://host/...> (userinfo, path, and query
removed).  Use for URLs where the credential lives in the path or query, such
as Slack/Teams/Discord webhook endpoints.

=item set_default_timeout($seconds)

Set the default wall-clock timeout applied to C<run_cmd> when no explicit
C<timeout> argument is given (module global C<$DEFAULT_TIMEOUT>).  A value of
0 disables the cap.  Wired to the C<command_timeout> global config key.

=back

=cut

use Carp qw(croak carp);
use Errno qw(ENOENT EEXIST EINTR EACCES);
use Fcntl qw(O_RDONLY O_WRONLY O_CREAT O_EXCL);
use File::Copy qw(copy);
use POSIX ();

our $VERSION = do { require ChangeTrack::Version; $ChangeTrack::Version::VERSION };
our @ISA     = qw(Exporter);
our @EXPORT_OK = qw(hostname fqdn run_cmd sync_mirror_path restore_mirror_path validate_restore_path set_debug redact_secrets redact_url set_default_timeout);

our $DEBUG = 0;

# set_debug -- Enable or disable debug-level command tracing (sets $DEBUG).
sub set_debug { $DEBUG = $_[0] ? 1 : 0 }

# Default wall-clock timeout (seconds) applied to run_cmd when no explicit
# timeout argument is given.  Bounds every external command so a hung or
# runaway tool cannot hang a scheduled (cron/systemd) run.  A value of 0 (or
# undef) disables the cap.  Overridable per-call via the run_cmd timeout arg
# or globally via set_default_timeout (wired to the command_timeout config).
our $DEFAULT_TIMEOUT = 120;

# set_default_timeout -- Set the default run_cmd wall-clock timeout (seconds).
sub set_default_timeout { $DEFAULT_TIMEOUT = $_[0] }

# Prefix written to mirror files that represent tracked symlinks.
my $SYMLINK_SNAPSHOT_PREFIX = '__CHANGETRACK_NG_SYMLINK_TARGET__=';

# hostname -- Return the short hostname; cached after first call.
sub hostname {
    state $h;
    return $h if defined $h;
    eval { require Sys::Hostname; $h = Sys::Hostname::hostname() };
    $h //= 'localhost';
    $h =~ s/\..*$//;    # trim to short name
    return $h;
}

# fqdn -- Return the fully-qualified domain name; cached after first call.
# Resolution order: Sys::Hostname -> DNS canonical lookup -> Net::Domain -> short name.
sub fqdn {
    state $fqdn;
    return $fqdn if defined $fqdn;

    require Sys::Hostname;
    my $h = Sys::Hostname::hostname() // 'localhost';

    # If the hostname already contains a dot, treat it as already fully qualified.
    if ($h =~ /\./) {
        $fqdn = $h;
        return $fqdn;
    }

    # Try a DNS round-trip: forward lookup then reverse to get the canonical name.
    my $packed = gethostbyname($h);
    if ($packed) {
        my $canon = gethostbyaddr($packed, 2);  # AF_INET = 2
        if ($canon && $canon =~ /\./) {
            $fqdn = $canon;
            return $fqdn;
        }
    }

    # Try Net::Domain (core in older Perls, may not be available)
    eval {
        require Net::Domain;
        my $nd = Net::Domain::hostfqdn();
        $fqdn = $nd if $nd && $nd =~ /\./;
    };
    return $fqdn if defined $fqdn;

    # Fall back to short name
    $fqdn = $h;
    return $fqdn;
}

########################################################################
# Secret Redaction
########################################################################

# redact_secrets -- Mask credentials in a string before it reaches a log.
# Masks URI userinfo (scheme://user:pass@host -> scheme://***@host) and
# token-like key=value parameters.  Host and path are preserved so command
# traces and warnings remain diagnostically useful.
sub redact_secrets {
    my ($s) = @_;
    return $s unless defined $s;
    $s =~ s{([a-zA-Z][a-zA-Z0-9+.\-]*://)[^/?#\s@]+(@)}{${1}***${2}}g;
    $s =~ s{(?i)((?:access_token|api[_-]?key|apikey|token|secret|password|sig|key)=)[^&\s]+}{${1}***}g;
    return $s;
}

# redact_url -- Reduce a URL to scheme://host/... for logging.
# Drops userinfo, path, and query, because for some endpoints (e.g. Slack/
# Teams/Discord webhooks) the secret token lives in the path or query string.
sub redact_url {
    my ($u) = @_;
    return '(none)' unless defined $u && length $u;
    if ($u =~ m{^([a-zA-Z][a-zA-Z0-9+.\-]*://)(?:[^/?#\s@]*@)?([^/?#\s]+)}) {
        return "$1$2/...";
    }
    return '(redacted)';
}

########################################################################
# Command Execution
########################################################################

# run_cmd -- Execute an external command safely via IPC::Open3.
#
# Args (named):
#   cmd     => \@cmd_and_args   (required)
#   input   => $stdin_string    (optional; defaults to empty string)
#   desc    => "human label"    (optional; used in debug/error messages)
#   timeout => $seconds         (optional; wall-clock watchdog kills child;
#                                defaults to $DEFAULT_TIMEOUT (120s); 0 disables)
#
# Returns: { success => bool, stdout => str, stderr => str,
#            exit_code => int, timed_out => bool }
#
# Uses IO::Select to drain stdout and stderr concurrently until both reach
# EOF, preventing pipe deadlocks and output truncation on large or slow
# output.  Never uses shell interpolation.
sub run_cmd {
    my (%args) = @_;
    my $cmd     = $args{cmd}   or croak 'run_cmd: cmd required (arrayref)';
    my $input   = $args{input} // '';
    my $desc    = $args{desc}  // join(' ', @$cmd);
    my $timeout = exists $args{timeout} ? $args{timeout} : $DEFAULT_TIMEOUT;

    require IPC::Open3;
    require IO::Select;
    require Symbol;
    require POSIX;

    my $err_fh = Symbol::gensym();
    my ($in_fh, $out_fh);
    my $pid;

    eval { $pid = IPC::Open3::open3($in_fh, $out_fh, $err_fh, @$cmd) };
    if ($@) {
        # The open3 failure text embeds the raw command (including any
        # credentials in argv), so redact it before logging or returning it.
        my $err = redact_secrets("$@");
        if ($DEBUG) {
            my $cmd_str = join(' ', map { redact_secrets($_) } @$cmd);
            warn "[changetrack-ng][][DEBUG] exec failed: $cmd_str -- $err\n";
        }
        return { success => 0, stdout => '', stderr => "exec failed: $err", exit_code => -1, timed_out => 0 };
    }

    if ($DEBUG) {
        my $cmd_str = join(' ', map { redact_secrets($_) } @$cmd);
        warn "[changetrack-ng][][DEBUG] exec: $cmd_str\n";
    }

    my $timed_out  = 0;
    my $child_done = 0;
    my $deadline   = (defined $timeout && $timeout > 0) ? time() + $timeout : undef;

    {
        local $SIG{PIPE} = 'IGNORE';
        # Bound the stdin write by the same deadline as the drain loop; a child
        # that never reads would otherwise block print()/close() past timeout.
        my $stdin_ok = eval {
            local $SIG{ALRM} = sub { die "stdin write timed out\n" };
            alarm(int($timeout) || 1) if defined $deadline;
            if (length $input) {
                print {$in_fh} $input;
            }
            close($in_fh);
            alarm(0);
            1;
        };
        alarm(0);
        $timed_out = 1 unless $stdin_ok;
    }

    # Drain stdout and stderr concurrently until both reach EOF.  An optional
    # wall-clock timeout acts as a watchdog: on expiry the child is killed and
    # the result is flagged timed_out.  Without a timeout, a quiet-but-running
    # command is drained to completion rather than abandoned (no truncation).
    # When an idle interval passes with no data, the child is reaped
    # non-blockingly; if it has exited we stop, which bounds the loop on
    # platforms where select() on pipes does not report EOF (e.g. Windows).
    my $sel = IO::Select->new($out_fh, $err_fh);
    my %buf;

    while (!$timed_out && $sel->count) {
        my $wait = 1;
        if (defined $deadline) {
            my $remaining = $deadline - time();
            if ($remaining <= 0) { $timed_out = 1; last; }
            $wait = $remaining < 1 ? $remaining : 1;
        }

        my @ready = $sel->can_read($wait);
        if (@ready) {
            for my $fh (@ready) {
                my $data;
                my $n = sysread($fh, $data, 8192);
                if (!defined $n || $n == 0) {
                    $sel->remove($fh);
                    next;
                }
                $buf{fileno($fh)} .= $data;
            }
            next;
        }

        # Idle interval: keep waiting for a slow-but-running command, but stop
        # once the child has exited (and grab any final buffered output).
        if (waitpid($pid, POSIX::WNOHANG()) == $pid) {
            $child_done = 1;
            for my $fh ($sel->handles) {
                my $data;
                my $n = sysread($fh, $data, 8192);
                $buf{fileno($fh)} .= $data if defined $n && $n > 0;
            }
            last;
        }
    }

    if ($timed_out) {
        kill 'TERM', $pid;
        select(undef, undef, undef, 0.2);
        kill 'KILL', $pid;
    }

    waitpid($pid, 0) unless $child_done;
    if ($timed_out) {
        local $SIG{PIPE} = 'IGNORE';
        eval {
            require IO::Handle;
            $in_fh->blocking(0);
            close($in_fh);
        };
    }
    my $status = $?;
    # Report signal termination as 128+signal so a killed child is not treated
    # as a clean (exit 0) success.
    my $exit_code = ($status & 127) ? 128 + ($status & 127) : ($status >> 8);

    if ($DEBUG && $exit_code != 0) {
        # Redact before truncating so a credential URL the child may have
        # echoed on failure cannot leak (and is not cut mid-match).
        my $err_out = redact_secrets($buf{fileno($err_fh)} // '');
        $err_out = substr($err_out, 0, 200) . '...' if length($err_out) > 200;
        $err_out =~ s/\n/ /g;
        my $cmd_str = join(' ', map { redact_secrets($_) } @$cmd);
        warn "[changetrack-ng][][DEBUG] exec failed (exit=$exit_code): $cmd_str -- $err_out\n";
    }

    return {
        success   => (!$timed_out && $exit_code == 0),
        stdout    => $buf{fileno($out_fh)} // '',
        stderr    => $buf{fileno($err_fh)} // '',
        exit_code => $exit_code,
        timed_out => $timed_out,
    };
}

########################################################################
# Symlink-Aware Mirror Utilities
########################################################################

# sync_mirror_path -- Copy $src to the mirror path $dst.
# Regular files are copied directly.  Symlinks are written as a text
# snapshot file containing the link target, so the mirror tree stays
# all-regular-files regardless of what is being tracked.
# Returns: 'symlink' or 'file' indicating which branch was taken.
sub sync_mirror_path {
    my ($src, $dst) = @_;
    croak 'sync_mirror_path: src required' unless defined $src;
    croak 'sync_mirror_path: dst required' unless defined $dst;
    return 'file' if ($src eq $dst || $src eq '/.changetrack-metadata') && -f $dst;

    if (-l $src) {
        my $target = readlink($src);
        croak "sync_mirror_path: readlink failed for '$src': $!" unless defined $target;

        unlink($dst) if -e $dst || -l $dst;
        open(my $fh, '>', $dst) or croak "sync_mirror_path: open '$dst' for write failed: $!";
        print $fh $SYMLINK_SNAPSHOT_PREFIX, $target, "\n";
        close($fh) or croak "sync_mirror_path: close '$dst' failed: $!";
        return 'symlink';
    }

    if (-l $dst) {
        unlink($dst) or croak "sync_mirror_path: cannot remove stale symlink '$dst': $!";
    }
    copy($src, $dst) or croak "sync_mirror_path: copy '$src' -> '$dst' failed: $!";
    return 'file';
}

# _split_restore_path -- Validate and split $dst into ($is_abs, \@parents, $basename).
# Rejects empty paths, trailing slashes, and any '..' component.
sub _split_restore_path {
    my ($dst) = @_;
    die "invalid destination path\n" unless defined $dst && length $dst;
    die "destination path must not end with '/': '$dst'\n" if $dst =~ m{/\z};

    my $is_abs = ($dst =~ m{^/}) ? 1 : 0;
    my @parts  = grep { length $_ } split m{/+}, $dst;
    die "invalid destination path '$dst'\n" unless @parts;
    die "unsafe destination path (contains '..'): '$dst'\n"
        if grep { $_ eq '..' } @parts;

    my $basename = pop @parts;
    die "invalid destination basename in '$dst'\n"
        if !defined $basename || $basename eq '' || $basename eq '.' || $basename eq '..';

    return ($is_abs, \@parts, $basename);
}

# _is_trusted_dir_stat -- True when a stat list describes a root-owned
# directory that cannot be modified by non-root users (not group/world-writable,
# or sticky).
sub _is_trusted_dir_stat {
    my ($st) = @_;
    return 0 unless $st && @$st;
    return 0 unless $st->[4] == 0;
    return (($st->[2] & 0022) == 0 || ($st->[2] & 01000) != 0) ? 1 : 0;
}

# _is_trusted_dir_fh -- True when the open directory handle is owned by root
# and cannot be modified by non-root users (not group/world-writable, or sticky).
sub _is_trusted_dir_fh {
    my ($fh) = @_;
    my @st = stat($fh);
    return _is_trusted_dir_stat(\@st);
}

# _require_dir_open_flags -- Return (O_NOFOLLOW, O_DIRECTORY), refusing to run
# on platforms that lack either flag rather than degrading unsafely.
sub _require_dir_open_flags {
    my $o_nofollow  = eval { Fcntl::O_NOFOLLOW() };
    my $o_directory = eval { Fcntl::O_DIRECTORY() };
    die "O_NOFOLLOW is not supported on this platform\n"  unless defined $o_nofollow;
    die "O_DIRECTORY is not supported on this platform\n" unless defined $o_directory;
    return ($o_nofollow, $o_directory);
}

# _pin_parent_dir -- Walk and pin the parent directory of $dst using
# O_RDONLY | O_DIRECTORY | O_NOFOLLOW and fchdir(2) so no component can be
# swapped out from under subsequent operations.  Must be called inside a
# forked child so the parent process working directory is never mutated.
# When $create is true, missing components are created in place and pinned.
# Returns ($dir_fh, $trusted), with $dir_fh undef when !$create encounters ENOENT.
sub _pin_parent_dir {
    my ($dst, $is_abs, $parent_comps, $create) = @_;
    my ($o_nofollow, $o_directory) = _require_dir_open_flags();
    my $dir_flags = O_RDONLY | $o_directory | $o_nofollow;
    my $max_hops  = 40;

    my $start = $is_abs ? '/' : '.';
    sysopen(my $cur_fh, $start, $dir_flags)
        or die "cannot open '$start' while resolving '$dst': $!\n";
    chdir($cur_fh)
        or die "fchdir '$start' failed while resolving '$dst': $!\n";

    my $trusted = _is_trusted_dir_fh($cur_fh);
    my @queue   = @$parent_comps;
    my $hops    = 0;

    while (@queue) {
        my $comp = shift @queue;
        next if !defined $comp || $comp eq '' || $comp eq '.';

        my $next_fh;
        if (sysopen($next_fh, $comp, $dir_flags)) {
            chdir($next_fh)
                or die "fchdir '$comp' failed while resolving '$dst': $!\n";
            $cur_fh  = $next_fh;
            # Trust is monotonic: once below an untrusted directory, stay untrusted.
            $trusted = $trusted && _is_trusted_dir_fh($cur_fh);
            next;
        }

        # Save errno before lstat, which can overwrite $!.
        my $saved_err = "$!";
        my $is_enoent = $!{ENOENT};
        my $is_eacces = $!{EACCES};
        my @lst       = lstat($comp);

        # Check lstat regardless of errno (ELOOP/ENOTDIR/EMLINK/EFTYPE vary by OS).
        if (@lst && -l _) {
            if ($trusted && $lst[4] == 0) {
                $hops++;
                die "too many levels of symbolic links in '$dst'\n" if $hops > $max_hops;

                my $target = readlink($comp);
                die "readlink '$comp' failed while resolving '$dst': $!\n"
                    unless defined $target;

                my @target_comps = grep { length $_ } split m{/+}, $target;
                if ($target =~ m{^/}) {
                    sysopen(my $root_fh, '/', $dir_flags)
                        or die "cannot reopen '/' while resolving '$dst': $!\n";
                    chdir($root_fh)
                        or die "fchdir '/' failed while resolving '$dst': $!\n";
                    $cur_fh  = $root_fh;
                    $trusted = _is_trusted_dir_fh($cur_fh);
                }
                unshift @queue, @target_comps;
                next;
            }
            die "refusing to traverse unsafe parent symlink '$comp' in '$dst'\n";
        }

        # Search-only (--x, e.g. 0711 /tmp/user or /home) directory when non-root:
        # O_RDONLY fails with EACCES, so chdir($comp) and verify via stat('.')
        # that the entered inode matches lstat($comp) (dev, ino) to prevent races.
        if ($is_eacces && @lst && -d _) {
            chdir($comp)
                or die "cannot enter parent directory component '$comp' of '$dst': $!\n";
            my @dot = stat('.');
            if (!@dot || $dot[0] != $lst[0] || $dot[1] != $lst[1]) {
                die "parent directory component '$comp' of '$dst' changed during traversal\n";
            }
            $cur_fh  = undef;
            $trusted = $trusted && _is_trusted_dir_stat(\@dot);
            next;
        }

        if (!@lst && $is_enoent) {
            return (undef, $trusted) unless $create;

            if (!mkdir($comp, 0777) && !$!{EEXIST}) {
                die "mkdir '$comp' for '$dst' failed: $!\n";
            }
            sysopen($next_fh, $comp, $dir_flags)
                or die "unsafe parent component '$comp' in '$dst' during directory creation: $!\n";
            chdir($next_fh)
                or die "fchdir '$comp' failed while resolving '$dst': $!\n";
            $cur_fh  = $next_fh;
            $trusted = $trusted && _is_trusted_dir_fh($cur_fh);
            next;
        }

        die "cannot open parent directory component '$comp' of '$dst': $saved_err\n";
    }

    return ($cur_fh, $trusted);
}

# _random_suffix -- Return a 16-hex-char suffix for temporary entries.
sub _random_suffix {
    if (open(my $ufh, '<:raw', '/dev/urandom')) {
        my $buf = '';
        my $n   = read($ufh, $buf, 8);
        close($ufh);
        return unpack('H*', $buf) if defined $n && $n == 8;
    }
    return sprintf('%08x%08x', int(rand(0xffffffff)), $$ ^ time());
}

# _run_in_child -- Execute $code->($w_fh) in a forked child and propagate
# WARN:/ERR: lines back over a pipe.  Always terminates the child with
# POSIX::_exit so parent File::Temp END/DESTROY blocks never run in the child.
sub _run_in_child {
    my ($prefix, $code) = @_;
    pipe(my $r_fh, my $w_fh) or croak "$prefix: pipe failed: $!";
    binmode($r_fh, ':raw');
    binmode($w_fh, ':raw');

    my $pid = fork();
    if (!defined $pid) {
        close($r_fh);
        close($w_fh);
        croak "$prefix: fork failed: $!";
    }

    if ($pid == 0) {
        close($r_fh);
        my $old_fh = select($w_fh);
        $| = 1;
        select($old_fh);

        my $ok = eval { $code->($w_fh); 1 };
        unless ($ok) {
            my $err = $@ // 'unknown error';
            $err =~ s/\r?\n/ /g;
            $err =~ s/\s+\z//;
            print {$w_fh} "ERR:$err\n";
            close($w_fh);
            POSIX::_exit(1);
        }
        close($w_fh);
        POSIX::_exit(0);
    }

    close($w_fh);
    my @errs;
    while (my $line = <$r_fh>) {
        chomp $line;
        if (index($line, 'WARN:') == 0) {
            carp substr($line, 5);
        } elsif (index($line, 'ERR:') == 0) {
            push @errs, substr($line, 4);
        }
    }
    close($r_fh);
    1 while waitpid($pid, 0) == -1 && $!{EINTR};
    my $status = $?;

    if ($status != 0 || @errs) {
        my $msg = @errs
            ? join('; ', @errs)
            : 'child exited with status ' . (($status & 127) ? (128 + ($status & 127)) : ($status >> 8));
        croak "$prefix: $msg";
    }
}

# validate_restore_path -- Check that $dst has no '..' components or untrusted
# parent symlinks without mutating the filesystem or caller CWD.
# Returns 1 on success; croaks on failure.
sub validate_restore_path {
    my ($dst) = @_;
    my ($is_abs, $parent_comps) = eval { _split_restore_path($dst) };
    if ($@) {
        (my $err = $@) =~ s/\s+\z//;
        croak "validate_restore_path: $err";
    }

    _run_in_child('validate_restore_path', sub {
        _pin_parent_dir($dst, $is_abs, $parent_comps, 0);
    });
    return 1;
}

# restore_mirror_path -- Restore $dst from the mirror file $mirror.
# Pins parent directories with O_DIRECTORY | O_NOFOLLOW + fchdir(2) in a
# forked child, refusing untrusted parent symlinks and '..' components.
# If $mirror is a symlink snapshot record, atomically renames a temporary
# symlink onto $dst.  Otherwise copies bytes from a pre-opened handle for
# $mirror into an O_CREAT | O_EXCL | O_NOFOLLOW temporary file handle, applies
# fchown then fchmod on that handle, and atomically renames it onto $dst.
# Returns 'symlink' or 'file'.
sub restore_mirror_path {
    my ($mirror, $dst, $opts) = @_;
    croak 'restore_mirror_path: mirror required' unless defined $mirror;
    croak 'restore_mirror_path: dst required' unless defined $dst;

    my ($is_abs, $parent_comps, $basename) = eval { _split_restore_path($dst) };
    if ($@) {
        (my $err = $@) =~ s/\s+\z//;
        croak "restore_mirror_path: $err";
    }

    my $symlink_target = _read_symlink_snapshot_target($mirror);
    my ($src_fh, $mirror_mode);
    if (!defined $symlink_target) {
        # Open the mirror in the parent before forking so 0600 VCS tempfiles
        # remain private and missing mirrors fail before creating directories.
        sysopen($src_fh, $mirror, O_RDONLY)
            or croak "restore_mirror_path: copy '$mirror' -> '$dst' failed: $!";
        my @mst = stat($src_fh);
        $mirror_mode = $mst[2] & 07777 if @mst;
    }

    my $ok = eval {
        _run_in_child('restore_mirror_path', sub {
            my ($w_fh) = @_;
            my ($o_nofollow) = _require_dir_open_flags();
            my (undef, $trusted) = _pin_parent_dir($dst, $is_abs, $parent_comps, 1);

            if (defined $symlink_target) {
                my $tmp_link;
                for (1 .. 64) {
                    my $candidate = '.changetrack-link-' . _random_suffix();
                    if (symlink($symlink_target, $candidate)) {
                        $tmp_link = $candidate;
                        last;
                    }
                    die "symlink '$dst' -> '$symlink_target' failed: $!\n" unless $!{EEXIST};
                }
                die "symlink '$dst' -> '$symlink_target' failed: could not allocate temporary symlink\n"
                    unless defined $tmp_link;
                my ($l_dev, $l_ino) = (lstat($tmp_link))[0, 1];
                unless (rename($tmp_link, $basename)) {
                    my $err = $!;
                    my @cst = lstat($tmp_link);
                    unlink($tmp_link) if @cst && defined $l_dev && $cst[0] == $l_dev && $cst[1] == $l_ino;
                    die "symlink '$dst' -> '$symlink_target' failed: $err\n";
                }
                return;
            }

            # Inspect only the existing basename via lstat (never follow a leaf symlink).
            my ($orig_mode, $orig_uid, $orig_gid);
            my @est = lstat($basename);
            if (@est && !-l _ && -f _) {
                $orig_mode = $est[2] & 07777;
                $orig_uid  = $est[4];
                $orig_gid  = $est[5];
            }

            my ($tmp_fh, $tmp_name);
            my $tmp_flags = O_WRONLY | O_CREAT | O_EXCL | $o_nofollow;
            for (1 .. 64) {
                my $candidate = '.changetrack-restore-' . _random_suffix();
                if (sysopen($tmp_fh, $candidate, $tmp_flags, 0600)) {
                    $tmp_name = $candidate;
                    last;
                }
                die "tempfile creation in parent of '$dst' failed: $!\n" unless $!{EEXIST};
            }
            die "tempfile creation in parent of '$dst' failed: could not allocate unique name\n"
                unless defined $tmp_name;

            my ($tmp_dev, $tmp_ino) = (stat($tmp_fh))[0, 1];

            eval {
                defined sysseek($src_fh, 0, 0)
                    or die "seek '$mirror' failed: $!\n";

                my $buf = '';
                while (1) {
                    my $n = sysread($src_fh, $buf, 65536);
                    if (!defined $n) {
                        next if $!{EINTR};
                        die "copy '$mirror' -> '$dst' failed: $!\n";
                    }
                    last if $n == 0;
                    my $off = 0;
                    while ($off < $n) {
                        my $w = syswrite($tmp_fh, $buf, $n - $off, $off);
                        if (!defined $w) {
                            next if $!{EINTR};
                            die "copy '$mirror' -> '$dst' failed: $!\n";
                        }
                        $off += $w;
                    }
                }

                my ($target_mode, $target_uid, $target_gid);
                if (ref($opts) eq 'HASH' && exists $opts->{metadata}) {
                    my $meta = $opts->{metadata};
                    if (defined $meta && ref($meta) eq 'HASH'
                        && defined $meta->{mode}
                        && !$meta->{is_symlink}
                        && (($meta->{type} // '') ne 'symlink')) {
                        $target_mode = ($meta->{mode} =~ /^0[0-7]+$/)
                            ? oct($meta->{mode})
                            : ($meta->{mode} & 07777);
                    } elsif (defined $meta) {
                        $target_mode = $opts->{default_mode} // 0644;
                    } elsif (defined $orig_mode) {
                        # In untrusted dirs, drop SUID/SGID and do not preserve root ownership via lstat fallback.
                        $target_mode = $trusted ? $orig_mode : ($orig_mode & ~06000);
                        if ($> == 0 && defined $orig_uid && defined $orig_gid && ($trusted || $orig_uid != 0)) {
                            $target_uid = $orig_uid;
                            $target_gid = $orig_gid;
                        }
                    } else {
                        $target_mode = $opts->{default_mode} // $mirror_mode // 0644;
                    }
                    if ($> == 0 && defined $meta && ref($meta) eq 'HASH'
                        && defined $meta->{uid} && defined $meta->{gid}) {
                        $target_uid = $meta->{uid};
                        $target_gid = $meta->{gid};
                    }
                } else {
                    if (defined $orig_mode) {
                        $target_mode = $trusted ? $orig_mode : ($orig_mode & ~06000);
                        if ($> == 0 && defined $orig_uid && defined $orig_gid && ($trusted || $orig_uid != 0)) {
                            $target_uid = $orig_uid;
                            $target_gid = $orig_gid;
                        }
                    } elsif (defined $mirror_mode) {
                        $target_mode = $mirror_mode;
                    }
                }

                # Apply fchown before fchmod on the open handle so chown never strips SUID/SGID bits.
                if ($> == 0 && defined $target_uid && defined $target_gid) {
                    chown($target_uid, $target_gid, $tmp_fh)
                        or print {$w_fh} "WARN:restore_mirror_path: chown failed on '$dst': $!\n";
                }
                if (defined $target_mode) {
                    chmod($target_mode, $tmp_fh)
                        or print {$w_fh} "WARN:restore_mirror_path: chmod failed on '$dst': $!\n";
                }

                close($tmp_fh) or die "close '$tmp_name' failed: $!\n";
                undef $tmp_fh;
                rename($tmp_name, $basename) or die "rename '$tmp_name' -> '$basename' failed: $!\n";
            };
            if ($@) {
                my $err = $@;
                close($tmp_fh) if defined $tmp_fh && defined fileno($tmp_fh);
                my @cst = lstat($tmp_name);
                unlink($tmp_name) if @cst && defined $tmp_dev && $cst[0] == $tmp_dev && $cst[1] == $tmp_ino;
                die $err;
            }
        });
        1;
    };
    my $err = $@;
    close($src_fh) if defined $src_fh;
    die $err unless $ok;

    return defined $symlink_target ? 'symlink' : 'file';
}

# _read_symlink_snapshot_target -- Read the symlink target from a snapshot file.
# Returns the target string if $path contains a valid snapshot record, undef otherwise.
sub _read_symlink_snapshot_target {
    my ($path) = @_;
    return undef unless -f $path;

    open(my $fh, '<', $path) or return undef;
    my $line = <$fh>;
    close($fh);
    return undef unless defined $line;
    chomp $line;
    return undef unless index($line, $SYMLINK_SNAPSHOT_PREFIX) == 0;
    return substr($line, length($SYMLINK_SNAPSHOT_PREFIX));
}

1;
