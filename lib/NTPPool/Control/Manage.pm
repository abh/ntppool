package NTPPool::Control::Manage;
use strict;
use parent            qw(NTPPool::Control::Login NTPPool::Control);
use Combust::Constant qw(OK NOT_FOUND SERVER_ERROR);
use Socket            qw(inet_ntoa);
use Socket6;
use JSON::XS   qw(encode_json);
use Data::Dump qw(pp);
use Net::DNS;
use Net::IP;
use Math::BaseCalc       qw();
use Math::Random::Secure qw(irand);
use URI                  ();
use URI::URL             ();
use NP::UA;
use NP::CAPI::Account
  qw(get_account_status validate_session get_user_accounts get_account_invites get_account);
use NP::CAPI::Auth             qw(get_oauth_login_url process_auth0_login);
use NP::CAPI::Search           qw(search);
use NP::CAPI::Server           qw(get_server);
use NP::CAPI::ServerManagement qw(update_server);
use NP::Data::Server;
use NP::Util ();
use OpenTelemetry::Trace;
use OpenTelemetry -all;
use OpenTelemetry::Constants qw( SPAN_KIND_SERVER SPAN_STATUS_ERROR SPAN_STATUS_OK );
use experimental             qw( defer );
use Syntax::Keyword::Dynamically;
use Combust::Util ();

sub ua { return $NP::UA::ua }

sub _get_request_context {
    my $self            = shift;
    my $x_forwarded_for = $self->request->header_in('X-Forwarded-For');
    return $x_forwarded_for ? {x_forwarded_for => $x_forwarded_for} : undef;
}

=head2 api_auth_params

Returns authentication and context parameters for CAPI calls.

    my $result = create_account(
        $self->api_auth_params,
        name => "My Account",
    );

Returns: (auth => '...', context => {...})

=cut

sub api_auth_params {
    my $self = shift;
    return (
        auth    => $self->plain_cookie($self->user_cookie_name) || '',
        context => $self->_get_request_context(),
    );
}

=head2 _handle_capi_error

Handle API errors by setting template parameters and returning HTTP status codes.

    my $http_code = $self->_handle_capi_error($result);
    return $http_code if $http_code != 200;

Returns HTTP status code (200 for success, or a status code for errors).

Thin adapter over C<capi_error_status> (NTPPool::Control) for the legacy
"200-on-success" return convention. C<capi_error_status> is the single source
of truth: it derives the status, suppresses caching of transient failures, and
surfaces the error message for templates.

Note: Does not log errors (NP::CAPI already logs all errors with trace IDs).

=cut

sub _handle_capi_error {
    my ($self, $result) = @_;

    my $code    = $result->{code} || 0;
    my $success = $code >= 200 && $code < 300;

    my $status = $self->capi_error_status($result, $success);

    return $code if $success;    # legacy contract: 2xx code on success
    return $status;
}

my $base36 = Math::BaseCalc->new(digits => ['a' .. 'k', 'm' .. 'z', 2 .. 9]);

sub init {
    my $self = shift;
    $self->SUPER::init(@_);

    $self->cache_control('private, no-cache');

    $self->tpl_params->{page} ||= {};

    # For HTMX requests, return just fragments
    if ($self->is_htmx) {
        $self->tpl_param('page_style' => "none");
        $self->tpl_param('bare'       => 1);
    }

    # Set account/user template params first - this calls current_account() which
    # populates both _current_account and _user caches from a single ValidateSession call
    $self->_set_account_template_params();

    if ($self->is_logged_in) {
        $self->request->env->{REMOTE_USER} =
          $self->user->{username} . '|' . $self->user->{id_token};

        my $span =
          OpenTelemetry::Trace->span_from_context(OpenTelemetry::Context->current);

        # Set telemetry attributes
        if (my $account = $self->current_account) {
            $span->set_attribute("account.id",       $account->{account_id});
            $span->set_attribute("account.id_token", $account->{id_token});

            $self->request->env->{REMOTE_USER} .= '|' . $account->{id_token};
        }

        if (my $user = $self->user) {
            $span->set_attribute("user.is_support_staff",
                $self->user_is_support_staff ? 1 : 0);
            $span->set_attribute("user.email",    $user->{email});
            $span->set_attribute("user.username", $user->{username});
            $span->set_attribute("user.id",       $user->{user_id});
            $span->set_attribute("user.id_token", $user->{id_token});

            $self->plausible_props("user" => $user->{id_token});
            if (my $a = $self->current_account) {
                $self->plausible_props("account" => $a->{id_token});
            }
        }
    }
    elsif (my $err = $self->session_error) {

        # API unavailable during session validation - return server error
        return $err;
    }

    return OK;
}

