# GENERATED CODE - DO NOT EDIT
# Generated from: ntppool/server/v1/management.proto
# Generator: protoc-gen-perl-capi v0.1.0

package NP::CAPI::ServerManagement;
use strict;
use warnings;
use NP::CAPI qw(connect_rpc);
use NP::CAPI::Util qw(validate_key_value_args coerce_bools);
use Exporter 'import';

our @EXPORT_OK = qw(
    add_server_precheck
    add_server
    update_server
    delete_server
    start_server_verification
    complete_server_verification
    get_server_verification
    move_server
    SERVER_STATUS_UNSPECIFIED
    SERVER_STATUS_DELETED
    SERVER_STATUS_LEAVING
    SERVER_STATUS_MONITORING_ONLY
    SERVER_STATUS_LOW_SCORE
    SERVER_STATUS_IN_DNS
    NETSPEED_LIMIT_UNSPECIFIED
    NETSPEED_LIMIT_NONE
    NETSPEED_LIMIT_RAMP
    NETSPEED_LIMIT_PREFIX_BUDGET
    NETSPEED_LIMIT_PHASE_IN
    ADD_SERVER_OUTCOME_UNSPECIFIED
    ADD_SERVER_OUTCOME_ADDED
    ADD_SERVER_OUTCOME_NEEDS_ZONE
    ADD_SERVER_OUTCOME_CHECK_EXPIRED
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
    NETSPEED_LIMIT_UNSPECIFIED => 'NETSPEED_LIMIT_UNSPECIFIED',
    NETSPEED_LIMIT_NONE => 'NETSPEED_LIMIT_NONE',
    NETSPEED_LIMIT_RAMP => 'NETSPEED_LIMIT_RAMP',
    NETSPEED_LIMIT_PREFIX_BUDGET => 'NETSPEED_LIMIT_PREFIX_BUDGET',
    NETSPEED_LIMIT_PHASE_IN => 'NETSPEED_LIMIT_PHASE_IN',
};
use constant {
    ADD_SERVER_OUTCOME_UNSPECIFIED => 'ADD_SERVER_OUTCOME_UNSPECIFIED',
    ADD_SERVER_OUTCOME_ADDED => 'ADD_SERVER_OUTCOME_ADDED',
    ADD_SERVER_OUTCOME_NEEDS_ZONE => 'ADD_SERVER_OUTCOME_NEEDS_ZONE',
    ADD_SERVER_OUTCOME_CHECK_EXPIRED => 'ADD_SERVER_OUTCOME_CHECK_EXPIRED',
};

=encoding utf8

=head1 NAME

NP::CAPI::ServerManagement - ConnectRPC client for ServerManagementService

=head1 SYNOPSIS

    use NP::CAPI::ServerManagement qw(add_server_precheck add_server update_server delete_server start_server_verification complete_server_verification get_server_verification move_server);
    # AddServerPrecheck validates multiple server IPs and returns results for each
    # Accepts unlimited inputs. Cheap checks (format, public address, already
    # registered) run for every resolved IP; the NTP check then runs on the
    # remaining IPs a few at a time until 6 have passed or the check budget runs
    # out. IPs that were not checked are returned with not_checked set.
    # Authentication: Required via session middleware
    # Authorization: a member of the selected account, or support_staff
    my $result = add_server_precheck(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        inputs => $inputs,
        prefer_ips => $prefer_ips,
    );

    # AddServer adds multiple servers to an account (all-or-nothing transaction)
    # Accepts unlimited servers; processes first 6 NEW servers only
    # With a valid precheck token the stored precheck results are used. If a
    # server needs a zone, nothing is added and the token is kept. With a
    # missing, expired or used token nothing is added; the response carries a
    # fresh precheck and a new token (outcome CHECK_EXPIRED).
    # Authentication: Required via session middleware
    # Authorization: a member of the selected account, or support_staff
    # Requires can_add_servers (fewer than 2 unverified servers or an account
    # that allows unverified servers); otherwise
    # PERMISSION_DENIED and nothing is added
    my $result = add_server(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        servers => $servers,
        precheck_token => $precheck_token,
        batch_comment => $batch_comment,
        input => $input,
    );

    # UpdateServer updates server configuration
    # Authentication: Required via session middleware
    # Authorization: a member of the selected account for its servers, or
    # support_staff for any server. Only support_staff may set zones.
    my $result = update_server(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        ip => $ip,
        hostname => $hostname,
        netspeed => $netspeed,
        in_pool => $in_pool,
        zones => $zones,
    );

    # DeleteServer schedules or cancels server deletion
    # Authentication: Required via session middleware
    # Authorization: a member of the selected account for its servers, or
    # support_staff for any server
    # Cancellation requires can_add_servers permission (verified servers in account)
    my $result = delete_server(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        ip => $ip,
        deletion_date => $deletion_date,
        cancel => $cancel,
    );

    # StartServerVerification initiates the verification process
    # Not implemented: returns UNIMPLEMENTED
    my $result = start_server_verification(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        ip => $ip,
    );

    # CompleteServerVerification marks a server verification as complete
    # after the user confirms ownership via the verification link.
    # Authentication: Required via session middleware
    # Authorization: the server is in the selected account, and the user is a
    # member of that account or support_staff
    my $result = complete_server_verification(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        token => $token,
    );

    # GetServerVerification looks up a verification by token (read-only)
    # Returns server data and verification status for the confirmation page.
    # Authentication: Required via session middleware
    # Authorization: None required (account context not required for lookup)
    my $result = get_server_verification(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        token => $token,
    );

    # MoveServer moves one or more servers to a different account
    # Authentication: Required via session middleware
    # Authorization: the user must be a member of both the source and the
    # target account, or support_staff. No account needs to be selected in
    # the session.
    my $result = move_server(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        server_ips => $server_ips,
        target_account_id_token => $target_account_id_token,
        source_account_id_token => $source_account_id_token,
    );


