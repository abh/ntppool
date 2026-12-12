# GENERATED CODE - DO NOT EDIT
# Generated from: ntppool/search/v1/search.proto
# Generator: protoc-gen-perl-capi v0.1.0

package NP::CAPI::Search;
use strict;
use warnings;
use NP::CAPI qw(connect_rpc);
use NP::CAPI::Util qw(validate_key_value_args coerce_bools);
use Exporter 'import';

our @EXPORT_OK = qw(
    search
    search_entities
    SERVER_STATUS_UNSPECIFIED
    SERVER_STATUS_DELETED
    SERVER_STATUS_LEAVING
    SERVER_STATUS_MONITORING_ONLY
    SERVER_STATUS_LOW_SCORE
    SERVER_STATUS_IN_DNS
    ENTITY_TYPE_UNSPECIFIED
    ENTITY_TYPE_USER
    ENTITY_TYPE_SERVER
    NETSPEED_LIMIT_UNSPECIFIED
    NETSPEED_LIMIT_NONE
    NETSPEED_LIMIT_RAMP
    NETSPEED_LIMIT_PREFIX_BUDGET
    NETSPEED_LIMIT_PHASE_IN
);

# Enum constants
use constant {
    SERVER_STATUS_UNSPECIFIED => 'SERVER_STATUS_UNSPECIFIED',
    SERVER_STATUS_DELETED => 'SERVER_STATUS_DELETED',
    SERVER_STATUS_LEAVING => 'SERVER_STATUS_LEAVING',
    SERVER_STATUS_MONITORING_ONLY => 'SERVER_STATUS_MONITORING_ONLY',
    SERVER_STATUS_LOW_SCORE => 'SERVER_STATUS_LOW_SCORE',
    SERVER_STATUS_IN_DNS => 'SERVER_STATUS_IN_DNS',
};
use constant {
    ENTITY_TYPE_UNSPECIFIED => 'ENTITY_TYPE_UNSPECIFIED',
    ENTITY_TYPE_USER => 'ENTITY_TYPE_USER',
    ENTITY_TYPE_SERVER => 'ENTITY_TYPE_SERVER',
};
use constant {
    NETSPEED_LIMIT_UNSPECIFIED => 'NETSPEED_LIMIT_UNSPECIFIED',
    NETSPEED_LIMIT_NONE => 'NETSPEED_LIMIT_NONE',
    NETSPEED_LIMIT_RAMP => 'NETSPEED_LIMIT_RAMP',
    NETSPEED_LIMIT_PREFIX_BUDGET => 'NETSPEED_LIMIT_PREFIX_BUDGET',
    NETSPEED_LIMIT_PHASE_IN => 'NETSPEED_LIMIT_PHASE_IN',
};

=encoding utf8

=head1 NAME

NP::CAPI::Search - ConnectRPC client for SearchService

=head1 SYNOPSIS

    use NP::CAPI::Search qw(search search_entities);
    # Search dispatches a query across accounts, users, servers, and monitors.
    # The query is interpreted by prefix/shape: an IP address searches
    # servers/monitors by IP; a CIDR block (IPv4 /16 or longer, IPv6 /32 or
    # longer; a wider prefix is InvalidArgument) searches servers/monitors
    # with an IP in the block; "id:N" looks up an account by numeric ID;
    # "monitors:" lists accounts that have monitors; "zone:NAME" lists
    # accounts with servers in that zone; anything else is a pattern search
    # across account/user/server/monitor fields.
    # Authentication: Required via session middleware.
    # Authorization: Any staff role (support_staff, vendor_admin, or monitor_admin).
    my $result = search(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        query => $query,
        include_deleted => $include_deleted,
    );

    # SearchEntities returns bounded matches for a single entity type.
    # User searches require support_staff. Server searches allow any staff role.
    my $result = search_entities(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        entity => $entity,
        query => $query,
        limit => $limit,
    );


=head1 DESCRIPTION

Auto-generated ConnectRPC client for ntppool.search.v1.SearchService.

This module provides Perl wrappers for calling SearchService RPC methods
over HTTP using the ConnectRPC protocol.

=head1 RESPONSE FORMAT

All methods return a hashref with the following structure:

=over 4

=item * B<code> (int)

HTTP status code (e.g., 200 for success, 401 for unauthenticated, 403 for permission denied, 500 for internal errors).

=item * B<status_line> (string)

HTTP status text (e.g., "200 OK", "401 Unauthorized").

=item * B<connect_code> (string or undef)

ConnectRPC error code if the request failed. Possible values include:

    - unauthenticated: No valid authentication provided
    - permission_denied: User lacks required permissions
    - invalid_argument: Request validation failed
    - not_found: Requested resource not found
    - internal: Server-side error occurred
    - unavailable: Service temporarily unavailable