sub _set_account_template_params {
    my $self = shift;

    if (my $account = $self->current_account) {
        $self->tpl_param('account' => $account);
    }

    if ($self->user) {
        $self->tpl_param('user_accounts' => $self->user_accounts());
        $self->tpl_param('user_invites'  => $self->user_invites());
    }
}

sub refresh_account_context {
    my $self = shift;

    # Invalidate cached account data
    delete $self->{_current_account};
    delete $self->{_user_accounts};

    # Re-fetch and update template params
    $self->_set_account_template_params();
}

sub current_account {
    my $self = shift;

    # Return cached account if already loaded
    if (exists $self->{_current_account}) {
        return $self->{_current_account};
    }

    # Get session cookie
    my $session_token = $self->plain_cookie($self->user_cookie_name);
    return $self->{_current_account} = undef unless $session_token;

    # Call ValidateSession with optional account token
    # Go API will:
    # 1. Validate session
    # 2. Resolve id_token (if provided) or use default
    # 3. Check permissions
    # 4. Return account context + permissions
    my $id_token = $self->requested_account;

    # 'a=new' is the "create a new account" sentinel (see Manage/Account.pm
    # manage_dispatch), not an account id_token. Passing it to validate_session
    # fails to resolve and caches the session as invalid, which breaks new-account
    # creation (no user -> empty name) and renders the page as logged-out.
    undef $id_token if defined $id_token && $id_token eq 'new';

    my %params = $self->api_auth_params;

    # Only include id_token if defined (avoid undef causing parameter shift)
    $params{id_token} = $id_token if defined $id_token;

    my $result = validate_session(%params);

    # Handle errors (invalid session, inaccessible account, etc.)
    if ($result->{error}) {
        warn "ValidateSession error: " . $result->{error};
        warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};

        # API unavailable (5xx or network error): don't mask this as "no
        # account" — that would route the user to a misleading onboarding
        # page. Flag a session error so init() returns a real server error.
        # (4xx means an invalid/expired session, handled as logged-out.)
        my $code = $result->{code} || 0;
        if ($code >= 500 || $code == 0) {
            $self->{_session_error} = SERVER_ERROR;
        }

        # Cache both _user and _current_account as undef to prevent
        # repeated API calls when session validation fails
        $self->{_user} = undef;
        return $self->{_current_account} = undef;
    }

    my $data = $result->{data};

    # Cache user data from ValidateSession response to avoid duplicate API call
    # The user() method in Login.pm will use this cached data
    $self->{_user} = $data;

    # Cache user privileges for template access (backwards compatibility)
    $self->{_user_privileges} = $data->{privileges} || {};

    # Session valid but user has no accounts
    return $self->{_current_account} = undef unless $data->{account};

    # Return account as plain hashref
    # Store permissions for template access
    my $account = $data->{account};
    $account->{permissions} = $data->{permissions} if $data->{permissions};

    return $self->{_current_account} = $account;
}

sub requested_account {
    return shift->req_param('a');
}

sub user_is_support_staff {
    my $self = shift;
    $self->current_account();    # Ensure session data is loaded
    return $self->{_user_privileges}{support_staff} || 0;
}

# Any staff role, as the API's IsStaff. The API decides what each role
# sees; this only gates whether a staff panel is shown at all.
sub user_is_any_staff {
    my $self = shift;
    return
         $self->user_is_support_staff
      || $self->user_is_vendor_admin
      || $self->user_is_monitor_admin;
}

sub user_is_monitor_admin {
    my $self = shift;
    $self->current_account();    # Ensure session data is loaded
    return $self->{_user_privileges}{monitor_admin} || 0;
}

sub user_is_vendor_admin {
    my $self = shift;
    $self->current_account();    # Ensure session data is loaded
    return $self->{_user_privileges}{vendor_admin} || 0;
}

