# GENERATED CODE - DO NOT EDIT
# Generated from: ntppool/subscription/v1/subscription.proto
# Generator: protoc-gen-perl-capi v0.1.0

package NP::CAPI::Subscription;
use strict;
use warnings;
use NP::CAPI qw(connect_rpc);
use NP::CAPI::Util qw(validate_key_value_args coerce_bools);
use Exporter 'import';

our @EXPORT_OK = qw(
    process_stripe_webhook
    process_stripe_invoice
    process_stripe_customer
    update_account_stripe_customer
    refresh_stripe_billing_email
    get_stripe_customer_email
    get_account_subscription_status
    get_account_subscriptions
    preview_invoiced_subscription
    get_invoice_customer_details
    create_invoiced_subscription
    add_agreement_zone
    SUBMIT_STATE_UNSPECIFIED
    SUBMIT_STATE_COVERED
    SUBMIT_STATE_NEEDS_SUBSCRIPTION
    SUBMIT_STATE_OVER_LIMIT
    AGREEMENT_TERMS_UNSPECIFIED
    AGREEMENT_TERMS_STANDARD
    AGREEMENT_TERMS_NEGOTIATED
);

# Enum constants
use constant {
    SUBMIT_STATE_UNSPECIFIED => 'SUBMIT_STATE_UNSPECIFIED',
    SUBMIT_STATE_COVERED => 'SUBMIT_STATE_COVERED',
    SUBMIT_STATE_NEEDS_SUBSCRIPTION => 'SUBMIT_STATE_NEEDS_SUBSCRIPTION',
    SUBMIT_STATE_OVER_LIMIT => 'SUBMIT_STATE_OVER_LIMIT',
};
use constant {
    AGREEMENT_TERMS_UNSPECIFIED => 'AGREEMENT_TERMS_UNSPECIFIED',
    AGREEMENT_TERMS_STANDARD => 'AGREEMENT_TERMS_STANDARD',
    AGREEMENT_TERMS_NEGOTIATED => 'AGREEMENT_TERMS_NEGOTIATED',
};

=encoding utf8

=head1 NAME

NP::CAPI::Subscription - ConnectRPC client for SubscriptionService

