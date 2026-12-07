# GENERATED CODE - DO NOT EDIT
# Generated from: ntppool/monitor/v1/monitor.proto
# Generator: protoc-gen-perl-capi v0.1.0

package NP::CAPI::Monitor;
use strict;
use warnings;
use NP::CAPI qw(connect_rpc);
use NP::CAPI::Util qw(validate_key_value_args coerce_bools);
use Exporter 'import';

our @EXPORT_OK = qw(
    get_monitor
    list_monitors
    update_monitor_status
    get_monitor_metrics_summary
    get_monitor_defaults
    update_monitor_defaults
    update_monitor_config
);

=encoding utf8

=head1 NAME

NP::CAPI::Monitor - ConnectRPC client for MonitorService

=head1 SYNOPSIS

    use NP::CAPI::Monitor qw(get_monitor list_monitors update_monitor_status get_monitor_metrics_summary get_monitor_defaults update_monitor_defaults update_monitor_config);
    # GetMonitor returns a single monitor by TLS name.
    # Authentication: Required via session middleware (sessions.RequireUser).
    # Authorization: monitor_admin OR the monitor's account member (enforced in SQL).
    my $result = get_monitor(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        name => $name,
    );

    # ListMonitors lists monitors for the authenticated account, or all
    # accounts when all_accounts is set (monitor_admin only).
    # Authentication: Required via session middleware (sessions.RequireUser / RequireAccount).
    my $result = list_monitors(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        all_accounts => $all_accounts,
        ip => $ip,
        hostname => $hostname,
        status => $status,
        limit => $limit,
    );

    # UpdateMonitorStatus sets the status of one or more monitors (identified by
    # id_token, all sharing the given TLS name). Delete is status="deleted".
    # Authentication: Required via session middleware (sessions.RequireUser).
    # Authorization: monitor_admin may set any status; account members may only
    # set "deleted" on monitors they own (enforced in q.UpdateMonitorStatus).
    my $result = update_monitor_status(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        name => $name,
        ids => $ids,
        status => $status,
    );

    # GetMonitorMetricsSummary returns tests-per-minute metrics (1h/24h, with a
    # per-result breakdown and a pre-formatted breakdown string) for monitors by
    # TLS name, for the authenticated account, or across all accounts.
    # Authentication: Required via session middleware (sessions.RequireUser).
    # Authorization: names/account queries are scoped to what the user may see;
    # all_accounts requires monitor_admin.
    my $result = get_monitor_metrics_summary(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        names => $names,
        all_accounts => $all_accounts,
    );

    # GetMonitorDefaults returns the stored default config of each address
    # family: the settings-v4.system and settings-v6.system rows that
    # monitor-api merges each monitor's own config over.
    # Authentication: Required via session middleware (sessions.RequireUser).
    # Authorization: monitor_admin only.
    # FailedPrecondition when the pair of settings rows is missing or ambiguous;
    # reading never creates them.
    my $result = get_monitor_defaults(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
    );

    # UpdateMonitorDefaults changes the managed keys of the default config:
    # otlp_log_level on both settings rows and base_checks on each family's row.
    # Only the submitted fields are compared and changed. Each carries the value
    # the form showed, and a stored value that differs fails the whole request
    # with FailedPrecondition. Other keys are kept as they are. One `monitor`
    # log is written per changed row; a request that changes nothing writes none.
    # Authentication: Required via session middleware (sessions.RequireUser).
    # Authorization: monitor_admin only.
    # InvalidArgument for a malformed or invalid submitted value, FailedPrecondition
    # for a stale one or a missing or ambiguous pair of settings rows.
    my $result = update_monitor_defaults(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        otlp_log_level => $otlp_log_level,
        base_checks_v4_json => $base_checks_v4_json,
        base_checks_v6_json => $base_checks_v6_json,
    );

    # UpdateMonitorConfig sets or clears otlp_log_level on every current address
    # row of one monitor (its TLS name), IPv4 and IPv6 together, like
    # UpdateMonitorStatus. An empty value removes the override so the monitor
    # uses the default. The edit carries the level and row ID each address
    # showed when the form loaded, and a stored value, a row or a set of
    # addresses that differs fails the request with FailedPrecondition. One
    # `monitor` log is written per changed row, with the monitor's account.
    # Authentication: Required via session middleware (sessions.RequireUser).
    # Authorization: monitor_admin only.
    # InvalidArgument for a missing name or edit, an invalid level, or a name of
    # the settings rows (*.system); NotFound for an unknown monitor.
    my $result = update_monitor_config(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        name => $name,
        otlp_log_level => $otlp_log_level,
    );


