# GENERATED CODE - DO NOT EDIT
# Generated from: ntppool/system/v1/system.proto
# Generator: protoc-gen-perl-capi v0.1.0

package NP::CAPI::System;
use strict;
use warnings;
use NP::CAPI qw(connect_rpc);
use NP::CAPI::Util qw(validate_key_value_args coerce_bools);
use Exporter 'import';

our @EXPORT_OK = qw(
    get_settings
);

=encoding utf8

=head1 NAME

NP::CAPI::System - ConnectRPC client for SystemService

=head1 SYNOPSIS

    use NP::CAPI::System qw(get_settings);
    # GetSettings returns all system settings.
    my $result = get_settings(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
    );


=head1 DESCRIPTION

Auto-generated ConnectRPC client for ntppool.system.v1.SystemService.

This module provides Perl wrappers for calling SystemService RPC methods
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


=head2 get_settings

GetSettings returns all system settings.

B<Arguments:>

    my $result = get_settings(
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
            settings => [
            {
                key => ...,  # string - key is the setting name/identifier.
                value => ...,  # string - value is the setting value.
            },
            # ... more items
        ],  # arrayref[hashref (Setting)] - settings contains all key-value pairs from the system_settings table.
            server_deletion => {
                history_hidden_days => ...,  # int - history_hidden_days is the cutoff for score history and graphs. They
                #   are hidden after more than this many days, compared as UTC dates.
                public_hidden_days => ...,  # int - public_hidden_days is the cutoff for public server visibility. The server
                #   is hidden after more than this many days, compared as UTC dates.
            },  # hashref (ServerDeletion) - server_deletion contains the cutoffs for deleted servers.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<settings> (arrayref[hashref (Setting)])

settings contains all key-value pairs from the system_settings table.


=item * B<server_deletion> (hashref (ServerDeletion))

server_deletion contains the cutoffs for deleted servers.


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_settings(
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

sub get_settings {
    my $validation_error = validate_key_value_args('get_settings', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();

    return connect_rpc(
        service     => 'ntppool.system.v1.SystemService',
        method      => 'GetSettings',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}



1;

__END__

=head1 GENERATED

This module was auto-generated by protoc-gen-perl-capi from ntppool/system/v1/system.proto.

DO NOT EDIT THIS FILE MANUALLY.

=head1 SEE ALSO

L<NP::CAPI>

=cut