=head1 SYNOPSIS

    use NP::CAPI::Subscription qw(process_stripe_webhook process_stripe_invoice process_stripe_customer update_account_stripe_customer refresh_stripe_billing_email get_stripe_customer_email get_account_subscription_status get_account_subscriptions preview_invoiced_subscription get_invoice_customer_details create_invoiced_subscription add_agreement_zone);
    # Call ProcessStripeWebhook RPC method
    my $result = process_stripe_webhook(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        stripe_subscription_id => $stripe_subscription_id,
        stripe_customer_id => $stripe_customer_id,
        status => $status,
        created_on_unix => $created_on_unix,
        ended_on_unix => $ended_on_unix,
        name => $name,
        max_zones => $max_zones,
        max_devices => $max_devices,
        quantity => $quantity,
        tiered => $tiered,
        overdue_since_unix => $overdue_since_unix,
    );

    # ProcessStripeInvoice records the state of an invoice stripe-gw saw. Only
    # the first invoice of an agreement is tracked: any other invoice ID gets
    # matched = false and changes nothing, so a renewal never affects approval.
    # A first invoice is never moved back to an earlier status: paid and void
    # are final, and an uncollectible one can only be paid or voided.
    # Authorization: a service key with the subscription-api grant.
    my $result = process_stripe_invoice(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        stripe_invoice_id => $stripe_invoice_id,
        stripe_subscription_id => $stripe_subscription_id,
        status => $status,
        paid_at_unix => $paid_at_unix,
        number => $number,
        hosted_invoice_url => $hosted_invoice_url,
        due_date_unix => $due_date_unix,
    );

    # ProcessStripeCustomer records the primary email of a Stripe customer as
    # the display copy on the account that owns the customer. email is the
    # customer's current email, so an empty email means the customer has none
    # and clears the copy. An unknown customer gets matched = false.
    # Authorization: a service key with the subscription-api grant.
    my $result = process_stripe_customer(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        stripe_customer_id => $stripe_customer_id,
        email => $email,
    );

    # UpdateAccountStripeCustomer saves the first Stripe customer of the
    # selected account.
    # Authorization: members and vendor_admin, on a writable account.
    # FAILED_PRECONDITION when the account has another customer, or while an
    # invoice for the account is being created.
    my $result = update_account_stripe_customer(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        stripe_customer_id => $stripe_customer_id,
        billing_email => $billing_email,
    );

    # RefreshStripeBillingEmail reads the selected account's Stripe customer
    # through stripe-gw and saves its primary email, for the website to call
    # after the billing portal returns. It is the only call that makes a Stripe
    # request on behalf of a page: ValidateSession reads the saved copy.
    # Authorization: members and vendor_admin, on a writable account, as for
    # UpdateAccountStripeCustomer. FAILED_PRECONDITION when the account has no
    # Stripe customer. UNAVAILABLE when the billing gateway is not configured or
    # does not answer.
    my $result = refresh_stripe_billing_email(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
    );

    # GetStripeCustomerEmail returns the email address for the selected
    # account's new Stripe customer. Stripe sends the account's receipts there,
    # so it is a member's: the caller's own when they are a member, otherwise
    # (for vendor_admin) the only member not scheduled for deletion.
    # Authorization: members and vendor_admin, on a writable account, as for
    # UpdateAccountStripeCustomer. FAILED_PRECONDITION, with a message for the
    # user, when the account has no such member or several.
    my $result = get_stripe_customer_email(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
    );

    # Call GetAccountSubscriptionStatus RPC method
    my $result = get_account_subscription_status(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        account_token => $account_token,
        device_count => $device_count,
    );

    # Call GetAccountSubscriptions RPC method
    my $result = get_account_subscriptions(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
    );

    # PreviewInvoicedSubscription asks Stripe what the first invoice of an
    # agreed subscription for the selected account would be, after checking the
    # terms against the account's zones. It stores nothing. Each preview gets a
    # new request_id, which CreateInvoicedSubscription confirms.
    # Authorization: vendor_admin only, on a writable account. FAILED_PRECONDITION
    # when the account already has a live subscription or an invoice being
    # created, or when Stripe refuses the terms (for example an unknown
    # promotion code). UNAVAILABLE when the billing gateway is not configured or
    # does not answer.
    my $result = preview_invoiced_subscription(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        terms => $terms,
    );

    # GetInvoiceCustomerDetails returns the billing address, EU VAT ID and name
    # of the selected account's Stripe customer, as Stripe has them now, to
    # fill in the invoice form. An account without a Stripe customer gets none,
    # and a field the customer doesn't have is left unset.
    # Authorization: vendor_admin only, on a writable account, as for
    # PreviewInvoicedSubscription. UNAVAILABLE when the billing gateway is not
    # configured or does not answer.
    my $result = get_invoice_customer_details(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
    );

    # CreateInvoicedSubscription confirms a preview: it creates the
    # subscription in Stripe and has Stripe issue its first invoice, unless the
    # price changed since the preview, in which case it returns fresh_preview
    # and creates nothing. The same request_id again returns the same answer.
    # An earlier attempt that never got its answer from Stripe is finished with
    # its stored terms (resumed), whatever terms and request_id this call has.
    # Authorization: vendor_admin only, on a writable account. FAILED_PRECONDITION
    # when the account has a live subscription or another invoice being created,
    # when the billing email change needs confirming, or when Stripe refuses
    # (the agreement is then failed), or when Stripe created the subscription
    # but it can't be recorded for the account (the agreement is then failed
    # and the message says what to clean up in Stripe). ABORTED when another
    # attempt is running. UNAVAILABLE when Stripe didn't answer, or when its
    # answer couldn't be saved; submitting again finishes the same invoice.
    my $result = create_invoiced_subscription(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        request_id => $request_id,
        terms => $terms,
        reviewed_amount_due => $reviewed_amount_due,
        reviewed_recurring_amount => $reviewed_recurring_amount,
        reviewed_currency => $reviewed_currency,
        confirm_billing_email_change => $confirm_billing_email_change,
    );

    # AddAgreementZone adds a zone of the selected account to the account's live
    # negotiated agreement, so that the zone can be approved. It changes no
    # price and makes no Stripe call: a change in commercial terms is a separate
    # step. A zone can't be removed from an agreement. The response lists every
    # zone the agreement covers.
    # Authorization: vendor_admin only, on a writable account. PERMISSION_DENIED
    # when the zone doesn't exist or belongs to another account (the same answer
    # for both). INVALID_ARGUMENT when the zone is Rejected.
    # FAILED_PRECONDITION when the account has no live negotiated agreement.
    # ALREADY_EXISTS when the zone is in the agreement.
    my $result = add_agreement_zone(
        $self->api_auth_params,      # Provides auth and context
        account => $account->{id_token},
        vendor_zone_token => $vendor_zone_token,
    );


