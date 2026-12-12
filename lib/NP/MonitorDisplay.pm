package NP::MonitorDisplay;
use v5.30.0;
use warnings;
use Exporter qw(import);

our @EXPORT_OK = qw(parse_client_version monitor_display flag_build_mismatches);

# Display data for the monitor templates (list card, admin row, detail
# card). This only rearranges what the API returned for one page: which
# badges go in the header and which next to each address, and the client
# version split into its parts. It makes no API calls and decides nothing
# the API owns.

my @FAMILIES = ([ipv4 => 'IPv4'], [ipv6 => 'IPv6']);

# "v4.2.3/e01e6f0 (2026-10-25T22:52:18Z, go1.27.3)" into its parts, or
# undef when the string isn't in that form. This is the format of
# Version() in go.ntppool.org/common/version: the commit has a "-M" suffix
# for a build from a modified tree (kept, as it is a different build), and
# the build time is left out when it isn't known.
sub parse_client_version {
    my $str = shift;
    return undef unless defined $str;
    my ($version, $commit, $built, $go) =
      $str =~ m{^(v\S+?)/([0-9a-f]+(?:-M)?) \((?:(\S+), )?(go\S+)\)$}
      or return undef;
    if (defined $built
        && $built =~ m{^(\d{4}-\d\d-\d\d)T(\d\d:\d\d)(?::\d\d(?:\.\d+)?)?Z$})
    {
        $built = "$1 $2 UTC";
    }
    return {
        version => $version,
        commit  => $commit,
        built   => $built,
        go      => $go,
        raw     => $str,
    };
}

sub _client {
    my $str = shift;
    return undef unless defined $str && length $str;
    return parse_client_version($str) || {raw => $str};
}

# The status and connection badges of one row; with $family (when the
# addresses differ) the text says which address it is for.
sub _status_badge {
    my ($row, $family) = @_;
    return undef unless $row->{status};
    my $label = $family ? "$family status" : "Status";
    return {text => "$label $row->{status}", class => $row->{status_color}};
}

sub _connection_badge {
    my ($row, $family) = @_;
    my $ls = $row->{last_seen_status};
    return undef unless $ls && defined $ls->{text} && length $ls->{text};
    my $label = $family ? "$family connection" : "Connection";
    return {text => "$label $ls->{text}", class => $ls->{class}};
}

sub _pending {
    return (shift->{status} // '') eq 'pending';
}

# The health marker next to one address: its connection badge's class
# (success, warning or danger), or "idle" for a pending or paused address
# or one without a connection status. The label spells out the status and
# connection for the marker's tooltip and screen readers.
sub _health {
    my ($row, $family) = @_;
    my $status = $row->{status} // '';
    my $ls     = $row->{last_seen_status};
    my $class =
        $status eq 'pending' || $status eq 'paused' ? 'idle'
      : $ls && $ls->{class}                         ? $ls->{class}
      :                                               'idle';
    my @label;
    push @label, "status $status" if length $status;
    push @label, "connection " . lcfirst $ls->{text}
      if $ls && defined $ls->{text} && length $ls->{text};
    return {class => $class, label => "$family: " . join(', ', @label)};
}

sub monitor_display {
    my $mon = shift;

    my @addresses;
    for my $f (@FAMILIES) {
        my ($key, $family) = @$f;
        my $row = $mon->{$key};
        next unless $row && defined $row->{ip} && length $row->{ip};
        push @addresses,
          {   family   => $family,
              key      => $key,
              ip       => $row->{ip},
              id       => $row->{id},
              id_token => $row->{id_token},
          };
    }

    # The API fills the combined fields only for dual-stack monitors, so a
    # single address is its own header, as if everything were combined, and
    # a monitor without address rows shows its top-level values. When the
    # statuses differ the API leaves the first row's status at the top
    # level, so that is a header status only when combined.
    my $single   = @addresses < 2;
    my $head     = @addresses == 1 ? $mon->{$addresses[0]{key}} : $mon;
    my $combined = $single || $mon->{combined_status};
    my $seen     = $single || $mon->{combined_last_seen};

    # All badges go in the header, grouped: first what both addresses
    # share (one status, one connection), then each address's own badges
    # named by family. A pending address has no connection badge.
    my @shared;
    push @shared, _status_badge($head) if $combined;
    push @shared, _connection_badge($head)
      if $seen && !($combined && _pending($head));

    my @groups = ({badges => \@shared});
    for my $addr (@addresses) {
        my $row = $mon->{$addr->{key}};
        my @own;
        push @own, _status_badge($row, $addr->{family}) unless $combined;
        push @own, _connection_badge($row, $addr->{family})
          unless $seen || _pending($row);
        push @groups, {family => $addr->{family}, badges => \@own};
    }
    for my $group (@groups) {
        $group->{badges} = [grep {defined} @{$group->{badges}}];
    }

    my %d = (addresses => \@addresses);

    # The ASNs of the addresses, each once: one when both addresses are in
    # the same network (the common case), two when they differ. An address
    # without a known ASN adds nothing.
    my %seen_asn;
    $d{asns} = [
        grep { !$seen_asn{$_->{number}}++ }
        grep { $_ && $_->{number} }
        map  { $mon->{$_->{key}}{asn} } @addresses
    ];
    $d{badge_groups} = [grep { @{$_->{badges}} } @groups];
    $d{client}       = _client($head->{client_version});

    for my $addr (@addresses) {
        my $row = $mon->{$addr->{key}};
        $addr->{health} = _health($row, $addr->{family});
        $addr->{client} = _client($row->{client_version}) unless $d{client};
    }

    # The client versions to show: the shared one, or one per address
    # (with its family) when they differ.
    $d{clients} =
      $d{client}
      ? [{client => $d{client}}]
      : [
        map  { +{family => $_->{family}, client => $_->{client}} }
        grep { $_->{client} } @addresses
      ];

    return \%d;
}

# The parsed (version and commit) clients of one display.
sub _parsed_clients {
    my $display = shift;
    return grep { $_->{commit} } map { $_->{client} } @{$display->{clients}};
}

# Marks each client whose commit isn't the one most common commit of its
# version across the given displays, and each display holding such a
# client. A monitor counts once per build, however many of its addresses
# run it. A tie for most common marks nothing for that version.
sub flag_build_mismatches {
    my $displays = shift;

    my %count;
    for my $display (@$displays) {
        my %seen;
        $count{$_->{version}}{$_->{commit}}++
          for grep { !$seen{"$_->{version}/$_->{commit}"}++ } _parsed_clients($display);
    }

    my %common;
    for my $version (keys %count) {
        my $c = $count{$version};
        my ($top, $next) = sort { $c->{$b} <=> $c->{$a} } keys %$c;
        next if defined $next && $c->{$next} == $c->{$top};
        $common{$version} = $top;
    }

    for my $display (@$displays) {
        for my $client (_parsed_clients($display)) {
            my $common = $common{$client->{version}};
            next unless defined $common && $client->{commit} ne $common;
            $client->{build_differs}  = 1;
            $client->{common_commit}  = $common;
            $display->{build_differs} = 1;
        }
    }
    return;
}

1;
