package NP::Version;
use strict;
use Sys::Hostname qw();
use List::Util    ();

my $dir = $ENV{CBROOTLOCAL};

my $hostname = Sys::Hostname::hostname;
$hostname =~ s/\..*//;

my $startup_revision;
my $current_revision;

__PACKAGE__->refresh(1);

sub refresh {
    my ($class, $startup) = @_;

    my $new_revision;

    if (!$new_revision and open(my $fh, "$dir/REVISION")) {
        my $rev = <$fh>;
        $new_revision = ($rev =~ m/^(\S+)/)[0];
    }

    if ($startup) {
        $startup_revision = $new_revision;
    }

    $current_revision = $new_revision;

    $new_revision;
}

# OO to be Template Toolkit friendly
my $singleton;

sub new {
    return $singleton if $singleton;
    my $class = shift;
    $singleton = bless {}, $class;
}

sub startup_release {
    $startup_revision;
}

sub current_release {
    $current_revision;
}

sub hostname {
    $hostname;
}

sub installed_version {

    my $sha1_len = 8;
    my $git_desc =
      `git --git-dir=$ENV{CBROOTLOCAL}/.git describe --long --abbrev=$sha1_len 2>/dev/null`
      || substr(`git --git-dir=$ENV{CBROOTLOCAL}/.git rev-parse HEAD`, 0, $sha1_len);
    chomp($git_desc);

    # Add -M when a tracked file has different content than HEAD, or
    # when git can't tell. Untracked files are build output, and files
    # missing from the tree were left out of the build context
    # (.dockerignore), so neither counts.
    my @git_status =
      `git --git-dir=$ENV{CBROOTLOCAL}/.git --work-tree=$ENV{CBROOTLOCAL} status --porcelain --untracked-files=no 2>/dev/null`;
    my $git_failed = $? != 0;

    # Only a plain deletion (" D" or "D ") is skipped; conflicts such
    # as DU and UD still count.
    my @modified = grep { !/^(?: D|D ) / } @git_status;
    $git_desc .= "-M" if $git_failed or @modified;

    $git_desc;
}

1;