=head1 DESCRIPTION

Auto-generated ConnectRPC client for ntppool.subscription.v1.SubscriptionService.

This module provides Perl wrappers for calling SubscriptionService RPC methods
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


=head2 process_stripe_webhook

Call ProcessStripeWebhook RPC method

B<Arguments:>

    my $result = process_stripe_webhook(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        stripe_subscription_id => $value,       # string
        stripe_customer_id => $value,       # string
        status => $value,       # string
        created_on_unix => $value,       # int
        ended_on_unix => $value,       # int
        name => $value,       # string
        max_zones => $value,       # int
        max_devices => $value,       # int
        quantity => $value,       # int - quantity is the subscription item's quantity. It and tiered are
        #   required whenever name, max_zones or max_devices is sent.
        tiered => $value,       # bool - tiered is whether the item's price has tiers.
        overdue_since_unix => $value,       # int - overdue_since_unix is when the subscription's oldest unpaid invoice became
        #   overdue: its due date, or its finalization time when it has no due date.
        #   Unset when nothing is overdue, which clears a stored date.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            success => ...,  # bool
            error => ...,  # string
            account_token => ...,  # string
            subscription => {
                subscription_id => ...,  # int
                stripe_subscription_id => ...,  # string
                status => ...,  # string
                name => ...,  # string
                max_zones => ...,  # int
                max_devices => ...,  # int
                live_subscription => ...,  # bool
                created_on => ...,  # string
                ended_on => ...,  # string
                stripe_dashboard_link => ...,  # string
                overdue_display => ...,  # string - overdue_display is the text the website shows: "Overdue", U+00B7 with a
                #   space on each side, then "N days", "1 day" or "today" (under a day). Set
                #   only when status is past_due or unpaid and the overdue date is known.
            },  # hashref (AccountSubscription) - subscription is the row as saved, including live_subscription. Unset when
            #   success is false.
            pending_first_invoice_id => ...,  # string - pending_first_invoice_id is set when the subscription's agreement has a
            #   first invoice that is neither paid nor void. stripe-gw then retrieves that
            #   invoice and reports it with ProcessStripeInvoice.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<success> (bool)


=item * B<error> (string)


=item * B<account_token> (string)


=item * B<subscription> (hashref (AccountSubscription))

subscription is the row as saved, including live_subscription. Unset when
success is false.


=item * B<pending_first_invoice_id> (string)

pending_first_invoice_id is set when the subscription's agreement has a
first invoice that is neither paid nor void. stripe-gw then retrieves that
invoice and reports it with ProcessStripeInvoice.


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = process_stripe_webhook(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        stripe_subscription_id => $stripe_subscription_id,
        stripe_customer_id => $stripe_customer_id,
        status => $status,
        created_on_unix => $created_on_unix,
        ended_on_unix => $ended_on_unix,
        name => $name,
        max_zones => $max_zones,
        max_devices => $max_devices,
        quantity => $quantity,
        tiered => $tiered,
        overdue_since_unix => $overdue_since_unix,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub process_stripe_webhook {
    my $validation_error = validate_key_value_args('process_stripe_webhook', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'stripe_subscription_id'} = delete $args{'stripe_subscription_id'} if exists $args{'stripe_subscription_id'};
    $request{'stripe_customer_id'} = delete $args{'stripe_customer_id'} if exists $args{'stripe_customer_id'};
    $request{'status'} = delete $args{'status'} if exists $args{'status'};
    $request{'created_on_unix'} = delete $args{'created_on_unix'} if exists $args{'created_on_unix'};
    $request{'ended_on_unix'} = delete $args{'ended_on_unix'} if exists $args{'ended_on_unix'};
    $request{'name'} = delete $args{'name'} if exists $args{'name'};
    $request{'max_zones'} = delete $args{'max_zones'} if exists $args{'max_zones'};
    $request{'max_devices'} = delete $args{'max_devices'} if exists $args{'max_devices'};
    $request{'quantity'} = delete $args{'quantity'} if exists $args{'quantity'};
    $request{'tiered'} = delete $args{'tiered'} if exists $args{'tiered'};
    $request{'overdue_since_unix'} = delete $args{'overdue_since_unix'} if exists $args{'overdue_since_unix'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        tiered => 1,
    });

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'ProcessStripeWebhook',
        request     => $request,
        %args  # Pass through auth, account, context
    );
}


