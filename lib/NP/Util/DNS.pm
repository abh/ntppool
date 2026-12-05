package NP::Util::DNS;
use strict;
use warnings;
use Net::DNS::Resolver;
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

    alarm(10);    # short circuit if we really screwed up

    $res->tcp_timeout(3);
    $res->udp_timeout(3);

    my $pool_domain = Combust::Config->new->site->{ntppool}->{pool_domain}
      or die "pool_domain configuration not setup";

    my %servers = find_dns_servers();

#  { my $name = 'ns1.eu.bitnames.com';
#    $servers{$name} = { name => $name };
#  }

    my %sockets;

    for my $ns (keys %servers) {
        $res->nameserver($ns);
        $sockets{$ns}->{soa_socket}    = $res->bgsend($pool_domain,           'SOA');
        $sockets{$ns}->{status_socket} = $res->bgsend("_status.$pool_domain", 'TXT');
    }

    for my $i (1 .. 5) {

        for my $ns (sort keys %sockets) {
            my $socket = $sockets{$ns}->{soa_socket};

            for my $f (qw(soa status)) {
                my $socket = $sockets{$ns}->{"${f}_socket"};
                if ($socket && $res->bgisready($socket)) {
                    my $packet = $res->bgread($socket);
                    if ($f eq 'status') {
                        my ($txt) = $packet && grep { $_->type eq 'TXT' } $packet->answer;
                        delete $sockets{$ns}->{"${f}_socket"};
                        $txt = $txt && $txt->txtdata;
                        $servers{$ns}->{$f} = $txt && decode_json($txt);
                    }
                    elsif ($f eq 'soa') {
                        my ($soa) = $packet && grep { $_->type eq 'SOA' } $packet->answer;
                        delete $sockets{$ns}->{soa_socket};
                        $servers{$ns}->{serial} = $soa && $soa->serial;
                    }
                }
            }

            delete $sockets{$ns} unless %{$sockets{$ns}};

        }

        last unless %sockets;

        sleep 1;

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
