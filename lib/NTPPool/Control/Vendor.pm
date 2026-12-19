package NTPPool::Control::Vendor;
use strict;
use parent            qw(NTPPool::Control::Manage);
use Combust::Constant qw(OK NOT_FOUND FORBIDDEN);
use Sys::Hostname     qw(hostname);
use JSON              ();
use NP::Stripe;
use NP::InvoiceTax       qw(invoice_tax_terms customer_form_fields @INVOICE_TAX_FIELDS);
use URI                  ();
use List::Util           qw(uniq);
use Data::Dump           qw(pp);
use NP::CAPI::VendorZone qw(
    list_vendor_zones
    get_vendor_zone
    request_vendor_zone
    update_vendor_zone
    submit_vendor_zone
    update_vendor_zone_status
    update_vendor_zone_settings
    list_vendor_accounts_admin
    get_vendor_zone_form_metadata
);
use NP::CAPI::Subscription qw(
    get_account_subscriptions
    get_account_subscription_status
    get_stripe_customer_email
    update_account_stripe_customer
    refresh_stripe_billing_email
    preview_invoiced_subscription
    get_invoice_customer_details
    create_invoiced_subscription
    add_agreement_zone
);
use JSON::XS ();
use DateTime;

my $json = JSON::XS->new->pretty->utf8->convert_blessed;

# The preview page carries what it shows in a hidden field, so a refused
# create can show the same page again. It is only for display: the API
# checks the confirm against Stripe's price.
my $preview_json = JSON::XS->new->canonical;

my $LIVE_SUBSCRIPTION_ERROR = "This account already has a live subscription.";

# What staff can choose for days_until_due; 0 is due on receipt. The API
# refuses any other value.
my @DAYS_UNTIL_DUE = (0, 7, 14, 30, 45, 60);

# The vendor admin page's views: the URL's view parameter, the API's view
# and the page heading.
my %ADMIN_VIEWS = (
    attention => {
        api     => 'VENDOR_ACCOUNTS_VIEW_ATTENTION',
        heading => 'Vendor zones needing attention'
    },
    pending => {api => 'VENDOR_ACCOUNTS_VIEW_PENDING', heading => 'Pending zones'},
    all     => {api => 'VENDOR_ACCOUNTS_VIEW_ALL',     heading => 'All vendor zones'},
);

my %AGREEMENT_TERMS = (
    standard   => 'AGREEMENT_TERMS_STANDARD',
    negotiated => 'AGREEMENT_TERMS_NEGOTIATED',
);

sub manage_dispatch {
    my $self = shift;

    unless ($self->current_account) {
        return $self->redirect("/manage/account");
    }

    if ($self->request->method eq 'post') {
        return 403 unless $self->check_auth_token;
    }

    return $self->render_form if $self->request->uri =~ m!^/manage/vendor/new$!;

    return $self->render_invoice_form
      if $self->request->uri eq '/manage/vendor/invoice'
      && $self->request->method eq 'get';

    return $self->render_invoice_preview
      if $self->request->uri eq '/manage/vendor/invoice/preview'
      && $self->request->method eq 'post';

    return $self->render_invoice_create
      if $self->request->uri eq '/manage/vendor/invoice/create'
      && $self->request->method eq 'post';

    if ($self->request->uri eq '/manage/vendor/zone/settings') {
        return $self->render_settings;
    }

    if ($self->request->uri eq '/manage/vendor/zone') {

        return $self->render_edit if ($self->request->method eq 'post');

        return $self->render_zone($self->_get_id);
    }

    return $self->render_submit
      if (    $self->request->uri =~ m!^/manage/vendor/submit$!
          and $self->request->method eq 'post');

    return $self->render_plan_upgrade
      if (    $self->request->uri eq '/manage/vendor/plan/upgrade'
          and $self->request->method eq 'post');

    return $self->render_plan_upgraded
      if $self->request->uri eq '/manage/vendor/plan/upgraded';

    return $self->render_existing_plans
      if $self->request->uri eq '/manage/vendor/plan/existing';

    return $self->redirect($self->manage_url('/manage/vendor'))
      if $self->request->uri eq '/manage/vendor/plan/create_session'
      && $self->request->method ne 'post';

    return $self->render_subscription
      if $self->request->uri =~ m!^/manage/vendor/plan!;

    return $self->render_billing
      if $self->request->uri =~ m!^/manage/vendor/billing!;

    return $self->render_admin
      if $self->request->uri =~ m!^/manage/vendor/admin$!;

    # Check if user has any vendor zones via API
    my $zones_result = list_vendor_zones(
        auth    => $self->plain_cookie($self->user_cookie_name),
        account => $self->current_account->{id_token},
        context => $self->_get_request_context(),
    );

    # On API error, show it - don't fall through to the "create your first
    # zone" redirect, which would mislead a vendor who already has zones.
    if (my $status = $self->capi_error_status($zones_result, $zones_result->{data})) {
        return $status;
    }

    unless (@{$zones_result->{data}{zones}}) {
        return $self->redirect($self->manage_url('/manage/vendor/new'));
    }

    $self->tpl_params->{page}->{is_vendor} = 1;

    return $self->render_zones
      if $self->request->uri =~ m!^/manage/vendor/?$!;

    return NOT_FOUND;
}

# _parse_api_time parses a UTC RFC3339 timestamp from the API, as Go's
# time.RFC3339 writes it, into a DateTime. Anything else is an error.
sub _parse_api_time {
    my $value = shift;
    $value =~ m/^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})Z\z/
      or die "unexpected API timestamp: '$value'";
    return DateTime->new(
        year      => $1,
        month     => $2,
        day       => $3,
        hour      => $4,
        minute    => $5,
        second    => $6,
        time_zone => 'UTC'
    );
}

# _get_id: read the 'id' request param and pass it through to the CAPI calls
# unchanged. Accept a token (vz_... as minted by the Go API, or the legacy
# vz-... form older zones kept from MySQL) or a purely numeric id (old links;
# GetVendorZone resolves it and render_zone redirects to the token URL);
# anything else returns undef and callers redirect to /manage/vendor.
sub _get_id {
    my $self = shift;
    my $id   = $self->req_param('id');
    return undef unless defined $id;
    return $id if $id =~ m/^vz[_-]/ || $id =~ m/^\d+$/;
    return undef;
}

sub can_edit_zone {
    my ($self, $zone) = @_;
    return 1 if $self->user_is_vendor_admin;
    return $zone->{status} ne 'Approved';
}

