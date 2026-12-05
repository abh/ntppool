package NP::Util::DNS;
use strict;
use warnings;
use Net::DNS::Resolver;
use Net::DNS::Packet;
use IO::Socket::IP;
use IO::Select;
use Socket qw(SOCK_STREAM AI_NUMERICHOST);
use Time::HiRes ();
use List::Util qw(max first);
use DateTime::Duration;
use DateTime::Format::Duration;
use JSON qw(decode_json);
use Combust::Config;

sub find_dns_servers {
    my $pool_domain = shift || Combust::Config->new->site->{ntppool}->{pool_domain}
      or die "pool_domain configuration not setup";

    my $res = _res();

    my %servers;

    my $add_servers = sub {
        my $name = shift;
        my @ips  = host_to_ips($name);
        for my $ip (@ips) {
            unless ($servers{$ip}) {
                $servers{$ip} = {ip => $ip, family => ($ip =~ m/:/ ? 6 : 4), names => []};
            }
            push @{$servers{$ip}->{names}}, $name;
        }
    };

    # todo: get the additional domains from the database
    my $dns_domains = $pool_domain;

    my @domains = split /\s+/, $dns_domains;
    for my $domain (@domains) {
        if (my $query = $res->query($domain, "NS")) {
            for my $rr (grep { $_->type eq 'NS' } $query->answer) {
                my $name = $rr->nsdname;
                $add_servers->($name);
            }
        }
    }

    if (my $query = $res->query('_geodns-servers.ntppool.net', "SRV")) {
        for my $rr (grep { $_->type eq 'SRV' } $query->answer) {
            my $names = $rr->target;
            for my $name (split /\s+/, $names) {
                $name =~ m/\./ or $name = "$name.ntppool.net";
                $add_servers->($name);
            }
        }
    }

    #use Data::Dumper qw(Dumper);
    #print Dumper(\%servers);
    #exit;

    return %servers;
}

my $resolver;

sub _res {
    return $resolver = Net::DNS::Resolver->new(defnames => 0);
}

sub get_dns_info {

    my $res = _res();

    alarm(20);    # short circuit if we really screwed up

    $res->tcp_timeout(3);
    $res->udp_timeout(3);

    # don't let a truncated UDP answer be retried over TCP; TCP is
    # checked on its own
    $res->igntc(1);

    my $pool_domain = Combust::Config->new->site->{ntppool}->{pool_domain}
      or die "pool_domain configuration not setup";

    my %servers = find_dns_servers();

#  { my $name = 'ns1.eu.bitnames.com';
#    $servers{$name} = { name => $name };
#  }

    my %sockets;

    for my $ns (keys %servers) {
        $res->nameserver($ns);
        my %queries = (
            soa_udp => [$pool_domain,           'SOA'],
            status  => ["_status.$pool_domain", 'TXT'],
        );
        for my $check (keys %queries) {
            my $socket = $res->bgsend(@{$queries{$check}}) or next;
            $sockets{$ns}->{$check} = $socket;
        }
    }

    # the UDP answers wait in their sockets while TCP is checked
    my %tcp = _tcp_soa_serials($pool_domain, $res->tcp_timeout, keys %servers);
    for my $ns (keys %tcp) {
        $servers{$ns}->{soa_tcp}   = $tcp{$ns}->{serial};
        $servers{$ns}->{tcp_error} = $tcp{$ns}->{error};
    }

    for my $i (1 .. 5) {

        for my $ns (sort keys %sockets) {

            for my $check (qw(soa_udp status)) {
                my $socket = $sockets{$ns}->{$check} or next;
                next if $res->bgbusy($socket);

                my $packet = $res->bgread($socket);
                delete $sockets{$ns}->{$check};

                if ($check eq 'status') {
                    my ($txt) = $packet && grep { $_->type eq 'TXT' } $packet->answer;
                    $txt = $txt && $txt->txtdata;
                    $servers{$ns}->{status} = $txt && decode_json($txt);
                }
                else {
                    my ($soa) = $packet && grep { $_->type eq 'SOA' } $packet->answer;
                    $servers{$ns}->{$check} = $soa && $soa->serial;
                }
            }

            delete $sockets{$ns} unless %{$sockets{$ns}};

        }

        last unless %sockets;

        sleep 1;

    }

    for my $d (values %servers) {

        # the freshest answer over either transport is used for age and lag
        my @serials = grep {$_} map { $d->{$_} } qw(soa_udp soa_tcp);
        $d->{serial} = max @serials if @serials;

        $d->{transports} = [];
        for (['UDP', $d->{soa_udp}], ['TCP', $d->{soa_tcp}, $d->{tcp_error}]) {
            my ($name, $serial, $error) = @$_;
            my $text = $serial ? 'OK' : ($error || 'No response');
            push @{$d->{transports}},
              { name      => $name,
                serial    => $serial,
                ok        => ($serial ? 1 : 0),
                text      => $text,
                css_class => ($serial ? 'bg-success' : 'bg-danger'),
              };
        }
    }

    my $max_serial = max map { $servers{$_}->{serial} || 0 } keys %servers;
    my $now        = time;

    for my $ns (sort keys %servers) {
        my $d = $servers{$ns};

        #warn Data::Dumper->Dump([\$d], [qw(d)]);
        if ($d->{serial}) {
            $d->{age} = $now - $d->{serial};
            $d->{lag} = $max_serial - $d->{serial};
        }

        for my $type (qw(age lag)) {
            my $s = $d->{$type} || 0;
            $d->{"${type}_text"} = $d->{serial} ? hour_min_sec($s) : 'No response';

            my $alert;
            if ($s < 600) {
                $alert = 'bg-success';
            }
            elsif ($s < 1200) {
                $alert = 'bg-warning';
            }
            else {
                $alert = 'bg-danger';
            }

            $alert = 'bg-danger' unless $d->{serial};

            $d->{"${type}_css_class"} = $alert;
        }
    }

    alarm(0);

    # group the IPv4 and IPv6 addresses of each server; status is per
    # address, the lag is shown once from the freshest answer
    my %by_names;
    for my $d (values %servers) {
        my $key = join ' ', @{$d->{names}};
        $by_names{$key} ||= {names => $d->{names}, addresses => []};
        push @{$by_names{$key}->{addresses}}, $d;
    }

    for my $server (values %by_names) {
        my @addresses = sort { $a->{family} <=> $b->{family} || $a->{ip} cmp $b->{ip} }
          @{$server->{addresses}};
        $server->{addresses} = \@addresses;

        my ($freshest) = sort { ($b->{serial} || 0) <=> ($a->{serial} || 0) } @addresses;
        $server->{$_} = $freshest->{$_} for qw(lag_text lag_css_class);
    }

    my @servers = sort { $a->{names}->[0] cmp $b->{names}->[0] } values %by_names;
    my $master  = first { $_->{serial} && $_->{serial} == $max_serial } values %servers;

    return ($master, \@servers);
}