=head2 process_stripe_invoice

ProcessStripeInvoice records the state of an invoice stripe-gw saw. Only
the first invoice of an agreement is tracked: any other invoice ID gets
matched = false and changes nothing, so a renewal never affects approval.
A first invoice is never moved back to an earlier status: paid and void
are final, and an uncollectible one can only be paid or voided.
Authorization: a service key with the subscription-api grant.

B<Arguments:>

    my $result = process_stripe_invoice(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        stripe_invoice_id => $value,       # string
        stripe_subscription_id => $value,       # string
        status => $value,       # string - status is draft, open, paid, void or uncollectible.
        paid_at_unix => $value,       # int - paid_at_unix is when the invoice was paid. Only read for status paid.
        number => $value,       # string - number, hosted_invoice_url and due_date_unix replace the stored values
        #   when sent. A draft has none of them until it is finalized.
        hosted_invoice_url => $value,       # string
        due_date_unix => $value,       # int
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            matched => ...,  # bool - matched is false when the invoice is not the first invoice of an
            #   agreement.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = process_stripe_invoice(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        stripe_invoice_id => $stripe_invoice_id,
        stripe_subscription_id => $stripe_subscription_id,
        status => $status,
        paid_at_unix => $paid_at_unix,
        number => $number,
        hosted_invoice_url => $hosted_invoice_url,
        due_date_unix => $due_date_unix,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub process_stripe_invoice {
    my $validation_error = validate_key_value_args('process_stripe_invoice', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'stripe_invoice_id'} = delete $args{'stripe_invoice_id'} if exists $args{'stripe_invoice_id'};
    $request{'stripe_subscription_id'} = delete $args{'stripe_subscription_id'} if exists $args{'stripe_subscription_id'};
    $request{'status'} = delete $args{'status'} if exists $args{'status'};
    $request{'paid_at_unix'} = delete $args{'paid_at_unix'} if exists $args{'paid_at_unix'};
    $request{'number'} = delete $args{'number'} if exists $args{'number'};
    $request{'hosted_invoice_url'} = delete $args{'hosted_invoice_url'} if exists $args{'hosted_invoice_url'};
    $request{'due_date_unix'} = delete $args{'due_date_unix'} if exists $args{'due_date_unix'};

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'ProcessStripeInvoice',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 process_stripe_customer

ProcessStripeCustomer records the primary email of a Stripe customer as
the display copy on the account that owns the customer. email is the
customer's current email, so an empty email means the customer has none
and clears the copy. An unknown customer gets matched = false.
Authorization: a service key with the subscription-api grant.

B<Arguments:>

    my $result = process_stripe_customer(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        stripe_customer_id => $value,       # string
        email => $value,       # string - email is the customer's primary email as Stripe has it now. Empty when
        #   the customer has none.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            matched => ...,  # bool - matched is false when no account owns the customer.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = process_stripe_customer(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        stripe_customer_id => $stripe_customer_id,
        email => $email,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub process_stripe_customer {
    my $validation_error = validate_key_value_args('process_stripe_customer', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'stripe_customer_id'} = delete $args{'stripe_customer_id'} if exists $args{'stripe_customer_id'};
    $request{'email'} = delete $args{'email'} if exists $args{'email'};

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'ProcessStripeCustomer',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 update_account_stripe_customer

UpdateAccountStripeCustomer saves the first Stripe customer of the
selected account.
Authorization: members and vendor_admin, on a writable account.
FAILED_PRECONDITION when the account has another customer, or while an
invoice for the account is being created.

B<Arguments:>

    my $result = update_account_stripe_customer(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        stripe_customer_id => $value,       # string
        billing_email => $value,       # string - billing_email is the new customer's email, from the customer stripe-gw
        #   created. Unset leaves the saved copy as it is; an empty value is refused.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            success => ...,  # bool
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = update_account_stripe_customer(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        stripe_customer_id => $stripe_customer_id,
        billing_email => $billing_email,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub update_account_stripe_customer {
    my $validation_error = validate_key_value_args('update_account_stripe_customer', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'stripe_customer_id'} = delete $args{'stripe_customer_id'} if exists $args{'stripe_customer_id'};
    $request{'billing_email'} = delete $args{'billing_email'} if exists $args{'billing_email'};

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'UpdateAccountStripeCustomer',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 refresh_stripe_billing_email

RefreshStripeBillingEmail reads the selected account's Stripe customer
through stripe-gw and saves its primary email, for the website to call
after the billing portal returns. It is the only call that makes a Stripe
request on behalf of a page: ValidateSession reads the saved copy.
Authorization: members and vendor_admin, on a writable account, as for
UpdateAccountStripeCustomer. FAILED_PRECONDITION when the account has no
Stripe customer. UNAVAILABLE when the billing gateway is not configured or
does not answer.

B<Arguments:>

    my $result = refresh_stripe_billing_email(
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
            stripe_billing_email => ...,  # string - stripe_billing_email is the account's billing email after the refresh.
            #   Unset when the customer has no email.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = refresh_stripe_billing_email(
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

sub refresh_stripe_billing_email {
    my $validation_error = validate_key_value_args('refresh_stripe_billing_email', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'RefreshStripeBillingEmail',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 get_stripe_customer_email

GetStripeCustomerEmail returns the email address for the selected
account's new Stripe customer. Stripe sends the account's receipts there,
so it is a member's: the caller's own when they are a member, otherwise
(for vendor_admin) the only member not scheduled for deletion.
Authorization: members and vendor_admin, on a writable account, as for
UpdateAccountStripeCustomer. FAILED_PRECONDITION, with a message for the
user, when the account has no such member or several.

B<Arguments:>

    my $result = get_stripe_customer_email(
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
            email => ...,  # string
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_stripe_customer_email(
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

sub get_stripe_customer_email {
    my $validation_error = validate_key_value_args('get_stripe_customer_email', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'GetStripeCustomerEmail',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 get_account_subscription_status

Call GetAccountSubscriptionStatus RPC method

B<Arguments:>

    my $result = get_account_subscription_status(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        account_token => $value,       # string
        device_count => $value,       # int
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            has_live_subscription => ...,  # bool
            limits_exceeded => ...,  # bool
            limits_error => ...,  # string
            existing_devices => ...,  # int
            existing_zones => ...,  # int
            max_devices => ...,  # int
            max_zones => ...,  # int
            submit_state => ...,  # string (enum: SubmitState)
            required_devices => ...,  # int - required_devices is the approved devices on the account plus the
            #   requested device_count: the number the device limit is checked against.
            #   Set in every state.
            upgrade => {
                stripe_subscription_id => ...,  # string
                quantity => ...,  # int - quantity is the new quantity: the response's required_devices.
            },  # hashref (SubscriptionUpgrade) - upgrade is set only when the account is over its device limit (its zone
            #   count fits) on exactly one live subscription, and that subscription is
            #   tiered with a known quantity.
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<has_live_subscription> (bool)


=item * B<limits_exceeded> (bool)


=item * B<limits_error> (string)


=item * B<existing_devices> (int)


=item * B<existing_zones> (int)


=item * B<max_devices> (int)


=item * B<max_zones> (int)


=item * B<submit_state> (string (enum: SubmitState))


=item * B<required_devices> (int)

required_devices is the approved devices on the account plus the
requested device_count: the number the device limit is checked against.
Set in every state.


=item * B<upgrade> (hashref (SubscriptionUpgrade))

upgrade is set only when the account is over its device limit (its zone
count fits) on exactly one live subscription, and that subscription is
tiered with a known quantity.


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_account_subscription_status(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        account_token => $account_token,
        device_count => $device_count,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub get_account_subscription_status {
    my $validation_error = validate_key_value_args('get_account_subscription_status', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'account_token'} = delete $args{'account_token'} if exists $args{'account_token'};
    $request{'device_count'} = delete $args{'device_count'} if exists $args{'device_count'};

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'GetAccountSubscriptionStatus',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 get_account_subscriptions

Call GetAccountSubscriptions RPC method

B<Arguments:>

    my $result = get_account_subscriptions(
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
            subscriptions => [
            {
                subscription_id => ...,  # int
                stripe_subscription_id => ...,  # string
                status => ...,  # string
                name => ...,  # string
                max_zones => ...,  # int
                max_devices => ...,  # int
                live_subscription => ...,  # bool
                created_on => ...,  # string
                ended_on => ...,  # string
                stripe_dashboard_link => ...,  # string
                overdue_display => ...,  # string - overdue_display is the text the website shows: "Overdue", U+00B7 with a
                #   space on each side, then "N days", "1 day" or "today" (under a day). Set
                #   only when status is past_due or unpaid and the overdue date is known.
            },
            # ... more items
        ],  # arrayref[hashref (AccountSubscription)]
            stripe_customer_id => ...,  # string - Stripe customer metadata is present when the account has a customer.
            stripe_customer_dashboard_link => ...,  # string
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<subscriptions> (arrayref[hashref (AccountSubscription)])


=item * B<stripe_customer_id> (string)

Stripe customer metadata is present when the account has a customer.


=item * B<stripe_customer_dashboard_link> (string)


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_account_subscriptions(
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

sub get_account_subscriptions {
    my $validation_error = validate_key_value_args('get_account_subscriptions', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'GetAccountSubscriptions',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 preview_invoiced_subscription

PreviewInvoicedSubscription asks Stripe what the first invoice of an
agreed subscription for the selected account would be, after checking the
terms against the account's zones. It stores nothing. Each preview gets a
new request_id, which CreateInvoicedSubscription confirms.
Authorization: vendor_admin only, on a writable account. FAILED_PRECONDITION
when the account already has a live subscription or an invoice being
created, or when Stripe refuses the terms (for example an unknown
promotion code). UNAVAILABLE when the billing gateway is not configured or
does not answer.

B<Arguments:>

    my $result = preview_invoiced_subscription(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        terms => $value,       # hashref (InvoiceTerms)
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            preview => {
                request_id => ...,  # string
                terms => ...,  # hashref (InvoiceTerms)
                plan_name => ...,  # string
                interval_display => ...,  # string
                quantity => ...,  # int
                currency => ...,  # string
                amount_due => ...,  # int
                amount_due_display => ...,  # string
                recurring_amount => ...,  # int
                recurring_amount_display => ...,  # string
                discount_description => ...,  # string
                zones => ...,  # arrayref[hashref (AgreementZone)]
                zones_device_total => ...,  # int
                current_billing_email => ...,  # string
                billing_email_changes => ...,  # bool
                payment_terms_display => ...,  # string
                subtotal => ...,  # int
                subtotal_display => ...,  # string
                tax_amount => ...,  # int
                tax_amount_display => ...,  # string
                reverse_charge => ...,  # bool
            },  # hashref (InvoicePreview)
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<preview> (hashref (InvoicePreview))


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = preview_invoiced_subscription(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        terms => $terms,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub preview_invoiced_subscription {
    my $validation_error = validate_key_value_args('preview_invoiced_subscription', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'terms'} = delete $args{'terms'} if exists $args{'terms'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        terms => {
            save_as_draft => 1,
        },
    });

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'PreviewInvoicedSubscription',
        request     => $request,
        %args  # Pass through auth, account, context
    );
}


=head2 get_invoice_customer_details

GetInvoiceCustomerDetails returns the billing address, EU VAT ID and name
of the selected account's Stripe customer, as Stripe has them now, to
fill in the invoice form. An account without a Stripe customer gets none,
and a field the customer doesn't have is left unset.
Authorization: vendor_admin only, on a writable account, as for
PreviewInvoicedSubscription. UNAVAILABLE when the billing gateway is not
configured or does not answer.

B<Arguments:>

    my $result = get_invoice_customer_details(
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
            billing_address => {
                line1 => ...,  # string
                line2 => ...,  # string
                city => ...,  # string
                state => ...,  # string
                postal_code => ...,  # string
                country => ...,  # string
            },  # hashref (BillingAddress)
            vat_id => ...,  # string
            legal_name => ...,  # string
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<billing_address> (hashref (BillingAddress))


=item * B<vat_id> (string)


=item * B<legal_name> (string)


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = get_invoice_customer_details(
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

sub get_invoice_customer_details {
    my $validation_error = validate_key_value_args('get_invoice_customer_details', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'GetInvoiceCustomerDetails',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}


=head2 create_invoiced_subscription

CreateInvoicedSubscription confirms a preview: it creates the
subscription in Stripe and has Stripe issue its first invoice, unless the
price changed since the preview, in which case it returns fresh_preview
and creates nothing. The same request_id again returns the same answer.
An earlier attempt that never got its answer from Stripe is finished with
its stored terms (resumed), whatever terms and request_id this call has.
Authorization: vendor_admin only, on a writable account. FAILED_PRECONDITION
when the account has a live subscription or another invoice being created,
when the billing email change needs confirming, or when Stripe refuses
(the agreement is then failed), or when Stripe created the subscription
but it can't be recorded for the account (the agreement is then failed
and the message says what to clean up in Stripe). ABORTED when another
attempt is running. UNAVAILABLE when Stripe didn't answer, or when its
answer couldn't be saved; submitting again finishes the same invoice.

B<Arguments:>

    my $result = create_invoiced_subscription(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        request_id => $value,       # string
        terms => $value,       # hashref (InvoiceTerms)
        reviewed_amount_due => $value,       # int
        reviewed_recurring_amount => $value,       # int
        reviewed_currency => $value,       # string
        confirm_billing_email_change => $value,       # bool - Only the attempt that stores the agreement uses it; a resume repeats
        #   what that attempt confirmed.
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            created => ...,  # bool
            subscription => {
                request_id => ...,  # string
                stripe_subscription_id => ...,  # string
                first_invoice_number => ...,  # string
                first_invoice_status => ...,  # string
                first_invoice_url => ...,  # string
                amount_due_display => ...,  # string
                billing_email => ...,  # string
                stripe_dashboard_link => ...,  # string
                first_invoice_dashboard_link => ...,  # string
            },  # hashref (InvoicedSubscription)
            fresh_preview => {
                request_id => ...,  # string
                terms => ...,  # hashref (InvoiceTerms)
                plan_name => ...,  # string
                interval_display => ...,  # string
                quantity => ...,  # int
                currency => ...,  # string
                amount_due => ...,  # int
                amount_due_display => ...,  # string
                recurring_amount => ...,  # int
                recurring_amount_display => ...,  # string
                discount_description => ...,  # string
                zones => ...,  # arrayref[hashref (AgreementZone)]
                zones_device_total => ...,  # int
                current_billing_email => ...,  # string
                billing_email_changes => ...,  # bool
                payment_terms_display => ...,  # string
                subtotal => ...,  # int
                subtotal_display => ...,  # string
                tax_amount => ...,  # int
                tax_amount_display => ...,  # string
                reverse_charge => ...,  # bool
            },  # hashref (InvoicePreview)
            resumed => ...,  # bool
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<created> (bool)


=item * B<subscription> (hashref (InvoicedSubscription))


=item * B<fresh_preview> (hashref (InvoicePreview))


=item * B<resumed> (bool)


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = create_invoiced_subscription(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        request_id => $request_id,
        terms => $terms,
        reviewed_amount_due => $reviewed_amount_due,
        reviewed_recurring_amount => $reviewed_recurring_amount,
        reviewed_currency => $reviewed_currency,
        confirm_billing_email_change => $confirm_billing_email_change,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub create_invoiced_subscription {
    my $validation_error = validate_key_value_args('create_invoiced_subscription', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'request_id'} = delete $args{'request_id'} if exists $args{'request_id'};
    $request{'terms'} = delete $args{'terms'} if exists $args{'terms'};
    $request{'reviewed_amount_due'} = delete $args{'reviewed_amount_due'} if exists $args{'reviewed_amount_due'};
    $request{'reviewed_recurring_amount'} = delete $args{'reviewed_recurring_amount'} if exists $args{'reviewed_recurring_amount'};
    $request{'reviewed_currency'} = delete $args{'reviewed_currency'} if exists $args{'reviewed_currency'};
    $request{'confirm_billing_email_change'} = delete $args{'confirm_billing_email_change'} if exists $args{'confirm_billing_email_change'};

    # Bool fields go out as JSON true/false, whatever Perl value was passed
    my $request = coerce_bools(\%request, {
        terms                        => {
            save_as_draft => 1,
        },
        confirm_billing_email_change => 1,
    });

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'CreateInvoicedSubscription',
        request     => $request,
        %args  # Pass through auth, account, context
    );
}


=head2 add_agreement_zone

AddAgreementZone adds a zone of the selected account to the account's live
negotiated agreement, so that the zone can be approved. It changes no
price and makes no Stripe call: a change in commercial terms is a separate
step. A zone can't be removed from an agreement. The response lists every
zone the agreement covers.
Authorization: vendor_admin only, on a writable account. PERMISSION_DENIED
when the zone doesn't exist or belongs to another account (the same answer
for both). INVALID_ARGUMENT when the zone is Rejected.
FAILED_PRECONDITION when the account has no live negotiated agreement.
ALREADY_EXISTS when the zone is in the agreement.

B<Arguments:>

    my $result = add_agreement_zone(
        $self->api_auth_params,      # Provides auth (user/session token) and context (X-Forwarded-For)
        account => $account->{id_token},  # Optional: Account selection token
        vendor_zone_token => $value,       # string
    );

B<Returns:>

Hashref with structure:

    {
        code         => 200,         # HTTP status code
        status_line  => "200 OK",    # HTTP status text
        connect_code => undef,       # ConnectRPC error code (or undef)
        data         => {            # Response data
            zones => [
            {
                id_token => ...,  # string
                zone_name => ...,  # string
                status => ...,  # string
                device_count => ...,  # int
            },
            # ... more items
        ],  # arrayref[hashref (AgreementZone)]
        },
        error        => undef,       # Error message (if any)
        trace_id     => "...",       # OpenTelemetry trace ID
    }

B<Response Data Structure:>

The C<data> field contains:

=over 4

=item * B<zones> (arrayref[hashref (AgreementZone)])


=back

B<ConnectRPC Error Codes:>

    unauthenticated, permission_denied, internal, invalid_argument, etc.

B<Example:>

    my $result = add_agreement_zone(
        $self->api_auth_params,           # Provides auth and context
        account => $account->{id_token},  # Account from hashref
        vendor_zone_token => $vendor_zone_token,
    );

    if ($result->{error}) {
        warn "Error: $result->{error}";
    } else {
        my $data = $result->{data};
        # Use response fields...
    }

=cut

sub add_agreement_zone {
    my $validation_error = validate_key_value_args('add_agreement_zone', @_);
    return $validation_error if $validation_error;

    my %args = @_;

    # Extract request fields from args
    my %request = ();
    $request{'vendor_zone_token'} = delete $args{'vendor_zone_token'} if exists $args{'vendor_zone_token'};

    return connect_rpc(
        service     => 'ntppool.subscription.v1.SubscriptionService',
        method      => 'AddAgreementZone',
        request     => \%request,
        %args  # Pass through auth, account, context
    );
}



1;

__END__

=head1 GENERATED

This module was auto-generated by protoc-gen-perl-capi from ntppool/subscription/v1/subscription.proto.

DO NOT EDIT THIS FILE MANUALLY.

=head1 SEE ALSO

L<NP::CAPI>

=cut