=head1 DESCRIPTION

Auto-generated ConnectRPC client for ntppool.server.v1.ServerManagementService.

This module provides Perl wrappers for calling ServerManagementService RPC methods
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


=head2 add_server_precheck

AddServerPrecheck validates multiple server IPs and returns results for each
Accepts unlimited inputs. Cheap checks (format, public address, already
registered) run for every resolved IP; the NTP check then runs on the
remaining IPs a few at a time until 6 have passed or the check budget runs
out. IPs that were not checked are returned with not_checked set.
Authentication: Required via session middleware
Authorization: a member of the selected account, or support_staff

B<Arguments:>

    my $result = add_server_precheck(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        inputs => $value,       # arrayref[string] - inputs can be hostnames OR IP addresses (unlimited input)
        #   Go API will detect type and perform DNS lookup for hostnames
        #   Multiple IPs may result from a single hostname input
        #
        #   DNS SECURITY (DNS rebinding protection):
        #   - All DNS resolution occurs in Go API (client cannot control DNS responses)
        #   - Hostname-to-IP mapping is captured and stored in precheck token
        #   - AddServer validates IP matches the hostname from precheck token
        #   - 30-minute token expiry limits window for DNS changes between precheck and add
        #   - Internal domains (.local, .cluster) are blocked to prevent information leakage
        prefer_ips => $value,       # arrayref[string] - prefer_ips are checked first, in the order given, ahead of the other
        #   resolved IPs. A preferred IP only moves up in the check order; it goes
        #   through every check like any other IP. Preferred IPs that are not among
        #   the resolved IPs are ignored.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            results => [
            {
                ip => ...,  # string - ip is the IP address that was validated
                valid => ...,  # bool - valid indicates if this IP passed validation
                error => ...,  # string - Error information (only if invalid)
                already_exists => ...,  # bool - Already-exists flags
                already_exists_same_account => ...,  # bool
                already_exists_other_account => ...,  # bool
                ip_version => ...,  # string - Server information (only if valid and not exists)
                stratum => ...,  # int - NTP check results
                ntp_error => ...,  # string
                zones => ...,  # hashref (ZoneReference) - Zone assignment (using existing ZoneReference type)
                detected_country => ...,  # string - detected_country from GeoIP (empty if GeoIP failed)
                hostname => ...,  # string - hostname if input was a hostname (empty if direct IP input)
                #   Multiple IPs may share the same hostname if DNS returned multiple addresses
                original_input => ...,  # string - original_input is what the user originally entered (for grouping results in UI)
                #   This allows grouping results by the input that generated them
                not_checked => ...,  # bool - not_checked is true when the NTP check did not run for this IP because 6
                #   servers had already passed or the check budget ran out. valid is false
                #   and error says why. It is not a failure of the server itself.
                needs_zone => ...,  # bool - needs_zone is set by AddServer (outcome NEEDS_ZONE) on a passed server
                #   that has no zones and no valid fallback_zone in the request.
                asn => ...,  # hashref (ASN) - asn is the ASN geoipapi gave for the IP; absent when unknown. AddServer
                #   stores it on the server.
            },
            # ... more items
        ],  # arrayref[hashref (ServerPrecheckResult)] - results contains validation results for each IP
            precheck_token => ...,  # string - precheck_token is valid for 30 minutes and covers all IPs in this validation
            #   Can be used in AddServer to skip re-validation (if token not expired)
            servers_skipped => ...,  # int - servers_skipped is count of servers not processed due to 6-server limit
            already_exists_count => ...,  # int - already_exists_count is count of servers already in system (not processed)
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<results> (arrayref[hashref (ServerPrecheckResult)])