sub reload_server_via_capi {
    my ($self, $server_ip) = @_;

    my $result = NP::CAPI::Server::get_server($self->api_auth_params, ip => $server_ip,);

    if ($result->{error}) {
        warn "Failed to reload server via CAPI: " . $result->{error};
        warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};
        return undef;
    }

    return $result->{data}{server};
}

sub current_url {
    my $self = shift;
    my $args = shift;

    $args = {$self->request->args, $args ? %$args : {}};

    my $here = URI->new($self->config->base_url($self->site) . $self->request->uri);
    $here->query_form($args);

    $here->as_string;
}

sub render {
    my $self = shift;

    unless ($self->request->uri =~ m{^/(manage(/.*)?)?$}) {
        return NOT_FOUND;
    }

    my $span = OpenTelemetry::Trace->span_from_context(OpenTelemetry::Context->current);

    # $span->set_name("request manage");
    $span->set_attribute("manage_class", ref $self);

    # this method is shared between the Manage related controllers

    if ($self->request->uri =~ m!^/manage/logout!) {
        return $self->logout;
    }

    if (NTPPool::Control::is_login_path($self->request->uri)) {
        $self->set_span_name("manage.login");

        # Auth0 redirects back with error= when it rejects the authorize
        # request. Show the login page instead of redirecting to Auth0
        # again, which would loop. error_description comes from the URL,
        # so it goes to the log, not the page.
        if (my $error = $self->req_param('error')) {
            my $description = $self->req_param('error_description') // '';
            warn "auth0 login error: $error: $description\n";
            $span->set_status(SPAN_STATUS_ERROR, "auth0 login error: $error");
            $span->set_attribute("auth0.error",             $error);
            $span->set_attribute("auth0.error_description", $description);
            return $self->login("Login failed. Please try again or contact support.");
        }

        if ($self->req_param('code')) {
            my @response = $self->handle_login;
            return @response if @response;
        }
        if ($self->user) {
            return $self->redirect($self->_login_return_path);
        }

        # if something goes terribly wrong this would just pointlessly
        # and frustratingly loop. It's added so the Auth0 config can have
        # a "default login url" that redirects to the login server /authorize
        # url and we can only have so many .../login urls, right?
        return $self->redirect($self->login_url);
    }

    return $self->login unless ($self->user);

    if ($self->request->method eq 'get') {
        my $account       = $self->current_account;
        my $account_param = $self->req_param('a');
        if (    $account_param
            and $account
            and $account_param ne $account->{id_token})
        {
            return $self->redirect($self->current_url({a => $account->{id_token}}));
        }
    }

    return $self->manage_dispatch;
}

sub handle_login {
    my $self = shift;

    my $span = NP::Tracing->tracer->create_span(
        name => "handle_login",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);
    defer { $span->end(); };

    my $code = $self->req_param('code');
    unless ($code) {
        $span->set_status(SPAN_STATUS_ERROR, "missing code parameter");
        return;
    }

    my $state = $self->req_param('state');
    unless ($state && $state eq $self->plain_cookie('login_state')) {
        $span->set_status(SPAN_STATUS_ERROR, "invalid state parameter");
        return;
    }

    # Call ConnectRPC API to process Auth0 login.
    # Audience is derived entirely by the Go API (single source of truth);
    # Perl does not compute or send it.
    my $result = NP::CAPI::Auth::process_auth0_login(
        authorization_code => $code,
        state              => $state,
        redirect_uri       => $self->callback_url,
        client_site        => "" . $self->site,   # Force to string: 'manage', 'www', etc.
        context            => $self->_get_request_context(),
    );

    if ($result->{error}) {
        $span->set_status(SPAN_STATUS_ERROR, "auth0 login failed: " . $result->{error});
        $self->_handle_capi_error($result);
        return SERVER_ERROR;    # Always return server error for login failures (security)
    }

    my $data = $result->{data};

    # Set session cookie
    $self->_set_session_cookie($data->{session_token});

    # Clear login state
    $self->plain_cookie('login_state', '', {expires => -1});

    # Set user data from API response
    # On the next request, validate_session will load deletion_on and privileges
    $self->user($data);

    # Signing in cancels a pending deletion. Still return the user to the page
    # they started from, such as a connector consent page.
    $span->set_attribute("user.deletion_cancelled", 1) if $data->{deletion_cancelled};

    return;    # Will redirect via parent handler
}

