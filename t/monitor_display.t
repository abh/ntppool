use strict;
use warnings;
use Test::More;
use lib 'lib';
use NP::MonitorDisplay qw(parse_client_version monitor_display flag_build_mismatches);

my $v       = 'v4.2.3/e01e6f0 (2026-10-25T22:52:18Z, go1.27.3)';
my $v_other = 'v4.2.3/3c9a1d2 (2026-10-26T10:00:00Z, go1.27.3)';

is_deeply parse_client_version($v),
  {   version => 'v4.2.3',
      commit  => 'e01e6f0',
      built   => '2026-10-25 22:52 UTC',
      go      => 'go1.27.3',
      raw     => $v
  },
  'parses';
is parse_client_version($_), undef, "junk: '$_'" for '', 'dev', 'v4.2.3';
is parse_client_version(undef), undef, 'undef';

# common/version Version(): "-M" for a modified tree; the build time is left
# out when it isn't known
is parse_client_version('v4.2.3/e01e6f0-M (2026-10-25T22:52:18Z, go1.27.3)')->{commit},
  'e01e6f0-M', 'modified build keeps its -M';
is_deeply parse_client_version('v4.2.3/e01e6f0 (go1.27.3)'),
  {   version => 'v4.2.3',
      commit  => 'e01e6f0',
      built   => undef,
      go      => 'go1.27.3',
      raw     => 'v4.2.3/e01e6f0 (go1.27.3)'
  },
  'no build time';

my $addr = sub {
    my ($ip, $st, %o) = @_;
    +{  ip               => $ip,
        id               => 1,
        id_token         => 't',
        status           => $st,
        status_color     => 'success',
        client_version   => $v,
        last_seen_status => {text => 'Active', class => 'success'},
        %o
    };
};