Will be C<undef> for successful requests.

=item * B<data> (hashref or undef)

Response data on success. Contains method-specific fields with the actual response payload.
The structure and available fields vary by method - see each method's documentation below for
the complete list of response fields, their types, and descriptions.

Will be C<undef> if an error occurred.

=item * B<error> (string or undef)

Human-readable error message if the request failed. Will be C<undef> for successful requests.

=item * B<trace_id> (string)

OpenTelemetry trace ID for request tracing and debugging. Include this when reporting issues.

=back

=head2 Error Handling Example

    my $result = some_method(...);

    if ($result->{error}) {
        warn "Request failed: $result->{error}";
        warn "ConnectRPC code: $result->{connect_code}" if $result->{connect_code};
        warn "Trace ID: $result->{trace_id}";
        return;
    }

    # Success - use $result->{data}
    my $data = $result->{data};

=head1 METHODS


=head2 search

Search dispatches a query across accounts, users, servers, and monitors.
The query is interpreted by prefix/shape: an IP address searches
servers/monitors by IP; a CIDR block (IPv4 /16 or longer, IPv6 /32 or
longer; a wider prefix is InvalidArgument) searches servers/monitors
with an IP in the block; "id:N" looks up an account by numeric ID;
"monitors:" lists accounts that have monitors; "zone:NAME" lists
accounts with servers in that zone; anything else is a pattern search
across account/user/server/monitor fields.
Authentication: Required via session middleware.
Authorization: Any staff role (support_staff, vendor_admin, or monitor_admin).

B<Arguments:>

    my $result = search(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        query => $value,       # string - query is the raw search string (IP, CIDR block, "id:N", "monitors:",
        #   "zone:NAME", "asn:N" (also "asn:AS64496"), or a free-text pattern).
        #   Required, must be non-empty after trimming. A malformed "asn:" number
        #   is InvalidArgument.
        include_deleted => $value,       # bool - include_deleted includes servers/monitors that have a deletion_on set.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            accounts => [
            {
                id_token => ...,  # string - id_token is the account's public identifier token. It is empty for
                #   the entry named "(no account)", which holds the matched servers and
                #   monitors that have no account.
                name => ...,  # string
                users => ...,  # hashref (User)
                servers => ...,  # hashref (Server)
                monitors => ...,  # hashref (Monitor)
            },
            # ... more items
        ],  # arrayref[hashref (Account)] - accounts is the list of matched accounts with their nested users,
            #   servers, and monitors. Empty (not an error) when nothing matches.
            filter_context => {
                search_type => ...,  # string - search_type is one of "monitors", "zone", "cidr", "pattern", "ip", "id",
                #   "asn".
                zone_name => ...,  # string - zone_name is the zone searched, set only when search_type is "zone".
                show_monitors_only => ...,  # bool - show_monitors_only hints the UI to highlight the monitors section.
                show_zone_servers_only => ...,  # bool - show_zone_servers_only hints the UI to highlight servers in zone_name.
            },  # hashref (FilterContext) - filter_context provides UI hints for "monitors:"/"zone:"/CIDR searches
            #   (e.g. which section to highlight). Absent for other query types.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<accounts> (arrayref[hashref (Account)])

accounts is the list of matched accounts with their nested users,
servers, and monitors. Empty (not an error) when nothing matches.


=item * B<filter_context> (hashref (FilterContext))

filter_context provides UI hints for "monitors:"/"zone:"/CIDR searches
(e.g. which section to highlight). Absent for other query types.


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = search(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        query => $query,
        include_deleted => $include_deleted,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub search {
    my $validation_error = validate_key_value_args('search', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'query'} = delete $args{'query'} if exists $args{'query'};
    $request{'include_deleted'} = delete $args{'include_deleted'} if exists $args{'include_deleted'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        include_deleted => 1,
    });

    return connect_rpc(
        service     => 'ntppool.search.v1.SearchService',
        method      => 'Search',
        request     => $request,
        http_method => 'GET',  # Side-effect free, use GET
        %args  # Pass through auth, account, context
    );
}


=head2 search_entities

SearchEntities returns bounded matches for a single entity type.
User searches require support_staff. Server searches allow any staff role.