results contains validation results for each IP


=item * B<precheck_token> (string)

precheck_token is valid for 30 minutes and covers all IPs in this validation
Can be used in AddServer to skip re-validation (if token not expired)


=item * B<servers_skipped> (int)

servers_skipped is count of servers not processed due to 6-server limit


=item * B<already_exists_count> (int)

already_exists_count is count of servers already in system (not processed)


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = add_server_precheck(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        inputs => $inputs,
        prefer_ips => $prefer_ips,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub add_server_precheck {
    my $validation_error = validate_key_value_args('add_server_precheck', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'inputs'} = delete $args{'inputs'} if exists $args{'inputs'};
    $request{'prefer_ips'} = delete $args{'prefer_ips'} if exists $args{'prefer_ips'};

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'AddServerPrecheck',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 add_server

AddServer adds multiple servers to an account (all-or-nothing transaction)
Accepts unlimited servers; processes first 6 NEW servers only
With a valid precheck token the stored precheck results are used. If a
server needs a zone, nothing is added and the token is kept. With a
missing, expired or used token nothing is added; the response carries a
fresh precheck and a new token (outcome CHECK_EXPIRED).
Authentication: Required via session middleware
Authorization: a member of the selected account, or support_staff
Requires can_add_servers (fewer than 2 unverified servers or an account
that allows unverified servers); otherwise
PERMISSION_DENIED and nothing is added

B<Arguments:>

    my $result = add_server(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        servers => $value,       # arrayref[hashref (ServerToAdd)] - servers is the list of servers to add (unlimited input, max 6 processed)
        precheck_token => $value,       # string - precheck_token is the token from AddServerPrecheck (expires after 30
        #   minutes, single use). If it is missing, expired or used, nothing is added:
        #   AddServer runs a fresh precheck (using input, with the request's server
        #   IPs as prefer_ips) and returns it with a new token, outcome CHECK_EXPIRED.
        batch_comment => $value,       # string - batch_comment applies to all servers (sent to notifications)
        input => $value,       # string - input is the hostname or IP the operator entered. Used for the fresh
        #   precheck when the token is missing or expired. Required (invalid_argument
        #   otherwise) when there is no precheck_token.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            results => [
            {
                ip => ...,  # string
                success => ...,  # bool
                error => ...,  # string
                server => ...,  # hashref (Server)
                deletion_cancelled => ...,  # bool - deletion_cancelled is true when the server was already registered to
                #   this account and scheduled for deletion, and AddServer cancelled the
                #   deletion instead of adding it: the server keeps its verification,
                #   netspeed, zones and history. The "server added" email lists it only
                #   when the request has a batch_comment.
                #   success is true and server holds the kept server. Only set in a
                #   committed result; false for a server that was added or restored.
            },
            # ... more items
        ],  # arrayref[hashref (ServerAddResult)] - results has one result per requested server, in request order; servers
            #   past the 6-new-server limit get a failed result
            servers_skipped => ...,  # int - servers_skipped is count of servers not processed due to 6-server limit
            outcome => ...,  # string (enum: AddServerOutcome) - outcome says which of the three cases this response is.
            precheck_results => [
            {
                ip => ...,  # string - ip is the IP address that was validated
                valid => ...,  # bool - valid indicates if this IP passed validation
                error => ...,  # string - Error information (only if invalid)
                already_exists => ...,  # bool - Already-exists flags
                already_exists_same_account => ...,  # bool
                already_exists_other_account => ...,  # bool
                ip_version => ...,  # string - Server information (only if valid and not exists)
                stratum => ...,  # int - NTP check results
                ntp_error => ...,  # string
                zones => ...,  # hashref (ZoneReference) - Zone assignment (using existing ZoneReference type)
                detected_country => ...,  # string - detected_country from GeoIP (empty if GeoIP failed)
                hostname => ...,  # string - hostname if input was a hostname (empty if direct IP input)
                #   Multiple IPs may share the same hostname if DNS returned multiple addresses
                original_input => ...,  # string - original_input is what the user originally entered (for grouping results in UI)
                #   This allows grouping results by the input that generated them
                not_checked => ...,  # bool - not_checked is true when the NTP check did not run for this IP because 6
                #   servers had already passed or the check budget ran out. valid is false
                #   and error says why. It is not a failure of the server itself.
                needs_zone => ...,  # bool - needs_zone is set by AddServer (outcome NEEDS_ZONE) on a passed server
                #   that has no zones and no valid fallback_zone in the request.
                asn => ...,  # hashref (ASN) - asn is the ASN geoipapi gave for the IP; absent when unknown. AddServer
                #   stores it on the server.
            },
            # ... more items
        ],  # arrayref[hashref (ServerPrecheckResult)] - precheck_results is set for NEEDS_ZONE (the stored results, with
            #   needs_zone flagged) and CHECK_EXPIRED (the fresh results).
            precheck_token => ...,  # string - precheck_token is set for NEEDS_ZONE (the same token, still valid) and
            #   CHECK_EXPIRED (a new token).
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<results> (arrayref[hashref (ServerAddResult)])

results has one result per requested server, in request order; servers
past the 6-new-server limit get a failed result


=item * B<servers_skipped> (int)

servers_skipped is count of servers not processed due to 6-server limit


=item * B<outcome> (string (enum: AddServerOutcome))

outcome says which of the three cases this response is.


=item * B<precheck_results> (arrayref[hashref (ServerPrecheckResult)])

precheck_results is set for NEEDS_ZONE (the stored results, with
needs_zone flagged) and CHECK_EXPIRED (the fresh results).


=item * B<precheck_token> (string)

precheck_token is set for NEEDS_ZONE (the same token, still valid) and
CHECK_EXPIRED (a new token).


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = add_server(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        servers => $servers,
        precheck_token => $precheck_token,
        batch_comment => $batch_comment,
        input => $input,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub add_server {
    my $validation_error = validate_key_value_args('add_server', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'servers'} = delete $args{'servers'} if exists $args{'servers'};
    $request{'precheck_token'} = delete $args{'precheck_token'} if exists $args{'precheck_token'};
    $request{'batch_comment'} = delete $args{'batch_comment'} if exists $args{'batch_comment'};
    $request{'input'} = delete $args{'input'} if exists $args{'input'};

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'AddServer',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 update_server

UpdateServer updates server configuration
Authentication: Required via session middleware
Authorization: a member of the selected account for its servers, or
support_staff for any server. Only support_staff may set zones.

B<Arguments:>

    my $result = update_server(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        ip => $value,       # string
        hostname => $value,       # string - Fields to update (only provided fields are updated)
        netspeed => $value,       # int - netspeed in Kbit/s: one of the settings in Server.netspeed_options, or
        #   the server's current value. Increasing it requires a verified server. A
        #   change from 10 Mbit (10000) or more to below it removes the server from
        #   the global "@" zone; a change back adds it.
        in_pool => $value,       # bool - in_pool is the staff kill switch: false keeps the server out of DNS
        #   whatever its netspeed and score (support_staff only).
        zones => $value,       # arrayref[string] - zones replaces the server's zones, "@" included, after the netspeed
        #   rule above (support_staff only). Leaving "." out doesn't remove the server
        #   from it.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            success => ...,  # bool
            server => {
                id => ...,  # int - id is the database ID of the server
                ip => ...,  # string - ip is the IP address (IPv4 or IPv6)
                hostname => ...,  # string - hostname is the DNS hostname (may be empty)
                ip_version => ...,  # int - ip_version is 4 or 6
                url => ...,  # string - url is the relative URL to the server scores page (e.g., "/scores/192.0.2.1")
                account => ...,  # hashref (AccountInfo) - account contains account information (conditionally included)
                #   Included if: account.public_profile=true OR authenticated user owns server OR user is staff
                zones => ...,  # arrayref[hashref (ZoneReference)] - zones this server is assigned to (excludes root '.' zone)
                stratum => ...,  # int - stratum is the NTP stratum level
                in_pool => ...,  # bool - in_pool is the staff kill switch: false means staff disabled the
                #   server. It doesn't tell whether DNS serves the server; use status
                #   for that.
                score_raw => ...,  # number - score_raw is the current raw score
                netspeed => ...,  # int - netspeed is the DNS weight in Kbit/s. 0 means monitoring only. For
                #   support_staff it is the published weight, which the netspeed
                #   controller can hold below netspeed_target; for everyone else it is
                #   the owner's target.
                user_urls => ...,  # arrayref[string] - user_urls are user-provided traffic/stats URLs
                verification => ...,  # hashref (ServerVerification) - verification contains verification status
                deletion_on => ...,  # string - deletion_on is when the server is/was scheduled for deletion (ISO 8601)
                #   Empty if not scheduled for deletion
                deleted => ...,  # bool - deleted is true once deletion_on has passed (deletion_on <= today, UTC)
                history_hidden => ...,  # bool - history_hidden is true once the server has been deleted for more than
                #   30 days. Clients should hide score history and graphs.
                netspeed_options => ...,  # arrayref[hashref (NetspeedOption)] - netspeed_options are the netspeed settings this server can be set to,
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
            },  # hashref (Server)
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<success> (bool)


=item * B<server> (hashref (Server))


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = update_server(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        ip => $ip,
        hostname => $hostname,
        netspeed => $netspeed,
        in_pool => $in_pool,
        zones => $zones,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub update_server {
    my $validation_error = validate_key_value_args('update_server', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'ip'} = delete $args{'ip'} if exists $args{'ip'};
    $request{'hostname'} = delete $args{'hostname'} if exists $args{'hostname'};
    $request{'netspeed'} = delete $args{'netspeed'} if exists $args{'netspeed'};
    $request{'in_pool'} = delete $args{'in_pool'} if exists $args{'in_pool'};
    $request{'zones'} = delete $args{'zones'} if exists $args{'zones'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        in_pool => 1,
    });

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'UpdateServer',
        request     => $request,
        %args  # Pass through auth, account, context
    );
}


=head2 delete_server

DeleteServer schedules or cancels server deletion
Authentication: Required via session middleware
Authorization: a member of the selected account for its servers, or
support_staff for any server
Cancellation requires can_add_servers permission (verified servers in account)

B<Arguments:>

    my $result = delete_server(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        ip => $value,       # string
        deletion_date => $value,       # string - deletion_date is the date when the server should be deleted (YYYY-MM-DD format)
        #   Must be a future date. Required unless cancel = true.
        cancel => $value,       # bool - cancel clears any scheduled deletion (sets deletion_on = NULL)
        #   If true, deletion_date is ignored
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            success => ...,  # bool
            deletion_on => ...,  # string
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = delete_server(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        ip => $ip,
        deletion_date => $deletion_date,
        cancel => $cancel,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub delete_server {
    my $validation_error = validate_key_value_args('delete_server', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'ip'} = delete $args{'ip'} if exists $args{'ip'};
    $request{'deletion_date'} = delete $args{'deletion_date'} if exists $args{'deletion_date'};
    $request{'cancel'} = delete $args{'cancel'} if exists $args{'cancel'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        cancel => 1,
    });

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'DeleteServer',
        request     => $request,
        %args  # Pass through auth, account, context
    );
}


=head2 start_server_verification

StartServerVerification initiates the verification process
Not implemented: returns UNIMPLEMENTED

B<Arguments:>

    my $result = start_server_verification(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        ip => $value,       # string
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            token => ...,  # string
            instructions => ...,  # string
            expires_on => ...,  # string
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = start_server_verification(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        ip => $ip,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub start_server_verification {
    my $validation_error = validate_key_value_args('start_server_verification', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'ip'} = delete $args{'ip'} if exists $args{'ip'};

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'StartServerVerification',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 complete_server_verification

CompleteServerVerification marks a server verification as complete
after the user confirms ownership via the verification link.
Authentication: Required via session middleware
Authorization: the server is in the selected account, and the user is a
member of that account or support_staff

B<Arguments:>

    my $result = complete_server_verification(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        token => $value,       # string - Verification token from the confirmation URL
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            server => {
                id => ...,  # int - id is the database ID of the server
                ip => ...,  # string - ip is the IP address (IPv4 or IPv6)
                hostname => ...,  # string - hostname is the DNS hostname (may be empty)
                ip_version => ...,  # int - ip_version is 4 or 6
                url => ...,  # string - url is the relative URL to the server scores page (e.g., "/scores/192.0.2.1")
                account => ...,  # hashref (AccountInfo) - account contains account information (conditionally included)
                #   Included if: account.public_profile=true OR authenticated user owns server OR user is staff
                zones => ...,  # arrayref[hashref (ZoneReference)] - zones this server is assigned to (excludes root '.' zone)
                stratum => ...,  # int - stratum is the NTP stratum level
                in_pool => ...,  # bool - in_pool is the staff kill switch: false means staff disabled the
                #   server. It doesn't tell whether DNS serves the server; use status
                #   for that.
                score_raw => ...,  # number - score_raw is the current raw score
                netspeed => ...,  # int - netspeed is the DNS weight in Kbit/s. 0 means monitoring only. For
                #   support_staff it is the published weight, which the netspeed
                #   controller can hold below netspeed_target; for everyone else it is
                #   the owner's target.
                user_urls => ...,  # arrayref[string] - user_urls are user-provided traffic/stats URLs
                verification => ...,  # hashref (ServerVerification) - verification contains verification status
                deletion_on => ...,  # string - deletion_on is when the server is/was scheduled for deletion (ISO 8601)
                #   Empty if not scheduled for deletion
                deleted => ...,  # bool - deleted is true once deletion_on has passed (deletion_on <= today, UTC)
                history_hidden => ...,  # bool - history_hidden is true once the server has been deleted for more than
                #   30 days. Clients should hide score history and graphs.
                netspeed_options => ...,  # arrayref[hashref (NetspeedOption)] - netspeed_options are the netspeed settings this server can be set to,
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
            },  # hashref (Server) - The verified server with complete details
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<server> (hashref (Server))

The verified server with complete details


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = complete_server_verification(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        token => $token,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub complete_server_verification {
    my $validation_error = validate_key_value_args('complete_server_verification', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'token'} = delete $args{'token'} if exists $args{'token'};

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'CompleteServerVerification',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 get_server_verification

GetServerVerification looks up a verification by token (read-only)
Returns server data and verification status for the confirmation page.
Authentication: Required via session middleware
Authorization: None required (account context not required for lookup)

B<Arguments:>

    my $result = get_server_verification(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        token => $value,       # string - Verification token from the confirmation URL
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            server => {
                id => ...,  # int - id is the database ID of the server
                ip => ...,  # string - ip is the IP address (IPv4 or IPv6)
                hostname => ...,  # string - hostname is the DNS hostname (may be empty)
                ip_version => ...,  # int - ip_version is 4 or 6
                url => ...,  # string - url is the relative URL to the server scores page (e.g., "/scores/192.0.2.1")
                account => ...,  # hashref (AccountInfo) - account contains account information (conditionally included)
                #   Included if: account.public_profile=true OR authenticated user owns server OR user is staff
                zones => ...,  # arrayref[hashref (ZoneReference)] - zones this server is assigned to (excludes root '.' zone)
                stratum => ...,  # int - stratum is the NTP stratum level
                in_pool => ...,  # bool - in_pool is the staff kill switch: false means staff disabled the
                #   server. It doesn't tell whether DNS serves the server; use status
                #   for that.
                score_raw => ...,  # number - score_raw is the current raw score
                netspeed => ...,  # int - netspeed is the DNS weight in Kbit/s. 0 means monitoring only. For
                #   support_staff it is the published weight, which the netspeed
                #   controller can hold below netspeed_target; for everyone else it is
                #   the owner's target.
                user_urls => ...,  # arrayref[string] - user_urls are user-provided traffic/stats URLs
                verification => ...,  # hashref (ServerVerification) - verification contains verification status
                deletion_on => ...,  # string - deletion_on is when the server is/was scheduled for deletion (ISO 8601)
                #   Empty if not scheduled for deletion
                deleted => ...,  # bool - deleted is true once deletion_on has passed (deletion_on <= today, UTC)
                history_hidden => ...,  # bool - history_hidden is true once the server has been deleted for more than
                #   30 days. Clients should hide score history and graphs.
                netspeed_options => ...,  # arrayref[hashref (NetspeedOption)] - netspeed_options are the netspeed settings this server can be set to,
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
            },  # hashref (Server) - The server being verified with complete details
            already_verified => ...,  # bool - Whether the server is already verified
            #   If true, Perl should redirect to the server's manage page
            token => ...,  # string - Verification token to pass to CompleteServerVerification
            #   Empty if already_verified = true
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<server> (hashref (Server))

The server being verified with complete details


=item * B<already_verified> (bool)

Whether the server is already verified
If true, Perl should redirect to the server's manage page


=item * B<token> (string)

Verification token to pass to CompleteServerVerification
Empty if already_verified = true


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_server_verification(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        token => $token,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub get_server_verification {
    my $validation_error = validate_key_value_args('get_server_verification', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'token'} = delete $args{'token'} if exists $args{'token'};

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'GetServerVerification',
        request     => \%request,
        http_method => 'GET',  # Side-effect free, use GET
        %args  # Pass through auth, account, context
    );
}


=head2 move_server

MoveServer moves one or more servers to a different account
Authentication: Required via session middleware
Authorization: the user must be a member of both the source and the
target account, or support_staff. No account needs to be selected in
the session.

B<Arguments:>

    my $result = move_server(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        server_ips => $value,       # arrayref[string] - server_ips is the list of server IPs to move (required, at least 1)
        target_account_id_token => $value,       # string - target_account_id_token is the destination account (required). The
        #   user must be a member of it, or support_staff.
        source_account_id_token => $value,       # string - source_account_id_token is the account the servers are in
        #   (required). The user must be able to change servers in it: a member,
        #   or support_staff. All the servers are locked and checked against it
        #   first, and if any isn't there (for example because it was moved after
        #   the caller listed it) none of them move.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            results => [
            {
                ip => ...,  # string
                success => ...,  # bool
                error => ...,  # string
            },
            # ... more items
        ],  # arrayref[hashref (ServerMoveResult)] - results has one result per distinct requested IP, in request order,
            #   with the canonical form of the IP (an input that isn't an IP address
            #   as given). The move is all or nothing: either every result succeeded
            #   or none did.
            servers_moved_count => ...,  # int - servers_moved_count is count of successfully moved servers
            servers_failed_count => ...,  # int - servers_failed_count is count of failed moves
            target_account => {
                id_token => ...,  # string - id_token is the public account identifier
                display_name => ...,  # string - display_name is the account name, or the organization name when the
                #   account has no name, or id_token when it has neither
                public_url => ...,  # string - public_url is the URL to the account's public profile page
                public_profile => ...,  # bool - public_profile indicates if the account profile is publicly visible
            },  # hashref (AccountInfo) - target_account is the account the servers were moved to.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<results> (arrayref[hashref (ServerMoveResult)])

results has one result per distinct requested IP, in request order,
with the canonical form of the IP (an input that isn't an IP address
as given). The move is all or nothing: either every result succeeded
or none did.


=item * B<servers_moved_count> (int)

servers_moved_count is count of successfully moved servers


=item * B<servers_failed_count> (int)

servers_failed_count is count of failed moves


=item * B<target_account> (hashref (AccountInfo))

target_account is the account the servers were moved to.


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = move_server(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        server_ips => $server_ips,
        target_account_id_token => $target_account_id_token,
        source_account_id_token => $source_account_id_token,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub move_server {
    my $validation_error = validate_key_value_args('move_server', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'server_ips'} = delete $args{'server_ips'} if exists $args{'server_ips'};
    $request{'target_account_id_token'} = delete $args{'target_account_id_token'} if exists $args{'target_account_id_token'};
    $request{'source_account_id_token'} = delete $args{'source_account_id_token'} if exists $args{'source_account_id_token'};

    return connect_rpc(
        service     => 'ntppool.server.v1.ServerManagementService',
        method      => 'MoveServer',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}



1;

__END__

=head1 GENERATED

This module was auto-generated by protoc-gen-perl-capi from ntppool/server/v1/management.proto.

DO NOT EDIT THIS FILE MANUALLY.

=head1 SEE ALSO

L<NP::CAPI>

=cut