=head1 DESCRIPTION

Auto-generated ConnectRPC client for ntppool.monitor.v1.MonitorService.

This module provides Perl wrappers for calling MonitorService RPC methods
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


=head2 get_monitor

GetMonitor returns a single monitor by TLS name.
Authentication: Required via session middleware (sessions.RequireUser).
Authorization: monitor_admin OR the monitor's account member (enforced in SQL).

B<Arguments:>

    my $result = get_monitor(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        name => $value,       # string
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            monitor => {
                id => ...,  # int
                id_token => ...,  # string
                name => ...,  # string
                tls_name => ...,  # string
                display_name => ...,  # string
                hostname => ...,  # string
                location => ...,  # string
                status => ...,  # string
                status_color => ...,  # string
                client_version => ...,  # string
                ipv4 => ...,  # hashref (MonitorAddr)
                ipv6 => ...,  # hashref (MonitorAddr)
                is_dualstack => ...,  # bool
                combined_status => ...,  # bool
                combined_last_seen => ...,  # bool
                last_seen_status => ...,  # hashref (LastSeenStatus)
                account => ...,  # hashref (MonitorAccount)
                can_edit => ...,  # bool - server-computed permissions
                can_delete => ...,  # bool
                can_set_status => ...,  # bool
            },  # hashref (Monitor)
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<monitor> (hashref (Monitor))


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_monitor(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        name => $name,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub get_monitor {
    my $validation_error = validate_key_value_args('get_monitor', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'name'} = delete $args{'name'} if exists $args{'name'};

    return connect_rpc(
        service     => 'ntppool.monitor.v1.MonitorService',
        method      => 'GetMonitor',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 list_monitors

ListMonitors lists monitors for the authenticated account, or all
accounts when all_accounts is set (monitor_admin only).
Authentication: Required via session middleware (sessions.RequireUser / RequireAccount).

B<Arguments:>

    my $result = list_monitors(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        all_accounts => $value,       # bool
        ip => $value,       # string - Filters and limit require all_accounts. Filters match a current address
        #   row. The response includes both addresses of each matching monitor.
        hostname => $value,       # string
        status => $value,       # string
        limit => $value,       # int - Maximum number of grouped monitors, between 1 and 50. A filtered request
        #   without a limit defaults to 25.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            monitors => [
            {
                id => ...,  # int
                id_token => ...,  # string
                name => ...,  # string
                tls_name => ...,  # string
                display_name => ...,  # string
                hostname => ...,  # string
                location => ...,  # string
                status => ...,  # string
                status_color => ...,  # string
                client_version => ...,  # string
                ipv4 => ...,  # hashref (MonitorAddr)
                ipv6 => ...,  # hashref (MonitorAddr)
                is_dualstack => ...,  # bool
                combined_status => ...,  # bool
                combined_last_seen => ...,  # bool
                last_seen_status => ...,  # hashref (LastSeenStatus)
                account => ...,  # hashref (MonitorAccount)
                can_edit => ...,  # bool - server-computed permissions
                can_delete => ...,  # bool
                can_set_status => ...,  # bool
            },
            # ... more items
        ],  # arrayref[hashref (Monitor)]
            truncated => ...,  # bool
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<monitors> (arrayref[hashref (Monitor)])


=item * B<truncated> (bool)


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = list_monitors(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        all_accounts => $all_accounts,
        ip => $ip,
        hostname => $hostname,
        status => $status,
        limit => $limit,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub list_monitors {
    my $validation_error = validate_key_value_args('list_monitors', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'all_accounts'} = delete $args{'all_accounts'} if exists $args{'all_accounts'};
    $request{'ip'} = delete $args{'ip'} if exists $args{'ip'};
    $request{'hostname'} = delete $args{'hostname'} if exists $args{'hostname'};
    $request{'status'} = delete $args{'status'} if exists $args{'status'};
    $request{'limit'} = delete $args{'limit'} if exists $args{'limit'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        all_accounts => 1,
    });

    return connect_rpc(
        service     => 'ntppool.monitor.v1.MonitorService',
        method      => 'ListMonitors',
        request     => $request,
        %args  # Pass through auth, account, context
    );
}


=head2 update_monitor_status

UpdateMonitorStatus sets the status of one or more monitors (identified by
id_token, all sharing the given TLS name). Delete is status="deleted".
Authentication: Required via session middleware (sessions.RequireUser).
Authorization: monitor_admin may set any status; account members may only
set "deleted" on monitors they own (enforced in q.UpdateMonitorStatus).

B<Arguments:>

    my $result = update_monitor_status(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        name => $value,       # string
        ids => $value,       # arrayref[string]
        status => $value,       # string
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            deleted => ...,  # bool
            monitor_remains => ...,  # bool - true when the monitor still has an address that isn't deleted, as after
            #   deleting one address of a dual-stack monitor
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = update_monitor_status(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        name => $name,
        ids => $ids,
        status => $status,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub update_monitor_status {
    my $validation_error = validate_key_value_args('update_monitor_status', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'name'} = delete $args{'name'} if exists $args{'name'};
    $request{'ids'} = delete $args{'ids'} if exists $args{'ids'};
    $request{'status'} = delete $args{'status'} if exists $args{'status'};

    return connect_rpc(
        service     => 'ntppool.monitor.v1.MonitorService',
        method      => 'UpdateMonitorStatus',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 get_monitor_metrics_summary

GetMonitorMetricsSummary returns tests-per-minute metrics (1h/24h, with a
per-result breakdown and a pre-formatted breakdown string) for monitors by
TLS name, for the authenticated account, or across all accounts.
Authentication: Required via session middleware (sessions.RequireUser).
Authorization: names/account queries are scoped to what the user may see;
all_accounts requires monitor_admin.

B<Arguments:>

    my $result = get_monitor_metrics_summary(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        names => $value,       # arrayref[string]
        all_accounts => $value,       # bool
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            monitors => {
                key => ...,  # string
                value => ...,  # hashref (MonitorMetrics)
            },  # hashref (MonitorsEntry)
            account_totals => {
                tests_per_minute_1h => ...,  # hashref (MetricsBreakdown)
                tests_per_minute_24h => ...,  # hashref (MetricsBreakdown)
                breakdown_1h => ...,  # string
                breakdown_24h => ...,  # string
            },  # hashref (AccountMetrics)
            accounts => {
                key => ...,  # string
                value => ...,  # hashref (AccountMetrics)
            },  # hashref (AccountsEntry)
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<monitors> (hashref (MonitorsEntry))


=item * B<account_totals> (hashref (AccountMetrics))


=item * B<accounts> (hashref (AccountsEntry))


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_monitor_metrics_summary(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        names => $names,
        all_accounts => $all_accounts,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub get_monitor_metrics_summary {
    my $validation_error = validate_key_value_args('get_monitor_metrics_summary', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'names'} = delete $args{'names'} if exists $args{'names'};
    $request{'all_accounts'} = delete $args{'all_accounts'} if exists $args{'all_accounts'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        all_accounts => 1,
    });

    return connect_rpc(
        service     => 'ntppool.monitor.v1.MonitorService',
        method      => 'GetMonitorMetricsSummary',
        request     => $request,
        %args  # Pass through auth, account, context
    );
}


=head2 get_monitor_defaults

GetMonitorDefaults returns the stored default config of each address
family: the settings-v4.system and settings-v6.system rows that
monitor-api merges each monitor's own config over.
Authentication: Required via session middleware (sessions.RequireUser).
Authorization: monitor_admin only.
FailedPrecondition when the pair of settings rows is missing or ambiguous;
reading never creates them.

B<Arguments:>

    my $result = get_monitor_defaults(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            ipv4 => {
                row_id => ...,  # int - The settings row's ID.
                otlp_log_level => ...,  # string - The stored otlp_log_level exactly as stored; empty when unset.
                base_checks_json => ...,  # string - The stored base_checks value as JSON text. It is the empty string only
                #   when the key is absent; a stored JSON null is "null". A value of an
                #   unexpected shape is returned as stored so a form can show and repair it.
                samples => ...,  # int - The stored samples count, read-only; 0 when unset.
            },  # hashref (MonitorFamilyDefaults)
            ipv6 => {
                row_id => ...,  # int - The settings row's ID.
                otlp_log_level => ...,  # string - The stored otlp_log_level exactly as stored; empty when unset.
                base_checks_json => ...,  # string - The stored base_checks value as JSON text. It is the empty string only
                #   when the key is absent; a stored JSON null is "null". A value of an
                #   unexpected shape is returned as stored so a form can show and repair it.
                samples => ...,  # int - The stored samples count, read-only; 0 when unset.
            },  # hashref (MonitorFamilyDefaults)
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<ipv4> (hashref (MonitorFamilyDefaults))


=item * B<ipv6> (hashref (MonitorFamilyDefaults))


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_monitor_defaults(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub get_monitor_defaults {
    my $validation_error = validate_key_value_args('get_monitor_defaults', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();

    return connect_rpc(
        service     => 'ntppool.monitor.v1.MonitorService',
        method      => 'GetMonitorDefaults',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 update_monitor_defaults

UpdateMonitorDefaults changes the managed keys of the default config:
otlp_log_level on both settings rows and base_checks on each family's row.
Only the submitted fields are compared and changed. Each carries the value
the form showed, and a stored value that differs fails the whole request
with FailedPrecondition. Other keys are kept as they are. One `monitor`
log is written per changed row; a request that changes nothing writes none.
Authentication: Required via session middleware (sessions.RequireUser).
Authorization: monitor_admin only.
InvalidArgument for a malformed or invalid submitted value, FailedPrecondition
for a stale one or a missing or ambiguous pair of settings rows.

B<Arguments:>

    my $result = update_monitor_defaults(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        otlp_log_level => $value,       # hashref (MonitorLevelEdit)
        base_checks_v4_json => $value,       # hashref (MonitorChecksEdit)
        base_checks_v6_json => $value,       # hashref (MonitorChecksEdit)
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = update_monitor_defaults(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        otlp_log_level => $otlp_log_level,
        base_checks_v4_json => $base_checks_v4_json,
        base_checks_v6_json => $base_checks_v6_json,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub update_monitor_defaults {
    my $validation_error = validate_key_value_args('update_monitor_defaults', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'otlp_log_level'} = delete $args{'otlp_log_level'} if exists $args{'otlp_log_level'};
    $request{'base_checks_v4_json'} = delete $args{'base_checks_v4_json'} if exists $args{'base_checks_v4_json'};
    $request{'base_checks_v6_json'} = delete $args{'base_checks_v6_json'} if exists $args{'base_checks_v6_json'};

    return connect_rpc(
        service     => 'ntppool.monitor.v1.MonitorService',
        method      => 'UpdateMonitorDefaults',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 update_monitor_config

UpdateMonitorConfig sets or clears otlp_log_level on every current address
row of one monitor (its TLS name), IPv4 and IPv6 together, like
UpdateMonitorStatus. An empty value removes the override so the monitor
uses the default. The edit carries the level and row ID each address
showed when the form loaded, and a stored value, a row or a set of
addresses that differs fails the request with FailedPrecondition. One
`monitor` log is written per changed row, with the monitor's account.
Authentication: Required via session middleware (sessions.RequireUser).
Authorization: monitor_admin only.
InvalidArgument for a missing name or edit, an invalid level, or a name of
the settings rows (*.system); NotFound for an unknown monitor.

B<Arguments:>

    my $result = update_monitor_config(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        name => $value,       # string - The monitor's TLS name.
        otlp_log_level => $value,       # hashref (MonitorLevelEdit) - Required. An expectation is set for each address family the monitor had
        #   when the form loaded, and only for those.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = update_monitor_config(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        name => $name,
        otlp_log_level => $otlp_log_level,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub update_monitor_config {
    my $validation_error = validate_key_value_args('update_monitor_config', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'name'} = delete $args{'name'} if exists $args{'name'};
    $request{'otlp_log_level'} = delete $args{'otlp_log_level'} if exists $args{'otlp_log_level'};

    return connect_rpc(
        service     => 'ntppool.monitor.v1.MonitorService',
        method      => 'UpdateMonitorConfig',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}



1;

__END__

=head1 GENERATED

This module was auto-generated by protoc-gen-perl-capi from ntppool/monitor/v1/monitor.proto.

DO NOT EDIT THIS FILE MANUALLY.

=head1 SEE ALSO

L<NP::CAPI>

=cut
