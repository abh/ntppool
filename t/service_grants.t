use strict;
use warnings;
use Test::More;
use lib 'lib';
use NP::ServiceGrants qw(service_has_grant);

my $read = 'dns-zone-read';

ok !service_has_grant([{type => 'dns'}], $read), 'dns type alone is not enough';
ok !service_has_grant([{type => 'dns', grants => ['dns-zone-ratelimit-exempt']}], $read),
  'other grant only';
ok service_has_grant(
    [{type => 'dns', grants => [$read, 'dns-zone-ratelimit-exempt']}], $read
  ),
  'single service holds it';
ok service_has_grant(
    [{type => 'stripe-gw', grants => []}, {type => 'dns', grants => [$read]},], $read
  ),
  'second service holds it';
ok !service_has_grant([{type => 'stripe-gw', grants => ['subscription-api']}], $read),
  'grant held by a different service type only';
ok !service_has_grant(undef,                              $read), 'no services';
ok !service_has_grant([],                                 $read), 'empty services';
ok !service_has_grant([{type => 'dns', grants => undef}], $read), 'grants missing';
ok !service_has_grant(['dns', undef, [$read]],            $read), 'non-hash entries';
ok !service_has_grant([{type => 'dns', grants => $read}], $read),
  'grants not an arrayref';
ok !service_has_grant(
    [{type => 'dns', grants => ['dns-zone-read-x', 'DNS-ZONE-READ']}], $read
  ),
  'exact name match only';

done_testing;