# _zone_in_account reports whether the zone belongs to the account. Checkout
# and plan upgrades bill the account's Stripe customer, so the zone has to be
# that account's. Fails closed: a zone with no account (the API returns an
# empty token for one) never matches an account whose own token is missing.
sub _zone_in_account {
    my ($zone, $account) = @_;
    my $token = $zone->{account_token};
    return ($token && $token eq ($account->{id_token} // '')) ? 1 : 0;
}

# can_bill_zone reports whether the user may buy or change a plan for the zone
# from the selected account: the API's can_manage_billing (members and vendor
# admins, on a writable account), and the zone is in that account.
sub can_bill_zone {
    my ($self, $zone) = @_;
    my $account = $self->current_account;
    return ( $account
          && $account->{permissions}{can_manage_billing}
          && _zone_in_account($zone, $account)) ? 1 : 0;
}

sub render_form {
    my $self = shift;
    my $zone = shift;    # Now a hashref from API, not blessed object

    my @device_count_options = (
        500,      2500,   5000,    10000,   25000,    50000,
        100000,   500000, 1000000, 5000000, 10000000, 25000000,
        50000000, 100000000
    );

    if ($zone) {
        $self->tpl_param('vz', $zone);

        push(@device_count_options, $zone->{device_count})
          if $zone->{device_count};

        # API zone hashrefs carry dns_root_origin; the template reads it directly.
    }
    else {
        # Get DNS roots from API
        my $metadata_result = get_vendor_zone_form_metadata(
            auth    => $self->plain_cookie($self->user_cookie_name),
            context => $self->_get_request_context(),
        );

        if ($metadata_result->{data} && $metadata_result->{data}{dns_roots}) {

            # Pass API DNS root hashrefs straight through to the template
            $self->tpl_param('dns_roots', $metadata_result->{data}{dns_roots});
        }
        else {
            # Fail hard - no database fallback during migration
            warn "Failed to get DNS roots from API: "
              . ($metadata_result->{error} || 'unknown error')
              . " (trace: "
              . ($metadata_result->{trace_id} || 'none') . ")";
            $self->tpl_param('dns_roots', []);
        }
    }

    my $opt = [uniq(sort { $a <=> $b } @device_count_options)];
    $self->tpl_param('device_count_options', $opt);

    return OK, $self->evaluate_template('tpl/vendor/form.html');
}

sub render_zones {
    my $self    = shift;
    my $account = $self->current_account;

    my $accounts = $self->user_accounts();
    $self->tpl_param('accounts' => $accounts);

    # Fetch the account's vendor zones from the API. The template used to read
    # combust.current_account.vendor_zones (an ORM relationship), but
    # current_account is now a plain CAPI hashref, so we pass the zones in.
    my $zones_result = list_vendor_zones(
        auth    => $self->plain_cookie($self->user_cookie_name),
        account => $self->current_account->{id_token},
        context => $self->_get_request_context(),
    );
    if (my $status = $self->capi_error_status($zones_result, $zones_result->{data})) {
        return $status;
    }
    $self->tpl_param('vendor_zones', $zones_result->{data}{zones} || []);

    my $status_data = $self->_purchase_status($account, 0);
    $self->tpl_param('have_subscription',
        $status_data && $status_data->{has_live_subscription} ? 1 : 0);
    $self->tpl_param('start_subscription', 1)
      if $account->{permissions}{can_manage_billing}
      && !_existing_plan_error($status_data);
    $self->tpl_param('can_invoice', $self->_can_invoice($status_data));

    # invoice_sent is where render_invoice_create redirects to. A draft shows
    # the Stripe Dashboard link from the create response, so it renders this
    # page itself (invoice_msg and invoice_draft_link set).
    $self->tpl_param('invoice_msg', 'sent')
      if !$self->tpl_param('invoice_msg')
      && ($self->req_param('msg') // '') eq 'invoice_sent';

    # Live subscriptions drive the optional billing block; also decorative, so
    # degrade gracefully rather than failing the whole page on error.
    my $subs_result = get_account_subscriptions($self->api_auth_params,
        account => $self->current_account->{id_token},);
    if ($subs_result->{data} && $subs_result->{data}{subscriptions}) {
        my @live =
          grep { $_->{live_subscription} } @{$subs_result->{data}{subscriptions}};
        $self->tpl_param('subscriptions', \@live);
    }

    # The billing portal sends the vendor back with billing_return=1, after
    # they may have changed the contact email in Stripe.
    $self->_refresh_billing_email($account)
      if ($self->req_param('billing_return') // '') eq '1';

    return OK, $self->evaluate_template('tpl/vendor.html');
}

# _refresh_billing_email asks the API to read the account's billing email from
# Stripe, once, and shows its answer in the billing block (which reads
# combust.current_account, this same hashref). Decorative, so a failure is
# logged with its trace ID and the page shows the saved copy. Anyone who
# can't manage billing sees no email, and the API would refuse them.
sub _refresh_billing_email {
    my ($self, $account) = @_;
    return
      unless $account->{permissions}{can_manage_billing}
      && $account->{stripe_customer_id};

    my $result = refresh_stripe_billing_email($self->api_auth_params,
        account => $account->{id_token},);
    if ($result->{error}) {
        _capi_failure("Failed to refresh the Stripe billing email", $result);
        return;
    }

    # Unset when the Stripe customer has no email.
    $account->{stripe_billing_email} = $result->{data}{stripe_billing_email};
    return;
}

sub _purchase_status {
    my ($self, $account, $device_count) = @_;
    my $result = get_account_subscription_status(
        $self->api_auth_params,
        account      => $account->{id_token},
        device_count => $device_count,
    );
    return $result->{data} if $result->{data} && !$result->{error};

    warn "Could not get subscription status: "
      . ($result->{error} || 'no data returned')
      . " (trace: "
      . ($result->{trace_id} || 'none') . ")";
    return undef;
}

# _zone_purchase_status is _purchase_status for pricing $zone, or no zone,
# together with the account's approved zones. It returns the status and the
# number of zones to price, or nothing. An Approved zone is in existing_zones
# and required_devices already, so it isn't counted again.
sub _zone_purchase_status {
    my ($self, $account, $zone) = @_;
    my $add    = $zone && $zone->{status} ne 'Approved';
    my $status = $self->_purchase_status($account, $add ? $zone->{device_count} : 0)
      or return;
    return ($status, ($status->{existing_zones} // 0) + ($add ? 1 : 0));
}

sub _existing_plan_error {
    my ($status) = @_;
    if (my $error =
        _live_subscription_error($status, "Checkout is temporarily unavailable."))
    {
        return $error;
    }
    return "This account has no approved DNS zones."
      unless ($status->{existing_zones} // 0) > 0;
    return undef;
}

# _live_subscription_error says why an account's status rules out a new
# subscription: $unavailable when the status lookup gave no answer, or the
# account already has a live subscription. undef when neither applies.
sub _live_subscription_error {
    my ($status, $unavailable) = @_;
    return $unavailable unless $status && defined $status->{has_live_subscription};
    return $LIVE_SUBSCRIPTION_ERROR if $status->{has_live_subscription};
    return undef;
}

sub render_existing_plans {
    my $self    = shift;
    my $account = $self->current_account;
    return FORBIDDEN unless $account->{permissions}{can_manage_billing};

    my $status   = $self->_purchase_status($account, 0);
    my $back_url = $self->manage_url('/manage/vendor');
    if (my $error = _existing_plan_error($status)) {
        return $self->_render_checkout_error($error, $back_url);
    }

    my $zones =
      list_vendor_zones($self->api_auth_params, account => $account->{id_token});
    if (my $error_status = $self->capi_error_status($zones, $zones->{data})) {
        return $error_status;
    }
    my @approved = grep { $_->{status} eq 'Approved' } @{$zones->{data}{zones}};
    $self->tpl_param('approved_zones', \@approved);

    my $devices = $status->{required_devices};
    if ($devices && $devices > 0) {
        my ($products, $groups, $group_list) =
          NP::Stripe::product_groups($status->{existing_zones}, $devices);
        if ($products->{error}) {
            return $self->_render_checkout_error("Checkout is temporarily unavailable.",
                $back_url);
        }
        $self->tpl_param('required_devices',   $devices);
        $self->tpl_param('products_by_group',  $groups);
        $self->tpl_param('product_group_list', $group_list);
    }

    return OK, $self->evaluate_template('tpl/vendor/account_plans.html');
}

# _load_zone_page fetches the zone for a zone page and redirects the page to
# the zone's own account and token URL when needed. It returns ($zone) when
# the page should render, or (undef, \@response) with the response the
# caller returns as is: a redirect, or an error status.
sub _load_zone_page {
    my ($self, $id, $mode) = @_;

    return (undef, [$self->redirect($self->manage_url('/manage/vendor'))])
      unless $id;

    # Fetch zone via API
    my $result = get_vendor_zone(
        auth     => $self->plain_cookie($self->user_cookie_name),
        id_token => $id,
        context  => $self->_get_request_context(),
    );

    if ($result->{error}) {
        if ($result->{code} == 404 || $result->{code} == 403) {
            return (undef, [$self->redirect($self->manage_url('/manage/vendor'))]);
        }
        warn "API error getting vendor zone: "
          . $result->{error}
          . " (trace: "
          . ($result->{trace_id} || 'none') . ")";
        return (undef, [$result->{code}]);
    }

    my $zone = $result->{data}{zone};

    # Show the zone in its own account, so the navigation, the billing
    # controls and the links on the page are that account's. Links from the
    # vendor admin list, from emails and from before zones had tokens
    # (/manage/vendor/zone?id=132) come without it or with another account.
    # The API only returned the zone because the user may see it, and
    # ValidateSession lets vendor admins select any account. The redirect
    # keeps the page: the zone page, its settings page or the vendor admin
    # page.
    my $uri           = $self->request->uri;
    my $zone_account  = $zone->{account_token}             // '';
    my $current_token = $self->current_account->{id_token} // '';
    if ($self->request->method ne 'post'
        && (   $uri eq '/manage/vendor/zone'
            || $uri eq '/manage/vendor/zone/settings'
            || $uri eq '/manage/vendor/admin')
        && $zone->{id_token}
        && ($id ne $zone->{id_token}
            || ($zone_account && $zone_account ne $current_token))
      )
    {
        my %args = (
            id => $zone->{id_token},
            ($zone_account ? (a => $zone_account) : ()),
        );
        if ($uri eq '/manage/vendor/admin') {
            $args{show} = 1;
        }
        elsif ($mode eq 'edit') {
            $args{mode} = 'edit';
        }
        return (undef, [$self->redirect($self->manage_url($uri, \%args))]);
    }

    # approval_billing is set only for vendor admins, for a zone of an account
    # with an invoiced subscription.
    return ($zone, undef, $result->{data}{approval_billing});
}

sub render_zone {
    my ($self, $id, $mode) = @_;

    $mode ||= $self->req_param('mode') || '';

    my ($zone, $response, $approval_billing) = $self->_load_zone_page($id, $mode);
    return @$response unless $zone;

    $self->tpl_param('vz',               $zone);
    $self->tpl_param('approval_billing', $approval_billing);

    # The zone's history, for vendor admins. _load_zone_page has put the
    # page in the zone's own account.
    if ($self->user_is_vendor_admin) {
        $self->tpl_param('logs',
            $self->account_logs(vendor_zone_token => $zone->{id_token}));
    }

    # The subscription status of the zone's account (the selected account).
    my $account_token = $zone->{account_token};
    my $sub_status =
      $account_token
      ? get_account_subscription_status(
          $self->api_auth_params,
          account      => $account_token,
          device_count => $zone->{device_count},
      )
      : undef;
    my $sub_data = ($sub_status && !$sub_status->{error}) ? $sub_status->{data} : {};

    # The over-limit block in show.html reads max_devices, required_devices
    # and the upgrade offer straight from the API's answer.
    $self->tpl_param('coverage', $sub_data);

    # $limits_ok drives need_subscription, which hides the zone detail and the
    # submit control. It stays keyed off limits_exceeded alone: an uncovered
    # vendor must keep reaching the open-source form, which sits in the ELSE of
    # that submit control (show.html, _opensource.html). The product picker has
    # its own gate below.
    my $limits_ok =
      ($account_token && !$sub_data->{limits_exceeded}) ? 1 : 0;    # fail closed

    # have_subscription is has_live_subscription alone, matching render_zones.
    # The submit control and the Pending wording route on it, so it stays
    # separate from $limits_ok above, which additionally requires the zone to
    # fit inside the plan.
    $self->tpl_param('have_subscription',
        ($account_token && $sub_data->{has_live_subscription}) ? 1 : 0);

    my $can_bill_zone = $self->can_bill_zone($zone);
    $self->tpl_param('can_edit_zone', $self->can_edit_zone($zone));
    $self->tpl_param('can_bill_zone', $can_bill_zone);

    # The invoice link. The API takes only a New or Pending zone as the
    # invoice's origin zone, so an Approved zone links to the form without
    # one, and a Rejected zone gets no link.
    if ($can_bill_zone && $self->_can_invoice($sub_data)) {
        my $origin = $zone->{status} =~ m/^(?:New|Pending)\z/ ? 1 : 0;
        if ($origin || $zone->{status} eq 'Approved') {
            $self->tpl_param('invoice_origin', $origin);
            $self->tpl_param(
                'invoice_url',
                $self->manage_url(
                    '/manage/vendor/invoice',
                    {   a => $zone->{account_token},
                        ($origin ? (id => $zone->{id_token}) : ()),
                    }
                )
            );
        }
    }
    $self->tpl_param('is_vendor_admin', $self->user_is_vendor_admin ? 1 : 0);

    # For edit mode, render the form when editable (API enforces the details)
    return $self->render_form($zone)
      if $mode eq 'edit' && $self->can_edit_zone($zone);

    # Get subscriptions from zone's account (not current account, which might be admin)
    my @subs = ();
    if ($account_token) {
        my $subs_result =
          get_account_subscriptions($self->api_auth_params, account => $account_token,);
        if ($subs_result->{data} && $subs_result->{data}{subscriptions}) {
            @subs =
              grep { $_->{live_subscription} } @{$subs_result->{data}{subscriptions}};
        }
    }

    if ($zone->{status} eq 'New') {

        # The plan picker prices what the account needs: its approved devices
        # plus this zone, as the API computed them. Without the API's answer
        # there is nothing to price, so the picker lists no plans; the
        # open-source form below it still renders. Only those who can bill
        # the zone see the picker (products.html), so skip it for the rest.
        # The zone count is the approved zones plus this one, as on the
        # invoice form, so a plan too small for the account isn't listed.
        if ($can_bill_zone && defined $sub_data->{required_devices}) {
            my ($products, $groups, $group_list) =
              NP::Stripe::product_groups(($sub_data->{existing_zones} // 0) + 1,
                  $sub_data->{required_devices});
            if ($products->{error}) {
                warn "stripe gw error: ", $products->{error};

                # todo: show error?
            }
            else {
                $self->tpl_param('products_by_group',  $groups);
                $self->tpl_param('product_group_list', $group_list);
            }
        }
        elsif (!defined $sub_data->{required_devices}) {
            warn "no required_devices for zone $zone->{id_token}; listing no plans"
              . ( ($sub_status && $sub_status->{error})
                  ? " (API error: $sub_status->{error}, trace: "
                  . ($sub_status->{trace_id} || 'none') . ")"
                  : ""
              );
        }

        # show_products gates the plan picker on its own. limits_exceeded is
        # false for an account with no subscription at all (AccountCoverage
        # returns early on !HasLive), so $limits_ok alone left an uncovered
        # vendor with no way to buy a plan. An uncovered vendor now gets both
        # the picker and the open-source form; @subs decides which of the two
        # branches inside the picker block renders.
        $self->tpl_param('show_products' => 1)
          if $account_token
          && (!$sub_data->{has_live_subscription} || $sub_data->{limits_exceeded});

        unless ($limits_ok) {
            $self->tpl_param('need_subscription' => 1);
            if (@subs) {    # already have subscriptions, but it wasn't enough...
                warn "need upgrade";
                $self->tpl_param('need_upgrade' => 1);
            }
        }
    }

    if (@subs) {

        # https://stripe.com/docs/billing/subscriptions/overview#subscription-statuses

        # trialing: ok
        # active: ok++
        # incomplete: ok to proceed
        # incomplete_expired: not ok, "cancelled"
        # past_due: don't allow new zones
        # canceled: don't allow new zones,
        # unpaid: don't allow new zones, link to payment

        # todo:
        #  - help incomplete subscriptions along?

        # invoice.status
        #   open: show payment link?
        #   paid: all ok.

        my %sort = (
            'trialing'           => 2,
            'active'             => 1,
            'incomplete'         => 2,
            'incomplete_expired' => 4,
            'past_due'           => 3,
            'canceled'           => 4,
            'unpaid'             => 3,
        );

        @subs = sort {
                 $sort{$a->{status}} <=> $sort{$b->{status}}
              || $b->{created_on} cmp $a->{created_on}    # RFC3339 strings sort correctly
        } @subs;

        # If subscription on file, but plan has "max zones":
        # - ... Contact vendors@ to upgrade or change plan?

        $self->tpl_param('subscriptions', \@subs);

        return OK, $self->evaluate_template('tpl/vendor/show.html');

    }

    return OK, $self->evaluate_template('tpl/vendor/show.html');
}

sub render_settings {
    my $self = shift;

    my $id = $self->_get_id;

    my $errors;
    if ($self->request->method eq 'post') {
        return $self->redirect($self->manage_url('/manage/vendor')) unless $id;

        my %args = (
            auth     => $self->plain_cookie($self->user_cookie_name),
            account  => $self->current_account->{id_token},
            context  => $self->_get_request_context(),
            id_token => $id,
        );
        my $client_type = $self->req_param('client_type');
        $args{client_type} = $client_type if defined $client_type;

        my $result = update_vendor_zone_settings(%args);

        if ($result->{error}) {
            warn "API error in render_settings: "
              . $result->{error}
              . " (trace: "
              . ($result->{trace_id} || 'none') . ")";
            $errors = {general => $result->{error}, trace_id => $result->{trace_id}};
        }
        else {
            return $self->redirect(
                $self->manage_url(
                    '/manage/vendor/zone/settings',
                    {   id => $result->{data}{zone}{id_token},
                        a  => $self->current_account->{id_token},
                    }
                )
            );
        }
    }

    # The page shows the zone as it is now: after a failed save, the stored
    # value, not the one the form sent.
    my ($zone, $response) = $self->_load_zone_page($id, '');
    return @$response unless $zone;

    $self->tpl_param('errors',            $errors) if $errors;
    $self->tpl_param('vz',                $zone);
    $self->tpl_param('switch_back_until', _parse_api_time($zone->{switch_back_until}))
      if $zone->{switch_back_until};
    $self->tpl_param('is_vendor_admin', $self->user_is_vendor_admin ? 1 : 0);

    return OK, $self->evaluate_template('tpl/vendor/settings.html');
}

sub render_submit {
    my ($self, $checkout_zone_id) = @_;

    my $id = $checkout_zone_id // $self->_get_id;

    # Fetch zone via API
    my $result = get_vendor_zone(
        auth     => $self->plain_cookie($self->user_cookie_name),
        id_token => $id,
        context  => $self->_get_request_context(),
    );

    if ($result->{error}) {
        warn "API error getting vendor zone for submit: "
          . $result->{error}
          . " (trace: "
          . ($result->{trace_id} || 'none') . ")";
        return $self->redirect($self->manage_url('/manage/vendor'));
    }

    my $zone = $result->{data}{zone};

    return $self->render_zone($zone->{id_token})
      unless $zone->{status} eq 'New' || $zone->{status} eq 'Rejected';

    # Check subscription status for the zone's account
    my $account_token = $zone->{account_token};
    my $sub_status =
      $account_token
      ? get_account_subscription_status(
          $self->api_auth_params,
          account      => $account_token,
          device_count => $zone->{device_count},
      )
      : undef;
    my $sub_data = ($sub_status && !$sub_status->{error}) ? $sub_status->{data} : {};

    # Gate production submission on real coverage: a live subscription that is
    # within limits. limits_exceeded alone is false for an account with NO
    # subscription, so keying off it would let an uncovered vendor submit
    # straight to production with no claim. The opensource_request block
    # below is the other way to pass this gate.
    my $ok =
      (      $account_token
          && $sub_data->{has_live_subscription}
          && !$sub_data->{limits_exceeded}) ? 1 : 0;    # fail closed
    $self->tpl_param('have_subscription', $ok);
    my $errors;
    my $opensource_info = '';

    my $opensource_request =
      !defined $checkout_zone_id && $self->req_param('opensource_request');
    if ($opensource_request) {
        if (my $osinfo = $self->req_param('opensource_info')) {

            # todo: sanity check the data?
            $ok              = 1;
            $opensource_info = $osinfo;
        }
        else {
            $errors = {opensource_info => 'Please provide open source information'};
        }
    }

    unless ($ok) {
        if (!$errors) {

            # for products page if no accounts exist
            $self->tpl_param('need_subscription', 1);

            $errors->{missing_plan} =
              'Please choose a subscription plan or choose open source below'
              unless ($sub_data->{has_live_subscription});
        }

        # warn "errors ", Data::Dump::pp($errors);
        $self->tpl_param('errors', $errors);
        return $self->render_zone($zone->{id_token});
    }

    # Submit zone via API
    my $opensource_requested = $opensource_request ? JSON::XS::true : JSON::XS::false;
    my $submit_result        = submit_vendor_zone(
        $self->api_auth_params,
        account  => $self->current_account->{id_token},
        id_token => $id,
        content  => {
            opensource_requested => $opensource_requested,
            opensource_info      => $opensource_info,
        },
    );

    if ($submit_result->{error}) {
        warn "Failed to submit vendor zone: "
          . $submit_result->{error}
          . " (trace: "
          . ($submit_result->{trace_id} || 'none') . ")";
        $self->tpl_param(
            'errors',
            {   general  => $submit_result->{error},
                trace_id => $submit_result->{trace_id}
            }
        );
        return $self->render_zone($zone->{id_token});
    }

    # The API queues the email to the vendors address.
    $zone = $submit_result->{data}{zone};

    $self->tpl_param('vz', $zone);

    return OK, $self->evaluate_template('tpl/vendor/submitted.html');
}

sub render_edit {
    my $self = shift;
    my ($zone, $errors) = $self->_edit_zone;

    if ($errors) {
        $self->tpl_param('errors', $errors);
        warn "vendor form errors: ", pp($errors);
        return $self->render_form($zone);
    }

    # if no subscription, go to subscription page

    my $redirect = $self->manage_url(
        '/manage/vendor/zone',
        {   id   => $zone->{id_token},
            a    => $self->current_account->{id_token},
            mode => 'show'
        }
    );

    return $self->redirect($redirect);
}

sub render_edit_json {
    my $self = shift;
    my ($zone, $errors) = $self->_edit_zone;

    return OK, $json->encode({zone => $zone, errors => $errors}),
      'application/json; charset=utf-8';
}

sub _edit_zone {
    my $self = shift;

    my $id = $self->_get_id;
    $id = 0 if $id and $id eq 'new';

    my $zone_name = lc($self->req_param('zone_name') || '');
    $zone_name =~ s/[^a-z0-9-]+//g;

    # "acme.pool.ntp.org" is "acmepoolntporg" after the cleanup above;
    # the zone name is just the "acme" part.
    $zone_name =~ s/poolntporg$//;

    my %content = (
        zone_name           => $zone_name,
        organization_name   => $self->req_param('organization_name')   || '',
        request_information => $self->req_param('request_information') || '',
        device_information  => $self->req_param('device_information')  || '',
        contact_information => $self->req_param('contact_information') || '',
        device_count        => 0 + int($self->req_param('device_count') || 0),
    );

    # opensource / opensource_info are not part of the edit form; they are set
    # in the submit flow (render_submit). Sending opensource_info here would
    # blank a stored value and, for opensource zones, fail update validation.

    my %auth = (
        auth    => $self->plain_cookie($self->user_cookie_name),
        account => $self->current_account->{id_token},
        context => $self->_get_request_context(),
    );

    my $result;
    if ($id) {
        $result = update_vendor_zone(%auth, id_token => $id, content => \%content);
    }
    else {
        # request_vendor_zone keeps its flat shape (proto unchanged). Only send
        # the optional info fields when they have a value: an empty
        # contact_information would trip the vendor_admin-only guard for a
        # regular user creating a zone, and an empty device_information would
        # store "" instead of leaving the field unset.
        my %request = %content;
        for my $field (qw(device_information contact_information)) {
            delete $request{$field} unless length($request{$field} // '');
        }
        $result = request_vendor_zone(%auth, %request);
    }

    if ($result->{error}) {
        warn "API error in _edit_zone: "
          . $result->{error}
          . " (trace: "
          . ($result->{trace_id} || 'none') . ")";

        my $zone;
        if ($id) {
            my $fetch = get_vendor_zone(
                auth     => $self->plain_cookie($self->user_cookie_name),
                id_token => $id,
                context  => $self->_get_request_context(),
            );
            $zone = $fetch->{data} ? $fetch->{data}{zone} : undef;
        }
        return $zone, {general => $result->{error}, trace_id => $result->{trace_id}};
    }

    return $result->{data}{zone};
}

# _checkout_matches_zone tells whether the Checkout session was started for
# this zone of this account: 'match', 'mismatch', or 'unknown' when the
# gateway call failed or its answer has no return URL. It warns for
# 'mismatch' and 'unknown' and renders nothing.
sub _checkout_matches_zone {
    my ($session_id, $account_token, $zone_id) = @_;
    my $result = NP::Stripe::checkout_session_data($session_id);
    if ($result->{error}) {
        warn "Failed to verify checkout return URL for session $session_id: "
          . $result->{error};
        return 'unknown';
    }

    # Stripe stores this URL when the server creates the Checkout session.
    my $success_url = $result->{debug} && $result->{debug}{success_url};
    unless ($success_url) {
        warn "checkout session $session_id: the gateway sent no success_url";
        return 'unknown';
    }

    my $url = URI->new($success_url);
    my %params =
      ($url->scheme // '') =~ /\Ahttps?\z/ && $url->path eq '/manage/vendor/plan'
      ? $url->query_form
      : ();
    return 'match'
      if %params
      && !exists $params{existing_zones}
      && ($params{a}  // '') eq $account_token
      && ($params{id} // '') eq $zone_id;

    warn "checkout session $session_id was not started for zone $zone_id"
      . " of account $account_token";
    return 'mismatch';
}

sub _update_subscription {
    my ($self, $account, $session_id, $zone_id) = @_;

    my $result = NP::Stripe::complete_checkout($session_id);

    if ($result->{error}) {

        # The error carries the gateway's request ID.
        warn "Failed to complete checkout session $session_id: $result->{error}";

        # Stripe only sends the vendor back here after the payment, so say
        # so. checkout/complete reads the session from Stripe again, so the
        # same return URL can finish it.
        $self->tpl_param('checkout_retry_url',
            $self->_checkout_return_url($zone_id, $session_id));
        return 500, $self->evaluate_template('tpl/vendor/checkout_unrecorded.html');
    }

    my $subscription = $result->{subscription};
    my $live         = $subscription && $subscription->{live_subscription};

    # The gateway saved the subscription to the account Stripe named.
    # Require that account before redirecting or continuing zone submission.
    # A subscription that isn't live may come without an account; one that
    # names another account is refused the same way.
    my $token = $result->{account_token} // '';
    if (($live || $token) && $token ne ($account->{id_token} // '')) {
        warn
          "checkout session $session_id belongs to account $token, not $account->{id_token}";
        $self->tpl_param('checkout_state', 'other_account');
        return 409, $self->evaluate_template('tpl/vendor/checkout_pending.html');
    }

    my $status = $subscription ? $subscription->{status} : undef;
    $self->tpl_param('checkout_status', $status);

    # Some payment methods confirm after Stripe sends the vendor back; the
    # subscription is incomplete until they do. The API counts an
    # incomplete subscription as live, so this comes first: the zone waits
    # for the payment. Loading the same return URL again asks the gateway
    # again.
    if (($status // '') eq 'incomplete') {
        warn "checkout session $session_id: payment not confirmed yet";
        $self->tpl_param('checkout_state', 'pending');
        $self->tpl_param('checkout_retry_url',
            $self->_checkout_return_url($zone_id, $session_id));
        return OK, $self->evaluate_template('tpl/vendor/checkout_pending.html');
    }

    if ($live) {
        if ($zone_id) {
            my $binding = _checkout_matches_zone($session_id, $token, $zone_id);
            return $self->render_submit($zone_id) if $binding eq 'match';

            # The subscription is saved, but this session couldn't be
            # tied to the zone. Show the zone so the vendor can submit
            # it themselves.
            if ($binding eq 'unknown') {
                $self->tpl_param('checkout_msg',
                    "Your payment went through. Submit the zone below to finish.");
                return $self->render_zone($zone_id);
            }
        }
        return $self->redirect($self->manage_url('/manage/vendor', {a => $token}));
    }

    # No subscription (the vendor left Stripe's page without paying: it
    # sends them back to the same URL either way), or one that won't
    # become live (incomplete_expired, canceled). The session is done, so
    # the vendor starts a new checkout.
    warn "checkout session $session_id: subscription status "
      . ($status // 'none (no subscription)');
    $self->tpl_param('checkout_state', 'ended');
    $self->tpl_param('checkout_back_url',
          $zone_id
        ? $self->manage_url('/manage/vendor/zone', {id => $zone_id})
        : $self->manage_url('/manage/vendor/plan/existing'));
    return OK, $self->evaluate_template('tpl/vendor/checkout_pending.html');
}

# _checkout_return_url is the URL Stripe sends the vendor back to after
# Checkout, for the zone (or the existing zones), with the session when
# there is one.
sub _checkout_return_url {
    my ($self, $zone_id, $session_id) = @_;
    return $self->manage_url(
        '/manage/vendor/plan',
        {   ($session_id ? (session_id => $session_id) : ()),
            ($zone_id    ? (id         => $zone_id)    : (existing_zones => 1)),
        }
    );
}

# _stripe_customer_email returns the email address for the account's new
# Stripe customer, or undef and the error to show. The API decides whose
# address it is (a member's) and who may start the checkout.
#
# Called before the customer is created, so a refusal leaves no unused
# customer in Stripe.
sub _stripe_customer_email {
    my ($self, $account) = @_;

    my $result = get_stripe_customer_email(
        $self->api_auth_params,
        account        => $account->{id_token},
        expected_codes => ['failed_precondition', 'permission_denied'],
    );
    return $result->{data}{email} unless $result->{error};

    my $code = $result->{connect_code} // '';

    # The API's message says why: no member to bill, or several.
    return undef, $result->{error} if $code eq 'failed_precondition';
    return undef, "You do not have access to this account."
      if $code eq 'permission_denied';

    warn "Failed to get the Stripe customer email: "
      . $result->{error}
      . " (trace: "
      . ($result->{trace_id} || 'none') . ")";
    return undef, "Could not start checkout; please try again.";
}

sub _render_checkout_error {
    my ($self, $message, $back_url, $status) = @_;
    $self->tpl_param('checkout_error',    $message);
    $self->tpl_param('checkout_back_url', $back_url);
    return $status // OK, $self->evaluate_template('tpl/vendor/checkout_error.html');
}

sub render_subscription {
    my $self = shift;

    my $account = $self->current_account;
    return FORBIDDEN unless $account && $account->{permissions}{can_manage_billing};

    $self->tpl_param('account' => $account);

    my $existing_zones = $self->req_param('existing_zones');
    if (defined $existing_zones) {
        return 400 if $existing_zones ne '1' || defined $self->req_param('id');
    }

    my $id = $self->_get_id;
    if (my $session_id = $self->req_param('session_id')) {
        return 400
          unless $self->request->uri eq '/manage/vendor/plan'
          && $self->request->method eq 'get'
          && ($existing_zones || $id);
        return $self->_update_subscription($account, $session_id, $id);
    }

    my $zone;

    # Fetch zone via API if ID provided
    if ($id) {
        my $result = get_vendor_zone(
            auth     => $self->plain_cookie($self->user_cookie_name),
            id_token => $id,
            context  => $self->_get_request_context(),
        );

        if ($result->{error}) {
            warn "API error getting vendor zone for subscription: "
              . $result->{error}
              . " (trace: "
              . ($result->{trace_id} || 'none') . ")";
        }
        else {
            $zone = $result->{data}{zone};
        }
    }

    my $product_id     = $self->req_param('product_id') || '';
    my $price_id       = $self->req_param('price_id')   || '';
    my $create_session = $self->request->uri eq '/manage/vendor/plan/create_session';
    return 400 if $create_session && !$existing_zones && !$zone;

    my $checkout_back_url;
    if ($existing_zones) {
        $checkout_back_url = $self->manage_url('/manage/vendor/plan/existing');
    }
    elsif ($zone) {
        $checkout_back_url =
          $self->manage_url('/manage/vendor/zone', {id => $zone->{id_token}});
    }
    elsif ($product_id) {
        $checkout_back_url =
          $self->manage_url('/manage/vendor/plan', {product_id => $product_id});
    }
    else {
        $checkout_back_url = $self->manage_url('/manage/vendor');
    }

    my $checkout_unavailable = "Checkout is temporarily unavailable.";

    if ($create_session && !($product_id && $price_id)) {
        return $self->_render_checkout_error("Choose a plan to continue.",
            $checkout_back_url);
    }

    # choosing a product
    if ($product_id) {
        my $zone_count       = 1;
        my $required_devices = 0;
        if ($existing_zones) {
            my $status = $self->_purchase_status($account, 0);
            if (my $error = _existing_plan_error($status)) {
                return $self->_render_checkout_error($error, $checkout_back_url);
            }
            $zone_count       = $status->{existing_zones};
            $required_devices = $status->{required_devices};
            unless ($required_devices && $required_devices > 0) {
                return $self->_render_checkout_error(
                    "Please confirm your device count before starting a subscription.",
                    $checkout_back_url
                );
            }
        }
        elsif ($zone) {

            # The session charges the current account's Stripe customer, so
            # the zone it is priced for has to be that account's. A zone URL
            # without the zone's own a= leaves current_account as the
            # viewer's own account (vendor admins reach any zone that way),
            # and the subscription would land on the wrong account.
            unless (_zone_in_account($zone, $account)) {
                warn "refusing checkout for zone "
                  . ($zone->{id_token} // 'none')
                  . " of account "
                  . ($zone->{account_token} // 'none')
                  . " from account "
                  . ($account->{id_token} // 'none');
                return FORBIDDEN;
            }

            (my $status, $zone_count) = $self->_zone_purchase_status($account, $zone);
            $required_devices = $status && $status->{required_devices};

            # An answer without the number is not one to price a tiered
            # checkout from: 0 + undef would quietly buy a quantity of 0.
            # render_zone makes the same check before listing plans.
            unless (defined $required_devices) {
                warn "no required_devices for zone "
                  . ($zone->{id_token} // 'none')
                  . "; refusing checkout";
                return $self->_render_checkout_error($checkout_unavailable,
                    $checkout_back_url);
            }
        }

        my ($products) = NP::Stripe::product_groups($zone_count, $required_devices);

        if ($products->{error}) {
            return $self->_render_checkout_error($checkout_unavailable,
                $checkout_back_url, 500)
              if $create_session;
            return 500;
        }

        my ($product) =
          grep { $_->{ID} eq $product_id } @{$products->{Products}};
        $self->tpl_param('pr', $product);

        if ($create_session) {
            my ($plan) =
              grep { $_->{ID} eq $price_id } @{$product ? $product->{Plans} : []};
            unless ($product && $product->{Available} && $plan && $plan->{Available}) {
                return $self->_render_checkout_error("That plan is unavailable.",
                    $checkout_back_url);
            }

            # Tiered prices use the device total from the API. Flat prices use one item.
            my $quantity = $plan->{tiered} ? 0 + $required_devices : 1;

            unless ($account->{stripe_customer_id}) {
                my ($email, $email_error) = $self->_stripe_customer_email($account);
                unless ($email) {
                    return $self->_render_checkout_error($email_error
                          // $checkout_unavailable,
                        $checkout_back_url,);
                }

                my $customer = NP::Stripe::create_customer(
                    email       => $email,
                    name        => $account->{name},
                    description => $account->{organization_name},

                    account_id  => $account->{id_token},
                    account_url =>
                      $self->manage_url('/manage/vendor', {a => $account->{id_token}}),
                );

                # Without a saved customer id Stripe would mint a second,
                # unlinked customer and checkout/complete would fail after the
                # vendor has paid, so both failures stop here instead.
                unless ($customer && $customer->{id}) {
                    warn "Failed to create stripe customer: ",
                      (($customer && $customer->{error}) || 'no id returned');
                    return $self->_render_checkout_error($checkout_unavailable,
                        $checkout_back_url);
                }

                # The API saves the customer's email for the billing block.
                # An empty billing_email is InvalidArgument, an unset one
                # leaves the saved copy alone, so send it only when stripe-gw
                # answered one.
                my %billing_email =
                    (defined $customer->{email} && length $customer->{email})
                  ? (billing_email => $customer->{email})
                  : ();
                my $update_result = update_account_stripe_customer(
                    $self->api_auth_params,
                    account            => $account->{id_token},
                    stripe_customer_id => $customer->{id},
                    %billing_email,
                );
                if ($update_result->{error}) {
                    warn "Failed to update stripe_customer_id: "
                      . $update_result->{error}
                      . " (trace: "
                      . ($update_result->{trace_id} || 'none') . ")";
                    return $self->_render_checkout_error(
                        "We couldn't save the billing details.",
                        $checkout_back_url,);
                }

                # Update local copy for immediate use
                $account->{stripe_customer_id} = $customer->{id};
            }

            my $return_url =
              $self->_checkout_return_url($existing_zones ? undef : $zone->{id_token});

            my %args = (
                price_id => $price_id,
                quantity => $quantity,

                environment => $self->deployment_mode,
                account_id  => $account->{id_token},

                customer_id => $account->{stripe_customer_id},
                email       => $self->user->{email},

                return_url => $return_url,
            );

            my $session = NP::Stripe::create_session(%args);
            if ($session->{error}) {
                warn "create session error: ", $session->{error};
                return $self->_render_checkout_error($session->{error},
                    $checkout_back_url);
            }
            return $self->redirect($session->{url});
        }

        return OK, $self->evaluate_template('tpl/vendor/subscription.html');
    }

    warn "customer id: ", $account->{stripe_customer_id};

    # Decorative: degrade gracefully rather than replacing the plan page with a
    # bare error response on a transient blip.
    my $subs_result = get_account_subscriptions($self->api_auth_params,
        account => $self->current_account->{id_token},);
    if ($subs_result->{data} && $subs_result->{data}{subscriptions}) {
        $self->tpl_param('subscriptions', $subs_result->{data}{subscriptions});
    }

    return OK, $self->evaluate_template('tpl/vendor/subscription.html');

}

# render_plan_upgrade sends the vendor to Stripe's billing portal to raise
# the quantity on their tiered subscription. The subscription and quantity
# come from the API's upgrade offer, fetched again here; the form only names
# the zone. Account members and vendor admins may upgrade a plan for a zone
# in the selected account, which supplies the Stripe customer.
sub render_plan_upgrade {
    my $self = shift;

    my $account = $self->current_account;
    return FORBIDDEN unless $account && $account->{permissions}{can_manage_billing};

    my $id = $self->_get_id
      or return $self->redirect($self->manage_url('/manage/vendor'));

    my $result = get_vendor_zone(
        auth     => $self->plain_cookie($self->user_cookie_name),
        id_token => $id,
        context  => $self->_get_request_context(),
    );
    if ($result->{error}) {
        warn "API error getting vendor zone for upgrade: "
          . $result->{error}
          . " (trace: "
          . ($result->{trace_id} || 'none') . ")";
        return $self->redirect($self->manage_url('/manage/vendor'));
    }
    my $zone = $result->{data}{zone};

    # The offer describes the zone's account and the portal session uses the
    # current account's Stripe customer, so the two must be the same account.
    unless (_zone_in_account($zone, $account)) {
        warn "refusing upgrade for zone "
          . ($zone->{id_token} // 'none')
          . " of account "
          . ($zone->{account_token} // 'none')
          . " from account "
          . ($account->{id_token} // 'none');
        return FORBIDDEN;
    }

    my $zone_url = $self->manage_url('/manage/vendor/zone', {id => $zone->{id_token}});

    my $status = get_account_subscription_status(
        $self->api_auth_params,
        account      => $zone->{account_token},
        device_count => $zone->{device_count},
    );
    if ($status->{error}) {
        warn "API error getting subscription status for upgrade: "
          . $status->{error}
          . " (trace: "
          . ($status->{trace_id} || 'none') . ")";
        return $self->redirect($zone_url);
    }

    # No offer any more (the zone changed, or the plan already covers it):
    # the zone page shows what applies now.
    my $upgrade = $status->{data}{upgrade}
      or return $self->redirect($zone_url);

    my $session = NP::Stripe::upgrade_session(
        customer_id     => $account->{stripe_customer_id} // '',
        subscription_id => $upgrade->{stripe_subscription_id},
        quantity        => $upgrade->{quantity},
        return_url      => $self->manage_url(
            '/manage/vendor/plan/upgraded',
            {   id              => $zone->{id_token},
                subscription_id => $upgrade->{stripe_subscription_id},
            }
        ),
        cancel_url => $zone_url,
    );
    unless ($session->{url} && !$session->{error}) {
        warn "stripe-gw refused the upgrade for zone $zone->{id_token}: "
          . ($session->{error} || 'no url returned');
        $self->tpl_param('upgrade_refused' => 1);
        return $self->render_zone($zone->{id_token});
    }

    return $self->redirect($session->{url});
}

# render_plan_upgraded is where the billing portal sends the vendor after a
# confirmed upgrade. stripe-gw syncs the subscription with the webhook's own
# code, so the zone page shows the new limits without waiting for the
# webhook. A failed sync is an error response, as a failed checkout is in
# _update_subscription; the payment has gone through and the webhook writes
# the same row when it arrives.
sub render_plan_upgraded {
    my $self = shift;

    my $account = $self->current_account;
    return FORBIDDEN unless $account && $account->{permissions}{can_manage_billing};

    my $id = $self->_get_id
      or return $self->redirect($self->manage_url('/manage/vendor'));

    my $subscription_id = $self->req_param('subscription_id') // '';
    unless ($subscription_id =~ m/^sub_\w+$/) {
        warn "upgrade return for zone $id without a valid subscription_id";
        return 400, "Invalid upgrade return link";
    }

    # NP::Stripe's error carries stripe-gw's request id.
    my $r = NP::Stripe::sync_subscription(
        subscription_id => $subscription_id,
        customer_id     => $account->{stripe_customer_id} // '',
    );
    if ($r->{error}) {
        warn "Failed to sync upgraded subscription $subscription_id: $r->{error}";
        return 500, "Your payment went through. Your plan will update shortly.";
    }

    return $self->redirect($self->manage_url('/manage/vendor/zone', {id => $id}));
}

# _may_invoice reports whether the user may invoice for $account: a vendor
# admin who may manage billing there. The API checks the same again.
sub _may_invoice {
    my ($self, $account) = @_;
    return
         $account
      && $self->user_is_vendor_admin
      && $account->{permissions}{can_manage_billing};
}

# _can_invoice reports whether to offer the invoice action: the user may
# invoice for the selected account, which has no live subscription. Given no
# answer from the status lookup it offers nothing; the API refuses the rest.
sub _can_invoice {
    my ($self, $status) = @_;
    return 0 unless $self->_may_invoice($self->current_account);
    return _live_subscription_error($status, 1) ? 0 : 1;
}

# _invoice_account returns the selected account when the user may invoice
# for it.
sub _invoice_account {
    my $self    = shift;
    my $account = $self->current_account;
    return undef unless $self->_may_invoice($account);
    $self->tpl_params->{page}->{is_vendor} = 1;
    return $account;
}

# _capi_failure logs a failed API call with its trace ID and returns the
# errors hashref the vendor templates show.
sub _capi_failure {
    my ($what, $result) = @_;
    warn "$what: "
      . $result->{error}
      . " (trace: "
      . ($result->{trace_id} || 'none') . ")";
    return {general => $result->{error}, trace_id => $result->{trace_id}};
}

# _invoice_input reads the invoice form. It returns ($form, $terms, $error):
# $form holds the values as entered, to show the form or the preview again;
# $terms is the InvoiceTerms for the API; $error is a message for a value
# that isn't a number where it has to be one, or for a missing country.
# Everything else is the API's to check.
#
# The confirm step posts these same values back and not the terms the
# preview resolved: the preview always has a quantity, and the API refuses
# one on standard terms.
sub _invoice_input {
    my $self = shift;

    my %form;
    for my $field (qw(terms price_id billing_email promotion_code origin_zone quantity),
        @INVOICE_TAX_FIELDS)
    {
        my $value = $self->req_param($field) // '';
        $value =~ s/\A\s+|\s+\z//g;
        $form{$field} = $value;
    }
    $form{days_until_due} = $self->req_param('days_until_due') // '';
    $form{save_as_draft}  = $self->req_param('save_as_draft') ? 1 : 0;
    $form{zones}          = [grep {length} $self->request->req_params->get_all('zone')];

    return \%form, undef, "Choose the payment terms from the list."
      unless $form{days_until_due} =~ m/\A\d+\z/;

    my $negotiated = $form{terms} eq 'negotiated';
    return \%form, undef, "The quantity must be a whole number of devices."
      if $negotiated && length $form{quantity} && $form{quantity} !~ m/\A\d+\z/;

    my %terms = (
        terms          => $AGREEMENT_TERMS{$form{terms}} // 'AGREEMENT_TERMS_UNSPECIFIED',
        price_id       => $form{price_id},
        billing_email  => $form{billing_email},
        days_until_due => 0 + $form{days_until_due},
        save_as_draft  => $form{save_as_draft} ? JSON::XS::true : JSON::XS::false,
    );
    $terms{promotion_code} = $form{promotion_code}        if length $form{promotion_code};
    $terms{origin_vendor_zone_token} = $form{origin_zone} if length $form{origin_zone};

    if ($negotiated) {
        $terms{vendor_zone_tokens} = $form{zones};
        $terms{quantity}           = 0 + int($form{quantity}) if length $form{quantity};
    }

    my ($tax_terms, $tax_error) = invoice_tax_terms(\%form);
    return \%form, undef, $tax_error if $tax_error;
    %terms = (%terms, %$tax_terms);

    return \%form, \%terms, undef;
}

# _invoice_form_zones lists the zones the negotiated terms can cover: the
# account's approved zones and the zone the agreement is for. $checked lists
# the zone tokens to check when the form is shown again; without it all are
# checked.
sub _invoice_form_zones {
    my ($self, $account, $origin, $checked) = @_;

    my $result = list_vendor_zones(
        $self->api_auth_params,
        account => $account->{id_token},
        context => $self->_get_request_context(),
    );
    return undef, $result unless $result->{data} && !$result->{error};

    my @rows = grep { $_->{status} eq 'Approved' } @{$result->{data}{zones} || []};
    push @rows, $origin
      if $origin
      && $origin->{status} ne 'Approved'
      && !grep { $_->{id_token} eq $origin->{id_token} } @rows;

    my %checked = map { $_ => 1 } @{$checked || []};
    my @zones   = map {
        {   id_token     => $_->{id_token},
            zone_name    => $_->{zone_name},
            device_count => $_->{device_count},
            checked      => $checked ? ($checked{$_->{id_token}} ? 1 : 0) : 1,
        }
    } @rows;
    return \@zones;
}

# render_invoice_form shows the form for an invoiced subscription, or, given
# the entered values and an error from the API or the page, shows it again.
# With id= it is for that New or Pending zone, which negotiated terms cover
# with the account's approved zones.
sub render_invoice_form {
    my ($self, $form, $errors) = @_;

    my $account = $self->_invoice_account or return FORBIDDEN;

    my $first_showing = !$form;
    $form ||= {
        terms          => 'standard',
        days_until_due => 30,
        save_as_draft  => 0,
        origin_zone    => $self->_get_id // '',
    };

    my $origin;
    if (length $form->{origin_zone}) {
        my $result = get_vendor_zone(
            $self->api_auth_params,
            id_token => $form->{origin_zone},
            context  => $self->_get_request_context(),
        );
        if ($result->{error}) {
            if ($result->{code} == 404 || $result->{code} == 403) {
                return $self->redirect($self->manage_url('/manage/vendor'));
            }
            _capi_failure("API error getting vendor zone for invoice", $result);
            return $result->{code};
        }
        $origin = $result->{data}{zone};
        return FORBIDDEN unless _zone_in_account($origin, $account);
        $form->{origin_zone} = $origin->{id_token};
        $self->tpl_param('origin', $origin);
    }

    $self->tpl_param('f',              $form);
    $self->tpl_param('days_until_due', \@DAYS_UNTIL_DUE);
    $self->tpl_param('account',        $account);

    # Without the account's status there is nothing to say about it, and an
    # account with a live subscription can't be invoiced.
    my ($status, $price_zones) = $self->_zone_purchase_status($account, $origin);
    if (my $unavailable =
        _live_subscription_error($status, "Invoicing is temporarily unavailable."))
    {
        $errors ||= {general => $unavailable};
        $self->tpl_param('errors',           $errors);
        $self->tpl_param('form_unavailable', 1);
        return OK, $self->evaluate_template('tpl/vendor/invoice_form.html');
    }

    my ($zones, $zones_result) =
      $self->_invoice_form_zones($account, $origin, $form->{zones});
    unless ($zones) {
        return $self->capi_error_status($zones_result, undef);
    }
    $self->tpl_param('zones', $zones);

    # Every plan, whatever the zone and device counts: the API checks the
    # plan against the account for standard terms. The prices shown are for
    # what standard terms cover: the approved zones and the origin zone.
    # required_devices already counts the origin zone's devices.
    my $price_devices = $status->{required_devices};
    my ($products, $groups, $group_list) =
      NP::Stripe::product_groups($price_zones, $price_devices);
    if ($products->{error}) {
        $errors ||= {general => "The plans are temporarily unavailable."};
        $self->tpl_param('form_unavailable', 1);
    }
    else {
        $self->tpl_param('products_by_group',  $groups);
        $self->tpl_param('product_group_list', $group_list);
        $self->tpl_param('price_zones',        $price_zones);
        $self->tpl_param('price_devices',      $price_devices);
    }

    # The first showing starts from the address, VAT ID and legal name Stripe
    # has for the account's customer. Saving replaces what Stripe has with
    # the form's fields, so without them the form isn't offered: blank
    # fields would remove the customer's VAT ID and address.
    if ($first_showing && !$errors) {
        my $result = get_invoice_customer_details($self->api_auth_params,
            account => $account->{id_token},);
        if ($result->{error}) {
            my $failure =
              _capi_failure("Failed to read the customer's billing details", $result);
            $errors = {
                %$failure,
                general =>
                  "Could not read the billing details Stripe has for this account ("
                  . $result->{error}
                  . "). Reload the page to try again.",
            };
            $self->tpl_param('form_unavailable', 1);
        }
        else {
            %$form = (%$form, customer_form_fields($result->{data}));
        }
    }

    $self->tpl_param('errors', $errors) if $errors;
    return OK, $self->evaluate_template('tpl/vendor/invoice_form.html');
}

# render_invoice_preview asks the API what the first invoice would be and
# shows it, with the confirm form.
sub render_invoice_preview {
    my $self = shift;

    my $account = $self->_invoice_account or return FORBIDDEN;

    my ($form, $terms, $error) = $self->_invoice_input;
    return $self->render_invoice_form($form, {general => $error}) if $error;

    my $result = preview_invoiced_subscription(
        $self->api_auth_params,
        account => $account->{id_token},
        terms   => $terms,
    );
    if ($result->{error}) {
        return $self->render_invoice_form($form,
            _capi_failure("Failed to preview the invoice", $result));
    }

    return $self->_render_invoice_preview($form, $result->{data}{preview});
}

sub _render_invoice_preview {
    my ($self, $form, $preview, $errors, $notice) = @_;

    $self->tpl_param('f',                  $form);
    $self->tpl_param('preview',            $preview);
    $self->tpl_param('preview_json',       $preview_json->encode($preview));
    $self->tpl_param('account',            $self->current_account);
    $self->tpl_param('invoice_tax_fields', \@INVOICE_TAX_FIELDS);
    $self->tpl_param('errors',             $errors) if $errors;
    $self->tpl_param('notice',             $notice) if $notice;
    return OK, $self->evaluate_template('tpl/vendor/invoice_preview.html');
}

# render_invoice_create confirms the preview. The API creates the
# subscription and has Stripe issue the first invoice, unless the price has
# changed since the preview.
sub render_invoice_create {
    my $self = shift;

    my $account = $self->_invoice_account or return FORBIDDEN;

    my ($form, $terms, $error) = $self->_invoice_input;
    return 400 unless $terms;

    my %reviewed;
    for my $field (qw(reviewed_amount_due reviewed_recurring_amount)) {
        my $value = $self->req_param($field) // '';
        return 400 unless $value =~ m/\A\d+\z/;
        $reviewed{$field} = 0 + int($value);
    }
    my $currency   = $self->req_param('reviewed_currency') // '';
    my $request_id = $self->req_param('request_id')        // '';
    return 400 unless length $currency && length $request_id;
    my $preview = eval { $preview_json->decode($self->req_param('preview_json') // '') };
    return 400 unless ref $preview eq 'HASH';

    my $result = create_invoiced_subscription(
        $self->api_auth_params,
        account                      => $account->{id_token},
        request_id                   => $request_id,
        terms                        => $terms,
        reviewed_amount_due          => $reviewed{reviewed_amount_due},
        reviewed_recurring_amount    => $reviewed{reviewed_recurring_amount},
        reviewed_currency            => $currency,
        confirm_billing_email_change => $self->req_param('confirm_billing_email_change')
        ? JSON::XS::true
        : JSON::XS::false,
    );
    if ($result->{error}) {
        return $self->_render_invoice_preview($form, $preview,
            _capi_failure("Failed to create the invoiced subscription", $result));
    }

    my $data = $result->{data};
    if ($data->{created}) {
        my $subscription = $data->{subscription} || {};
        if ($form->{save_as_draft}) {

            # The link to the draft is for this page only: carried in a
            # query string it would be a link anyone could write.
            $self->tpl_param('invoice_msg', 'draft');
            $self->tpl_param('invoice_draft_link',
                $subscription->{first_invoice_dashboard_link});
            return $self->render_zones;
        }
        return $self->redirect(
            $self->manage_url(
                '/manage/vendor', {a => $account->{id_token}, msg => 'invoice_sent'}
            )
        );
    }

    if (my $fresh = $data->{fresh_preview}) {
        return $self->_render_invoice_preview($form, $fresh, undef,
            "The price changed since you reviewed it. Check it again before sending.");
    }

    warn "CreateInvoicedSubscription answered neither created nor a fresh preview";
    return $self->_render_invoice_preview($form, $preview,
        {general => "The invoice was not created. Try again."});
}

sub render_billing {
    my $self = shift;

    my $account = $self->current_account;
    return FORBIDDEN unless $account && $account->{permissions}{can_manage_billing};

    # billing_return makes the overview read the email the vendor may have
    # changed in the portal.
    my $return_url = $self->manage_url('/manage/vendor',
        {a => $account->{id_token}, billing_return => 1});

    # billing_portal_url logs the gateway's error.
    my $portal_url =
      NP::Stripe::billing_portal_url($account->{stripe_customer_id}, $return_url);
    unless ($portal_url) {
        warn "no billing portal URL for account $account->{id_token}";
        $self->tpl_param('checkout_error_title', 'Could not open the billing portal');
        return $self->_render_checkout_error(
            "The billing portal is temporarily unavailable.",
            $self->manage_url('/manage/vendor', {a => $account->{id_token}}), 503);
    }

    return $self->redirect($portal_url);
}

sub render_admin {
    my $self = shift;

    return $self->redirect("/manage/vendor")
      unless $self->user_is_vendor_admin;

    # Checked before the approve and reject handling, so a bad view never
    # changes a zone.
    my $view_name = $self->req_param('view') // 'pending';
    my $view      = $ADMIN_VIEWS{$view_name} or return 400;

    $self->tpl_params->{page}->{is_vendor_admin} = 1;

    if (my $id = $self->_get_id) {

        # Fetch zone via API
        my $result = get_vendor_zone(
            auth     => $self->plain_cookie($self->user_cookie_name),
            id_token => $id,
            context  => $self->_get_request_context(),
        );

        if (my $status = $self->capi_error_status($result, $result->{data}{zone})) {
            warn "API error getting vendor zone for admin: "
              . $result->{error}
              . " (trace: "
              . ($result->{trace_id} || 'none') . ")"
              if $result->{error};
            return $status;
        }

        my $zone = $result->{data}{zone};

        if ($self->req_param('show')) {
            return $self->render_zone($id, 'show');
        }

        # The actions below change the zone, so they run only for a POST,
        # where manage_dispatch has checked the auth_token. A GET with these
        # parameters shows the pending list and changes nothing.
        my $is_post = $self->request->method eq 'post';

        if ($is_post && $self->req_param('add_agreement_zone')) {

            # Cover the zone in the account's negotiated agreement, so it can
            # be approved. The page shows the zone again either way.
            my $add_result = add_agreement_zone(
                $self->api_auth_params,
                account           => $zone->{account_token},
                vendor_zone_token => $zone->{id_token},
            );

            if ($add_result->{error}) {
                $self->tpl_param(
                    'errors',
                    _capi_failure(
                        "Failed to add the zone to the agreement", $add_result
                    )
                );
            }
            else {
                $self->tpl_param(
                    'agreement_msg' => $zone->{zone_name} . ' added to the agreement');
            }
            return $self->render_zone($id, 'show');
        }

        my $status_param = $is_post && $self->req_param('status_change');
        if ($status_param) {
            if ($zone->{status} eq 'Pending' and $status_param =~ m/^Reject/) {

                # Send undef (not '') for a blank reason so the API leaves
                # rejection_reason NULL rather than storing an empty string.
                my $rejection_reason = $self->req_param('rejection_reason');
                $rejection_reason = undef
                  unless defined $rejection_reason && length $rejection_reason;

                # Reject zone via API
                my $update_result = update_vendor_zone_status(
                    auth                => $self->plain_cookie($self->user_cookie_name),
                    context             => $self->_get_request_context(),
                    id_token            => $zone->{id_token},
                    status              => 'Rejected',
                    opensource_approved => JSON::XS::false,
                    rejection_reason    => $rejection_reason,
                );

                if ($update_result->{error}) {
                    warn "Failed to reject vendor zone: "
                      . $update_result->{error}
                      . " (trace: "
                      . ($update_result->{trace_id} || 'none') . ")";
                    $self->tpl_param(
                        'errors',
                        {   general  => $update_result->{error},
                            trace_id => $update_result->{trace_id}
                        }
                    );
                }
                else {
                    $zone = $update_result->{data}{zone};
                    $self->tpl_param("msg" => $zone->{zone_name}
                          . ' rejected. No email was sent to the vendor.');
                }
            }
            elsif ( $zone->{status} =~ m/(Pending|Rejected)/
                and $status_param =~ m/^Approve/)
            {
                # Send undef (not '') for a blank reason, as for the
                # rejection note. The API decides whether this approval needs
                # one.
                my $early_reason = $self->req_param('approve_before_payment_reason');
                $early_reason = undef
                  unless defined $early_reason && length $early_reason;

                # Approve zone via API
                my $update_result = update_vendor_zone_status(
                    auth                => $self->plain_cookie($self->user_cookie_name),
                    context             => $self->_get_request_context(),
                    id_token            => $zone->{id_token},
                    status              => 'Approved',
                    opensource_approved => $self->req_param('opensource_grant')
                    ? JSON::XS::true
                    : JSON::XS::false,
                    approve_before_payment_reason => $early_reason,
                );

                if ($update_result->{error}) {
                    warn "Failed to approve vendor zone: "
                      . $update_result->{error}
                      . " (trace: "
                      . ($update_result->{trace_id} || 'none') . ")";
                    $self->tpl_param(
                        'errors',
                        {   general  => $update_result->{error},
                            trace_id => $update_result->{trace_id}
                        }
                    );

                    # Show the zone again, with the reason field, rather than
                    # the pending list.
                    return $self->render_zone($id, 'show');
                }
                else {
                    # The API queues the approval email to the account's users.
                    $zone = $update_result->{data}{zone};

                    $self->tpl_param("msg" => $zone->{zone_name} . ' approved');
                }
            }
        }
    }

    my $query = $self->req_param('q');
    $query = undef unless defined $query && length $query;
    $self->tpl_param(view         => $view_name);
    $self->tpl_param(view_heading => $view->{heading});
    $self->tpl_param(query        => $query);

    my $list_result = list_vendor_accounts_admin(
        auth    => $self->plain_cookie($self->user_cookie_name),
        context => $self->_get_request_context(),
        view    => $view->{api},
        (defined $query ? (query => $query) : ()),
    );

    if ($list_result->{error}) {
        warn "Failed to list vendor accounts: "
          . $list_result->{error}
          . " (trace: "
          . ($list_result->{trace_id} || 'none') . ")";

        # The approve and reject handling above uses errors; the list's
        # error is shown on its own.
        $self->tpl_param(
            list_errors => {
                general  => $list_result->{error},
                trace_id => $list_result->{trace_id}
            }
        );
    }
    else {
        $self->tpl_param(accounts => $list_result->{data}{accounts});
    }

    return OK, $self->evaluate_template('tpl/vendor/admin.html');
}

1;