sub callback_url {
    my $self = shift;

    my $uri = URI->new($self->config->base_url($self->site));
    $uri->path('/manage/login');

    my $here =
      NTPPool::Control::is_login_path($self->request->uri)
      ? $self->_login_return_path
      : $self->_here_url;

    $uri->query_form(r => $here);
    $uri->as_string();
}

sub _login_return_path {
    my $self = shift;
    my $path = $self->req_param('r') // '';
    return '/manage' unless $path =~ m{\A/(?![/\\])} && $path !~ /[\x00-\x20\x7f#]/;
    return $path;
}

sub login_url {
    my $self = shift;

    my $state = $self->plain_cookie('login_state');
    unless ($state) {
        $state = (join "", map { $base36->to_base(irand) } (undef) x 6);

        # short TTL: only needs to survive the OAuth redirect round-trip
        $self->plain_cookie('login_state', $state, {expires => time + 600});
    }

    # Call Go RPC to generate OAuth login URL
    # This centralizes Auth0 configuration in the Go API
    my $result = NP::CAPI::Auth::get_oauth_login_url(
        redirect_uri => $self->callback_url,
        state        => $state,
        client_site  => "" . $self->site,      # Force to string: 'manage', 'www', etc.
        context      => $self->_get_request_context(),
    );

    if ($result->{error}) {
        warn "Failed to get OAuth login URL: " . $result->{error};
        return undef;
    }

    return $result->{data}{login_url};
}

sub manage_dispatch {
    my $self = shift;

    # .../servers and .../account have their own handlers

    # Staff search is for any staff role, as the API's SearchService; the
    # API decides what each role finds. Editing a server is support_staff's.
    if ($self->user_is_any_staff) {
        if (    $self->request->method eq 'post'
            and $self->request->uri =~ m{^/manage/admin(/|$)})
        {
            return 403 unless $self->check_auth_token;
        }

        if ($self->request->uri =~ m{/manage/admin/?$}) {
            return $self->show_staff;
        }
        elsif ($self->request->uri =~ m{/manage/admin/search/?$}) {
            return $self->staff_search;
        }
    }

    if ($self->user_is_support_staff) {
        if ($self->request->uri =~ m{/manage/admin/zones/(edit|save)/?$}) {
            return $self->staff_zone_edit;
        }
        elsif ($self->request->uri =~ m{/manage/admin/hostname/(edit|save)/?$}) {
            return $self->staff_hostname_edit;
        }
    }

    if ($self->request->uri eq "/" or $self->request->uri =~ m{^/manage/?$}) {
        my $account  = $self->current_account;
        my $redirect = URI->new('/manage/servers');
        $redirect->query_param(a => $account->{id_token}) if $account;
        return $self->redirect($redirect);
    }

    return 404;
}

sub show_staff {
    my $self = shift;
    $self->set_span_name("manage.admin");
    $self->tpl_params->{page}->{is_admin} = 1;
    return OK, $self->evaluate_template('tpl/staff.html');
}

sub staff_search {
    my $self = shift;
    $self->set_span_name("manage.admin.search");

    # Check staff access
    unless ($self->user && $self->user_is_any_staff) {
        return 403, "Access denied";
    }

    my $q               = $self->req_param('q')               || '';
    my $include_deleted = $self->req_param('include_deleted') || '';

    # Add telemetry attributes for search parameters
    my $span = OpenTelemetry::Trace->span_from_context(OpenTelemetry::Context->current);
    $span->set_attribute("search.query",           $q);
    $span->set_attribute("search.include_deleted", $include_deleted ? 1 : 0);
    $span->set_attribute("search.query_empty",     $q               ? 0 : 1);

    # If no query, return empty result
    unless ($q) {
        $self->tpl_param('results' => {});
        return OK, $self->evaluate_template('tpl/admin/search_results.html');
    }

    # Call the search ConnectRPC API
    my $data = search(
        $self->api_auth_params,
        query           => $q,
        include_deleted => $include_deleted ? JSON::XS::true : JSON::XS::false,
        expected_codes  => ['invalid_argument'],
    );

    my $results = {};
    if (!$data->{error}) {
        $results = $data->{data} || {};
    }
    elsif (($data->{connect_code} // '') eq 'invalid_argument') {

        # The query can't be searched as written (a CIDR block wider
        # than /16 or /32, "zone:" without a name); the API's message
        # says why.
        $results = {
            accounts => [],
            error    => $data->{error},
        };
    }
    else {
        # API error - log and return empty results for degraded experience
        $results = {
            accounts => [],
            error    => 'Search temporarily unavailable',
            trace_id => $data->{trace_id}
        };
    }

    # Add highlighting to IP addresses and hostnames (similar to old jQuery code)
    if ($results && $results->{accounts} && $q) {
        for my $account (@{$results->{accounts}}) {

            # Highlight server IPs and hostnames
            for my $server (@{$account->{servers} || []}) {
                for my $field (qw(ip hostname)) {
                    if ($server->{$field} && $server->{$field} =~ /\Q$q\E/i) {
                        my $escaped = Combust::Util::escape_html($server->{$field});
                        $server->{"${field}_highlighted"} = "<b>$escaped</b>";
                    }
                }
            }

            # Highlight monitor IPs and hostnames
            for my $monitor (@{$account->{monitors} || []}) {
                for my $field (qw(ip hostname)) {
                    if ($monitor->{$field} && $monitor->{$field} =~ /\Q$q\E/i) {
                        my $escaped = Combust::Util::escape_html($monitor->{$field});
                        $monitor->{"${field}_highlighted"} = "<b>$escaped</b>";
                    }
                }
            }
        }
    }

    # Add CSS classes for relevance filtering
    if ($results && $results->{accounts} && $results->{filter_context}) {
        my $filter_context = $results->{filter_context};

        for my $account (@{$results->{accounts}}) {

            # Compute CSS classes for servers
            for my $server (@{$account->{servers} || []}) {
                my @css_classes = ();

                # Add deletion styling
                push @css_classes, 'text-muted' if $server->{deletion_on};

                # Add relevance filtering for zone searches
                if ($filter_context->{show_zone_servers_only}) {
                    my $zone_name  = $filter_context->{zone_name};
                    my $is_in_zone = grep { $_ eq $zone_name } @{$server->{zones} || []};
                    push @css_classes, 'search-result-secondary' unless $is_in_zone;
                }

                # Set computed CSS classes
                $server->{css_classes} = join(' ', @css_classes) if @css_classes;
            }
        }
    }

    # Add telemetry attributes for search results
    if ($results && $results->{accounts}) {
        my $account_count = scalar @{$results->{accounts}};
        my $server_count  = 0;
        my $monitor_count = 0;

        for my $account (@{$results->{accounts}}) {
            $server_count  += scalar @{$account->{servers}  || []};
            $monitor_count += scalar @{$account->{monitors} || []};
        }

        $span->set_attribute("search.results.accounts",    $account_count);
        $span->set_attribute("search.results.servers",     $server_count);
        $span->set_attribute("search.results.monitors",    $monitor_count);
        $span->set_attribute("search.results.has_results", $account_count > 0 ? 1 : 0);
    }
    else {
        $span->set_attribute("search.results.accounts",    0);
        $span->set_attribute("search.results.servers",     0);
        $span->set_attribute("search.results.monitors",    0);
        $span->set_attribute("search.results.has_results", 0);
    }
    $span->set_attribute("search.api_code", $data->{code} || 0);

    # Pass results to template
    $self->tpl_param('results' => $results);
    $self->tpl_param('query'   => $q);

    # Return HTML fragment for HTMX
    if ($self->is_htmx) {
        return OK, $self->evaluate_template('tpl/admin/search_results.html');
    }

    # For non-HTMX requests, return the full page
    return OK, $self->evaluate_template('tpl/staff.html');
}

sub staff_zone_edit {
    my $self = shift;
    $self->set_span_name("manage.admin.zone_edit");

    # Disable caching for admin endpoints
    $self->cache_control('private, no-cache');

    # Check staff access
    unless ($self->user && $self->user_is_support_staff) {
        return 403, "Access denied";
    }

    my $server_ip = $self->req_param('server') || '';
    return 400, "Server IP required" unless $server_ip;

    # Get server via CAPI
    my $server_result =
      NP::CAPI::Server::get_server($self->api_auth_params, ip => $server_ip,);

    # Handle CAPI errors
    if (my $status =
        $self->capi_error_status($server_result, $server_result->{data}{server}))
    {
        warn "GetServer error: " . $server_result->{error} if $server_result->{error};
        warn "Trace ID: " . $server_result->{trace_id}     if $server_result->{trace_id};
        return $status, $status == 404 ? "Server not found" : "Service unavailable";
    }

    my $server = $server_result->{data}{server};

    # Determine if this is edit or save
    my $is_save = $self->request->uri =~ m{/save/?$};

    if ($is_save && $self->request->method eq 'post') {

        # Save zones
        my $zones_value = $self->req_param('zones') || '';

        # Parse zones from user input
        my @zones = grep { length($_) > 0 }
          map {s/^\s+|\s+$//gr}
          split(/[\s,]+/, $zones_value);

        # Call CAPI to update zones
        my $result = NP::CAPI::ServerManagement::update_server(
            $self->api_auth_params,
            account => $self->current_account->{id_token},
            ip      => $server_ip,
            zones   => \@zones,
        );

        # Handle CAPI errors
        if ($result->{error}) {
            $self->tpl_param('server',   $server);
            $self->tpl_param('error',    $result->{error});
            $self->tpl_param('trace_id', $result->{trace_id});
            $self->tpl_param('zones',    $zones_value);
            return OK, $self->evaluate_template('tpl/admin/zone_edit.html');
        }

        # Reload server to get updated zones using helper
        my $server_data = $self->reload_server_via_capi($server_ip);
        if (!$server_data) {
            $self->tpl_param('server', $server);
            $self->tpl_param('error',  'Failed to reload server data');
            $self->tpl_param('zones',  $zones_value);
            return OK, $self->evaluate_template('tpl/admin/zone_edit.html');
        }

        my @zone_names =
          map  { $_->{name} }
          grep { $_->{name} ne '.' }
          sort { $a->{name} cmp $b->{name} } @{$server_data->{zones} || []};

        # Return view state after save
        $self->tpl_param('server'      => $server_data);
        $self->tpl_param('zones'       => join(' ', @zone_names));
        $self->tpl_param('manage_site' => 1);
        return OK, $self->evaluate_template('tpl/admin/zone_view.html');
    }
    else {
        # Check if this is a cancel request
        if ($self->req_param('cancel')) {

            # Return to view state
            # Filter out root zone and extract names
            my @zone_names =
              map  { $_->{name} }
              grep { $_->{name} ne '.' }
              sort { $a->{name} cmp $b->{name} } @{$server->{zones} || []};
            $self->tpl_param('server'      => $server);
            $self->tpl_param('zones'       => join(' ', @zone_names));
            $self->tpl_param('manage_site' => 1);
            return OK, $self->evaluate_template('tpl/admin/zone_view.html');
        }

        # Show edit form
        # Filter out root zone and extract names
        my @zone_names =
          map  { $_->{name} }
          grep { $_->{name} ne '.' }
          sort { $a->{name} cmp $b->{name} } @{$server->{zones} || []};
        $self->tpl_param('server' => $server);
        $self->tpl_param('zones'  => join(' ', @zone_names));
        return OK, $self->evaluate_template('tpl/admin/zone_edit.html');
    }
}

sub staff_hostname_edit {
    my $self = shift;
    $self->set_span_name("manage.admin.hostname_edit");

    # Disable caching for admin endpoints
    $self->cache_control('private, no-cache');

    # Check staff access
    unless ($self->user && $self->user_is_support_staff) {
        return 403, "Access denied";
    }

    my $server_ip = $self->req_param('server') || '';
    return 400, "Server IP required" unless $server_ip;

    # Get account context (handles ?a=... parameter)
    my $account = $self->current_account;
    return 403, "Account context required" unless $account;

    my $lookup = get_server(
        $self->api_auth_params,
        account                 => $account->{id_token},
        ip                      => $server_ip,
        require_edit_permission => JSON::XS::true,
    );
    if (my $status = $self->capi_error_status($lookup, $lookup->{data}{server})) {
        return $status, $status == 404 ? "Server not found" : "Service unavailable";
    }
    my $server = NP::Data::Server->new(%{$lookup->{data}{server}});

    # Determine if this is edit or save
    my $is_save = $self->request->uri =~ m{/save/?$};

    if ($is_save && $self->request->method eq 'post') {

        # Save hostname via API
        my $hostname_value = $self->req_param('hostname') || '';

        # Call API to update hostname (API handles validation and normalization)
        my $result = update_server(
            $self->api_auth_params,
            account  => $account->{id_token},
            ip       => $server_ip,
            hostname => $hostname_value,
        );

        # Handle API response
        if ($result->{error}) {

            # API returned an error (validation failed or other error)
            warn "Hostname update failed: "
              . $result->{error}
              . " (Trace ID: "
              . $result->{trace_id} . ")";

            $self->tpl_param('server' => $server);
            $self->tpl_param('error'  => $result->{error});
            return OK, $self->evaluate_template('tpl/admin/hostname_view.html');
        }

        # Success - use data from API response
        warn "Hostname updated successfully for server "
          . $server_ip . " to: "
          . ($result->{data}{server}{hostname} || '(empty)');

        # Wrap API response data for display
        $server = NP::Data::Server->new(%{$result->{data}{server}});
        $self->tpl_param('server' => $server);
        return OK, $self->evaluate_template('tpl/admin/hostname_view.html');
    }
    else {
        # Check if this is a cancel request
        if ($self->req_param('cancel')) {

            # Return to view state
            $self->tpl_param('server' => $server);
            return OK, $self->evaluate_template('tpl/admin/hostname_view.html');
        }

        # Show edit form
        $self->tpl_param('server' => $server);
        return OK, $self->evaluate_template('tpl/admin/hostname_edit.html');
    }
}

sub monitor_eligibility {
    my $self = shift;
    return $self->{_monitor_eligibility}
      if exists $self->{_monitor_eligibility};

    # Default safe values if account not available
    unless ($self->current_account) {
        return $self->{_monitor_eligibility} = {
            enabled       => 0,
            can_register  => 0,
            monitor_count => 0,
        };
    }

    # Call new ConnectRPC AccountService.GetAccountStatus
    my $result = get_account_status($self->api_auth_params,
        account => $self->current_account->{id_token},);

    # Handle successful response
    if ($result->{data}) {
        return $self->{_monitor_eligibility} = $result->{data};
    }

    # Handle errors - return safe defaults for degraded experience
    if ($result->{error}) {
        warn
          "ConnectRPC GetAccountStatus error: $result->{error} (code: $result->{connect_code})";

        # Log detailed error for debugging
        if ($result->{trace_id}) {
            warn "  Trace ID: $result->{trace_id}";
        }
    }

    # Return safe defaults
    return $self->{_monitor_eligibility} = {
        enabled       => 0,
        can_register  => 0,
        monitor_count => 0,
        error         => $result->{connect_code} || 'api_unavailable',
    };
}

# account_details returns GetAccount's response data for the account, with
# the optional parts named in %include (include_flags, include_counts), or
# undef on error. One call per account and set of parts per request.
sub account_details {
    my ($self, $account, %include) = @_;

    $account ||= $self->current_account;
    return undef unless $account;

    my @include   = sort grep { $include{$_} } keys %include;
    my $cache_key = join '_', '_account_details', $account->{account_id}, @include;
    return $self->{$cache_key} if exists $self->{$cache_key};

    my $result = get_account(
        $self->api_auth_params,
        account => $account->{id_token},
        map { $_ => JSON::XS::true } @include,
    );

    if ($result->{error}) {
        warn "GetAccount (@include) error: " . $result->{error};
        warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};
        return $self->{$cache_key} = undef;
    }

    return $self->{$cache_key} = $result->{data};
}

sub account_flags {
    my ($self, $account) = @_;
    my $data = $self->account_details($account, include_flags => 1) or return undef;
    return $data->{flags};
}

sub account_monitor_config {
    my ($self, $account) = @_;
    return ($self->account_flags($account) || {})->{monitor_config};
}

sub user_accounts {
    my $self = shift;

    # Return cached accounts if already loaded
    return $self->{_user_accounts} if exists $self->{_user_accounts};

    # Return empty array if no user
    return $self->{_user_accounts} = [] unless $self->user;

    # Call GetUserAccounts API
    my $result = get_user_accounts($self->api_auth_params,);

    # Handle errors - return empty array for graceful degradation
    if ($result->{error}) {
        warn "GetUserAccounts error: " . $result->{error};
        warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};
        return $self->{_user_accounts} = [];
    }

    # Return account list from API
    return $self->{_user_accounts} = $result->{data}{accounts} || [];
}

# user_invites returns the logged-in user's pending account invitations,
# from one GetAccountInvites call per request. On an API error it returns
# undef, not an empty list, so a page can tell a failed lookup from no
# invitations; the failed API result is in $self->{_user_invites_failure}
# for capi_error_status and its trace ID, and connect_rpc has logged the
# error. The sidebar hides its link either way.
sub user_invites {
    my $self = shift;

    # Return cached invites if already loaded
    return $self->{_user_invites} if exists $self->{_user_invites};

    # Return empty array if no user
    return $self->{_user_invites} = [] unless $self->user;

    my $result = get_account_invites($self->api_auth_params, for_user => JSON::XS::true,);

    if ($result->{error}) {
        $self->{_user_invites_failure} = $result;
        return $self->{_user_invites} = undef;
    }

    # Return invite list from API
    return $self->{_user_invites} = $result->{data}{invites} || [];
}

=head2 account_logs

Fetch audit logs via ConnectRPC AuditService API (eliminates N+1 query problem).

    my $logs = $self->account_logs(
        account => $account,
        types   => ['invitation', 'server-delete'],  # optional filter
        limit   => 50,                               # optional (default: 50)
        vendor_zone_token => $vz->{id_token},        # optional, vendor_admin
        monitor_tls_name  => $mon->{tls_name},       # optional, monitor_admin
    );

Returns arrayref of log objects compatible with log_table.html template.
Returns empty arrayref on error (with warning logged).

Sets the C<logs_hidden> template parameter to the API's C<hidden> list
(C<{type, count}> per log type) when the viewer's roles hide some entries.

=cut

sub account_logs {
    my $self = shift;
    my %args = @_;

    my $account = $args{account} || $self->current_account;
    return [] unless $account;

    # Call AuditService.GetAccountAuditLogs
    require NP::CAPI::Audit;
    my $result = NP::CAPI::Audit::get_account_audit_logs(
        $self->api_auth_params,
        account => $account->{id_token},
        ($args{types} ? (types => $args{types}) : ()),
        ($args{limit} ? (limit => $args{limit}) : ()),
        (   $args{vendor_zone_token}
            ? (vendor_zone_token => $args{vendor_zone_token})
            : ()
        ),
        ($args{monitor_tls_name} ? (monitor_tls_name => $args{monitor_tls_name}) : ()),
    );

    # Handle errors - return empty array for graceful degradation
    if ($result->{error}) {
        warn "GetAccountAuditLogs error: " . $result->{error};
        warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};

        # Set error info for staff users to see
        $self->tpl_param('logs_error',    $result->{error});
        $self->tpl_param('logs_trace_id', $result->{trace_id}) if $result->{trace_id};
        return [];
    }

    my $logs = $result->{data}{logs} || [];

    # Entries matching the request that the viewer's staff roles hide,
    # as a list of {type, count}.
    my $hidden = $result->{data}{hidden};
    $self->tpl_param('logs_hidden', $hidden) if $hidden && @$hidden;

    # Transform API response to template format
    # API returns changes as array of {field_name, new_value, old_value}
    # Template expects hash {field_name => [new_value, old_value]}
    for my $log (@$logs) {

        # Defensive check: ensure changes is an arrayref
        if ($log->{changes} && ref($log->{changes}) eq 'ARRAY' && @{$log->{changes}}) {
            my %changes_hash;
            for my $change (@{$log->{changes}}) {
                $changes_hash{$change->{field_name}} =
                  [$change->{new_value}, $change->{old_value},];
            }
            $log->{changes} = \%changes_hash;
        }
        else {
            $log->{changes} = {};
        }
    }

    return $logs;
}

# netspeed_human formats a netspeed for display, the same way on every
# page (tpl/manage/netspeed.html).
sub netspeed_human {
    my ($self, $netspeed) = @_;
    NP::Util::netspeed_human($netspeed);
}

1;
