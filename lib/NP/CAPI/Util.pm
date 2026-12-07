# GENERATED CODE - DO NOT EDIT
# Generator: protoc-gen-perl-capi v0.1.0

package NP::CAPI::Util;
use strict;
use warnings;
use Carp         qw(cluck);
use JSON::XS     ();
use Scalar::Util qw(blessed);
use Exporter 'import';

our @EXPORT_OK = qw(validate_key_value_args coerce_bools);
our $VERSION = '0.1.0';

=head1 NAME

NP::CAPI::Util - Shared utility functions for NP::CAPI modules

=head1 SYNOPSIS

    use NP::CAPI::Util qw(validate_key_value_args coerce_bools);

    sub my_method {
        my $validation_error = validate_key_value_args('my_method', @_);
        return $validation_error if $validation_error;

        my %args = @_;
        # ... rest of method
    }

=head1 DESCRIPTION

Shared utility functions used by auto-generated NP::CAPI::* modules.

=head1 FUNCTIONS

=head2 validate_key_value_args

Validates that a function was called with key-value pairs (even number of arguments).

    my $error = validate_key_value_args($method_name, @args);
    return $error if $error;

B<Arguments:>

=over 4

=item * $method_name - Name of the calling method (for error messages)

=item * @args - Arguments to validate

=back

B<Returns:>

=over 4

=item * undef if validation passes

=item * hashref with error response if validation fails

=back

The error response structure matches ConnectRPC response format:

    {
        code         => 400,
        status_line  => "400 Bad Request",
        connect_code => "invalid_argument",
        data         => undef,
        error        => "Invalid call: odd number of arguments to method_name",
        trace_id     => "",
    }

=cut

sub validate_key_value_args {
    my ($method_name, @args) = @_;

    if (@args % 2 != 0) {
        warn "$method_name called with odd number of arguments (" . scalar(@args) . " args)";
        warn "Arguments: " . join(", ", map { defined($_) ? "'$_'" : 'undef' } @args);
        cluck "$method_name requires key-value pairs (even number of arguments)";
        return {
            code         => 400,
            status_line  => "400 Bad Request",
            connect_code => "invalid_argument",
            data         => undef,
            error        => "Invalid call: odd number of arguments to $method_name",
            trace_id     => "",
        };
    }
    return undef;  # Validation passed
}

=head2 coerce_bools

Returns a copy of a request with its bool fields as JSON booleans.

    my $request = coerce_bools(\%request, {
        for_user => 1,
        content  => { opensource_requested => 1 },
    });

The proto JSON decoder only takes C<true> and C<false> for a bool field and
rejects a request with C<1> or C<"">. Perl has no boolean type, so callers
pass whatever Perl true or false value they have; the generated functions
call this with the request's bool fields.

B<Arguments:>

=over 4

=item * $request - hashref with the request fields

=item * $spec - hashref keyed by field name: C<1> for a bool field, or the
spec for a message field's own fields. A repeated field is converted element
by element.

=back

A defined value becomes C<JSON::XS::true> or C<JSON::XS::false> by Perl
truth, and a JSON boolean object keeps its value. C<undef> stays C<undef>, so
an optional bool can still be left unset. Any other reference is passed on
unchanged for the API to reject. The caller's hashes and arrays are not
modified.

=cut

sub coerce_bools {
    my ($data, $spec) = @_;
    return $data unless ref $data eq 'HASH';

    my %copy = %$data;
    for my $key (keys %$spec) {
        next unless exists $copy{$key};
        my $value      = $copy{$key};
        my $field_spec = $spec->{$key};
        my $convert    = ref $field_spec
          ? sub { coerce_bools($_[0], $field_spec) }
          : \&_json_bool;
        $copy{$key} = ref $value eq 'ARRAY'
          ? [map { $convert->($_) } @$value]
          : $convert->($value);
    }
    return \%copy;
}

sub _json_bool {
    my $value = shift;
    return $value unless defined $value;
    return $value if ref $value && !(blessed $value && $value->isa('JSON::PP::Boolean'));
    return $value ? JSON::XS::true : JSON::XS::false;
}

1;

__END__

=head1 SEE ALSO

L<NP::CAPI>

=head1 AUTHOR

NTP Pool Project

=cut