# The header badge groups as [family or '', badge texts...].
sub groups {
    my $d = shift;
    return [
        map {
            [$_->{family} // '', map { $_->{text} } @{$_->{badges}}]
        } @{$d->{badge_groups}}
    ];
}

# dual-stack, rows agree
my $d = monitor_display(
    {   combined_status    => 1,
        combined_last_seen => 1,
        status             => 'active',
        status_color       => 'success',
        client_version     => $v,
        last_seen_status   => {text => 'Active', class => 'success'},
        ipv4               => $addr->('192.0.2.10',   'active'),
        ipv6               => $addr->('2001:db8::10', 'active')
    }
);
is_deeply groups($d), [['', 'Status active', 'Connection Active']],
  'combined status and connection in one group';
is $d->{badge_groups}[0]{badges}[0]{class}, 'success', 'badge class';
is_deeply [map { $_->{health} } @{$d->{addresses}}],
  [   {class => 'success', label => 'IPv4: status active, connection active'},
      {class => 'success', label => 'IPv6: status active, connection active'}
  ],
  'health per address';
is $d->{client}{commit},       'e01e6f0', 'shared client';
is scalar @{$d->{clients}},    1,         'one shared client entry';
is scalar @{$d->{addresses}},  2,         'two addresses';
is $d->{addresses}[0]{family}, 'IPv4',    'IPv4 first';
is $d->{addresses}[0]{status}, undef,     'no status next to the address';

# the ASNs, each once: two when the addresses differ, one when they share
# it; an address without one adds nothing
my $asn_a = {number => 64496, name => 'Example'};
my $asn_b = {number => 64497, name => 'Other'};
my $asns  = sub {
    my ($v4, $v6) = @_;
    my $d = monitor_display(
        {   ipv4 => $addr->('192.0.2.11',   'active', asn => $v4),
            ipv6 => $addr->('2001:db8::11', 'active', asn => $v6)
        }
    );
    return [map { $_->{number} } @{$d->{asns}}];
};
is_deeply $asns->($asn_a, $asn_b),    [64496, 64497], 'different ASNs';
is_deeply $asns->($asn_a, {%$asn_a}), [64496],        'same ASN once';
is_deeply $asns->($asn_a, undef),     [64496],        'one address without an ASN';
is_deeply $asns->(undef,  undef),     [],             'no ASN';

# single address: API leaves combined_* and client_version empty
$d = monitor_display(
    {   ipv4             => {ip => ''},
        ipv6             => $addr->('2001:db8::10', 'paused'),
        last_seen_status => {text => 'Active', class => 'success'}
    }
);
is_deeply groups($d), [['', 'Status paused', 'Connection Active']],
  'single address badges in header';
is $d->{addresses}[0]{health}{class}, 'idle',   'paused address is idle';
is $d->{client}{version},             'v4.2.3', 'single address client';
is scalar @{$d->{addresses}},         1,        'empty ip skipped';

# pending hides connection
$d = monitor_display({ipv4 => $addr->('192.0.2.10', 'pending')});
is_deeply groups($d), [['', 'Status pending']], 'no connection badge for pending';
is $d->{addresses}[0]{health}{class}, 'idle', 'pending address is idle';

# split: statuses and versions differ
$d = monitor_display(
    {   combined_status    => 0,
        combined_last_seen => 1,
        last_seen_status   => {text => 'Active', class => 'success'},
        client_version     => '',
        ipv4               => $addr->('192.0.2.10', 'active'),
        ipv6               => $addr->(
            '2001:db8::10', 'testing',
            client_version => 'v4.2.2/aaaaaaa (2026-09-01T00:00:00Z, go1.27.1)'
        )
    }
);
is_deeply groups($d),
  [   ['',     'Connection Active'],
      ['IPv4', 'IPv4 status active'],
      ['IPv6', 'IPv6 status testing']
  ],
  'shared connection, then one status per address';
is $d->{addresses}[1]{health}{class},   'success', 'testing and connected is healthy';
is $d->{addresses}[1]{status},          undef,     'no status next to the address';
is $d->{client},                        undef,     'no shared client';
is $d->{addresses}[1]{client}{version}, 'v4.2.2',  'per-address client';
is_deeply [map { $_->{family} } @{$d->{clients}}], ['IPv4', 'IPv6'],
  'one client per address';

# split status: the API's top-level status is the first row's, not a header
# status, so a pending first row doesn't hide the shared connection badge
$d = monitor_display(
    {   combined_status    => 0,
        combined_last_seen => 1,
        status             => 'pending',
        last_seen_status   => {text => 'Never connected', class => 'warning'},
        ipv4               => $addr->('192.0.2.10',   'pending'),
        ipv6               => $addr->('2001:db8::10', 'paused')
    }
);
is_deeply groups($d),
  [   ['',     'Connection Never connected'],
      ['IPv4', 'IPv4 status pending'],
      ['IPv6', 'IPv6 status paused']
  ],
  'split status keeps the combined connection in the header';

# split connection: one header badge per address, named by family, except
# for a pending address
$d = monitor_display(
    {   combined_status    => 1,
        combined_last_seen => 0,
        status             => 'paused',
        status_color       => 'secondary',
        ipv4               => $addr->('192.0.2.10', 'paused'),
        ipv6               => $addr->(
            '2001:db8::10', 'paused',
            last_seen_status => {text => 'Never connected', class => 'warning'}
        )
    }
);
is_deeply groups($d),
  [   ['',     'Status paused'],
      ['IPv4', 'IPv4 connection Active'],
      ['IPv6', 'IPv6 connection Never connected']
  ],
  'shared status, then one connection per address';
is_deeply [map { $_->{connection} } @{$d->{addresses}}], [undef, undef],
  'no connection badge next to the addresses';
$d = monitor_display(
    {   combined_status    => 0,
        combined_last_seen => 0,
        ipv4               => $addr->('192.0.2.10', 'pending'),
        ipv6               => $addr->(
            '2001:db8::10', 'paused',
            last_seen_status => {text => 'Never connected', class => 'warning'}
        )
    }
);
is_deeply groups($d),
  [   ['IPv4', 'IPv4 status pending'],
      ['IPv6', 'IPv6 status paused', 'IPv6 connection Never connected']
  ],
  'grouped by address; no connection for a pending address';

# health follows each address's connection
$d = monitor_display(
    {   combined_status    => 1,
        combined_last_seen => 0,
        status             => 'active',
        ipv4               => $addr->(
            '192.0.2.10', 'active',
            last_seen_status => {text => 'Gone since 2026-11-21', class => 'danger'}
        ),
        ipv6 => $addr->(
            '2001:db8::10',
            'active',
            last_seen_status =>
              {text => 'Last seen 2026-12-07T09:24:50Z', class => 'warning'}
        )
    }
);
is_deeply [map { $_->{health} } @{$d->{addresses}}],
  [   {   class => 'danger',
          label => 'IPv4: status active, connection gone since 2026-11-21'
      },
      {   class => 'warning',
          label => 'IPv6: status active, connection last seen 2026-12-07T09:24:50Z'
      }
  ],
  'gone and last seen addresses';

# no address rows: the top-level status still shows
$d = monitor_display({status => 'pending', status_color => 'info', ipv4 => {ip => ''}});
is_deeply groups($d), [['', 'Status pending']],
  'top-level status without addresses, no connection while pending';

# junk version: raw only
$d = monitor_display({ipv4 => $addr->('192.0.2.10', 'active', client_version => 'dev')});
is_deeply $d->{client}, {raw => 'dev'}, 'unparsed version kept raw';

# build flag
my @ds =
  map { monitor_display({ipv4 => $addr->('192.0.2.1', 'active', client_version => $_)}) }
  ($v, $v, $v_other, 'dev');
flag_build_mismatches(\@ds);
ok !$ds[0]{client}{build_differs}, 'common build not flagged';
is $ds[2]{client}{build_differs}, 1,         'other commit flagged';
is $ds[2]{client}{common_commit}, 'e01e6f0', 'names the common commit';
ok $ds[2]{build_differs} && !$ds[0]{build_differs}, 'display flagged with its client';
ok !$ds[3]{client}{build_differs},                  'raw version not flagged';

@ds =
  map { monitor_display({ipv4 => $addr->('192.0.2.1', 'active', client_version => $_)}) }
  ($v, $v_other);
flag_build_mismatches(\@ds);
ok !(grep { $_->{client}{build_differs} } @ds), 'tie flags nothing';

# a monitor counts once per build, however many addresses run it
my $split_same = sub {
    monitor_display(
        {   ipv4 => $addr->('192.0.2.1', 'active', client_version => $v_other),
            ipv6 => $addr->(
                '2001:db8::1', 'active',
                client_version => 'v4.2.3/3c9a1d2 (2026-10-26T11:00:00Z, go1.27.3)'
            )
        }
    );
};
@ds = (
    monitor_display({ipv4 => $addr->('192.0.2.2', 'active')}),
    monitor_display({ipv4 => $addr->('192.0.2.3', 'active')}),
    $split_same->()
);
flag_build_mismatches(\@ds);
ok $ds[2]{build_differs}, 'split monitor outnumbered by monitors, not by addresses';
@ds = (monitor_display({ipv4 => $addr->('192.0.2.2', 'active')}), $split_same->());
flag_build_mismatches(\@ds);
ok !(grep { $_->{build_differs} } @ds), 'one monitor each: a tie';

done_testing;