# Net::DNS connects TCP sockets one at a time and blocks while doing
# so, which takes far too long for ~100 addresses; connect them all
# at once instead and collect the SOA serials as they come in.
sub _tcp_soa_serials {
    my ($domain, $timeout, @ips) = @_;

    my $query = Net::DNS::Packet->new($domain, 'SOA', 'IN');
    my $data  = $query->encode;
    $data = pack 'n a*', length($data), $data;

    my (%conn, %result);
    for my $ip (@ips) {
        my $sock = IO::Socket::IP->new(
            PeerHost         => $ip,
            PeerPort         => 53,
            Type             => SOCK_STREAM,
            Blocking         => 0,
            GetAddrInfoFlags => AI_NUMERICHOST,
        );
        if ($sock) {
            $conn{$ip} = {sock => $sock, buf => ''};
        }
        else {
            $result{$ip} = {error => 'Connect failed'};
        }
    }

    my $deadline = Time::HiRes::time() + $timeout;

    while (%conn && Time::HiRes::time() < $deadline) {
        my $writable = IO::Select->new(map { $_->{sock} } grep { !$_->{sent} } values %conn);
        my $readable = IO::Select->new(map { $_->{sock} } grep { $_->{sent} } values %conn);
        my ($can_read, $can_write) = IO::Select->select($readable, $writable, undef, 0.1);
        my %ready = map { ($_ => 1) } @{$can_read || []}, @{$can_write || []};

        for my $ip (keys %conn) {
            my $c    = $conn{$ip};
            my $sock = $c->{sock};
            next unless $ready{$sock};

            my $error;
            if (!$c->{sent}) {

                # completes the non-blocking connect
                if ($sock->connect && (syswrite($sock, $data) // 0) == length $data) {
                    $c->{sent} = 1;
                    next;
                }
                next if $!{EINPROGRESS};
                $error = 'Connect failed';
            }
            elsif (!sysread($sock, $c->{buf}, 65535, length $c->{buf})) {
                $error = 'No response';
            }
            else {
                next if length $c->{buf} < 2;
                my $len = unpack 'n', $c->{buf};
                next if length $c->{buf} < $len + 2;

                my $message = substr($c->{buf}, 2, $len);
                my $reply   = Net::DNS::Packet->decode(\$message);
                my ($soa) = $reply
                  && $reply->header->id == $query->header->id
                  && grep { $_->type eq 'SOA' } $reply->answer;
                $result{$ip} = $soa ? {serial => $soa->serial} : {error => 'Bad response'};
            }

            $result{$ip} ||= {error => $error};
            close $sock;
            delete $conn{$ip};
        }
    }

    for my $ip (keys %conn) {
        close $conn{$ip}->{sock};
        $result{$ip} = {error => 'No response'};
    }

    return %result;
}

sub host_to_ips {
    my $host = shift;
    my $res  = _res();

    my (@ips, @errors);

    for my $type (qw(A AAAA)) {
        if (my $query = $res->query($host, $type)) {
            push @ips, map { $_->address } grep { $_->type eq $type } $query->answer;
        }
        else {
            push @errors, "$type: " . $res->errorstring;
        }
    }

    # an IPv4-only or IPv6-only host has no answer for the other type
    warn "query for '$host' failed: ", join(", ", @errors), "\n" unless @ips;

    return @ips;
}

sub hour_min_sec {
    my $sec = shift;

    my $dur  = DateTime::Duration->new(seconds => $sec);
    my $durf = DateTime::Format::Duration->new(
        pattern   => '%e days, %k hours, %M minutes',    # , %S seconds',
        normalize => 1,
    );

    my %deltas = $durf->normalise($dur);

    #warn Data::Dumper->Dump([\%deltas], [qw(deltas)]);

    my $s = $durf->format_duration_from_deltas(%deltas);

    $s = join ", ", grep { $_ !~ m/^0\s/ } map { s/^0(\d)/$1/; $_ } split /, /, $s;
    $s eq '0 hours' ? '0 minutes' : $s;

}

1;
