package NP::ServiceGrants;
use strict;
use warnings;
use Exporter qw(import);

our @EXPORT_OK = qw(service_has_grant);

# True when any of the services from WhoAmI lists $grant. The API computes the
# effective grants (what the service stores, filtered by what its type may
# hold), so this only looks them up and never reads the service type. Missing
# or malformed data counts as no grant.
sub service_has_grant {
    my ($services, $grant) = @_;
    return 0 unless ref $services eq 'ARRAY' && defined $grant;
    for my $service (@$services) {
        next unless ref $service eq 'HASH';
        my $grants = $service->{grants};
        next unless ref $grants eq 'ARRAY';
        return 1 if grep { defined $_ && $_ eq $grant } @$grants;
    }
    return 0;
}

1;