B<Arguments:>

    my $result = search_entities(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        entity => $value,       # string (enum: EntityType)
        query => $value,       # string - Literal case-insensitive substring. An exact hostname suppresses partial matches.
        limit => $value,       # int - Defaults to 25, with a maximum of 50.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            users => [
            {
                id_token => ...,  # string
                name => ...,  # string
                username => ...,  # string
                email => ...,  # string
                accounts => ...,  # hashref (UserAccountSummary)
            },
            # ... more items
        ],  # arrayref[hashref (UserMatch)]
            servers => [
            {
                id => ...,  # int - id is the database ID of the server
                ip => ...,  # string - ip is the IP address (IPv4 or IPv6)
                hostname => ...,  # string - hostname is the DNS hostname (may be empty)
                ip_version => ...,  # int - ip_version is 4 or 6
                url => ...,  # string - url is the relative URL to the server scores page (e.g., "/scores/192.0.2.1")
                account => ...,  # hashref (AccountInfo) - account contains account information (conditionally included)
                #   Included if: account.public_profile=true OR authenticated user owns server OR user is staff
                zones => ...,  # hashref (ZoneReference) - zones this server is assigned to (excludes root '.' zone)
                stratum => ...,  # int - stratum is the NTP stratum level
                in_pool => ...,  # bool - in_pool is the staff kill switch: false means staff disabled the
                #   server. It doesn't tell whether DNS serves the server; use status
                #   for that.
                score_raw => ...,  # number - score_raw is the current raw score
                netspeed => ...,  # int - netspeed is the DNS weight in Kbit/s. 0 means monitoring only. For
                #   support_staff it is the published weight, which the netspeed
                #   controller can hold below netspeed_target; for everyone else it is
                #   the owner's target.
                user_urls => ...,  # string - user_urls are user-provided traffic/stats URLs
                verification => ...,  # hashref (ServerVerification) - verification contains verification status
                deletion_on => ...,  # string - deletion_on is when the server is/was scheduled for deletion (ISO 8601)
                #   Empty if not scheduled for deletion
                deleted => ...,  # bool - deleted is true once deletion_on has passed (deletion_on <= today, UTC)
                history_hidden => ...,  # bool - history_hidden is true once the server has been deleted for more than
                #   30 days. Clients should hide score history and graphs.
                netspeed_options => ...,  # hashref (NetspeedOption) - netspeed_options are the netspeed settings this server can be set to,
                #   ascending. Set only when the caller can edit the server (GetServer with
                #   require_edit_permission, GetAccountServers by id_token, UpdateServer).
                score_updated_at => ...,  # hashref (Timestamp) - score_updated_at is set by GetServer when the server has a recorded score.
                status => ...,  # string (enum: ServerStatus) - status is whether DNS serves the server, and if not, why.
                netspeed_target => ...,  # int - netspeed_target is the maximum netspeed in Kbit/s, set by the owner.
                #   Set only for support_staff callers, with netspeed_limit and
                #   netspeed_ramp; other callers see the target in netspeed.
                netspeed_limit => ...,  # string (enum: NetspeedLimit) - netspeed_limit is why the published netspeed, or netspeed_simulated
                #   when set, is below netspeed_target. Set only for support_staff callers.
                netspeed_ramp => ...,  # string - netspeed_ramp is the kind of the server's current ramp: "new", "slow",
                #   "recovery" or "increase", or empty without one. Set only for
                #   support_staff callers.
                netspeed_simulated => ...,  # int - netspeed_simulated is the weight the netspeed controller calculated in
                #   observe mode, which it doesn't publish: what apply mode would publish.
                #   Set only for support_staff callers, and only while it differs from
                #   netspeed. netspeed_limit is then why this weight is below
                #   netspeed_target.
                asn => ...,  # hashref (ASN) - asn is the ASN of the server's IP; absent when unknown. Public pages
                #   don't show it.
            },
            # ... more items
        ],  # arrayref[hashref (Server)] - Server summaries include hostname, score, pool and deletion state, zones,
            #   the scores URL, and the owning account token when known.
            truncated => ...,  # bool
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<users> (arrayref[hashref (UserMatch)])


=item * B<servers> (arrayref[hashref (Server)])

Server summaries include hostname, score, pool and deletion state, zones,
the scores URL, and the owning account token when known.


=item * B<truncated> (bool)


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = search_entities(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        entity => $entity,
        query => $query,
        limit => $limit,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub search_entities {
    my $validation_error = validate_key_value_args('search_entities', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'entity'} = delete $args{'entity'} if exists $args{'entity'};
    $request{'query'} = delete $args{'query'} if exists $args{'query'};
    $request{'limit'} = delete $args{'limit'} if exists $args{'limit'};

    return connect_rpc(
        service     => 'ntppool.search.v1.SearchService',
        method      => 'SearchEntities',
        request     => \%request,
        http_method => 'GET',  # Side-effect free, use GET
        %args  # Pass through auth, account, context
    );
}



1;

__END__

=head1 GENERATED

This module was auto-generated by protoc-gen-perl-capi from ntppool/search/v1/search.proto.

DO NOT EDIT THIS FILE MANUALLY.

=head1 SEE ALSO

L<NP::CAPI>

=cut
