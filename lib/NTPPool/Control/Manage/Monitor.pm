package NTPPool::Control::Manage::Monitor;
use v5.30.0;
use warnings;
use parent            qw(NTPPool::Control::Manage);
use Combust::Constant qw(OK NOT_FOUND FORBIDDEN SERVER_ERROR);
use JSON              ();
use MIME::Base64      qw(encode_base64);
use Data::Dump        qw(pp);
use NP::CAPI::Monitor qw(
    get_monitor list_monitors update_monitor_status get_monitor_metrics_summary
    get_monitor_defaults update_monitor_defaults update_monitor_config
);
use NP::CAPI::MonitorRegistration qw(get_registration_data accept_registration);
use NP::MonitorDisplay            qw(monitor_display flag_build_mismatches);
use OpenTelemetry::Trace;
use OpenTelemetry -all;
use OpenTelemetry::Constants qw( SPAN_KIND_SERVER SPAN_STATUS_ERROR SPAN_STATUS_OK );
use experimental             qw( defer );
use Syntax::Keyword::Dynamically;

my $json = JSON::XS->new->pretty->utf8->convert_blessed;

# Renders a stored base_checks value in the defaults textareas. The API
# returns the text of the stored JSON; this only lays it out for editing.
my $pretty_json = JSON::XS->new->allow_nonref->canonical->indent->space_after;

# The levels a person can choose, in dropdown order. The empty value removes
# the key: "not set" on the defaults, "use default" on one monitor.
my @LEVELS = qw(debug info warn error);

# The display-only option for rows whose stored levels differ. It is never a
# value to save: submitting it unchanged sends nothing.
my $LEVEL_MIXED = '__mixed__';

# The API errors a level or defaults save shows on its form, with the HTTP
# status of the page; any other error is handled by _handle_capi_error.
my %LEVEL_ERROR_STATUS = (invalid_argument => 400, failed_precondition => 409);
my $LEVEL_ERROR_CODES  = [sort keys %LEVEL_ERROR_STATUS];

sub manage_dispatch {
    my $self = shift;
    $self->set_span_name("manage.monitors");

    $self->cache_control('private, max-age=0, no-cache');

    if ($self->request->uri =~ m!^/manage/monitors/admin(?:/|$)!) {
        $self->tpl_params->{page}->{is_admin_monitors} = 1;
    }
    else {
        $self->tpl_params->{page}->{is_monitors} = 1;
    }

    if ($self->request->method eq 'post') {
        return 403 unless $self->check_auth_token;
    }

    return $self->render_instructions if $self->request->uri =~ m!^/manage/monitors/new$!;

    if ($self->request->uri =~ m!^/manage/monitors/?$!) {

        # If account has existing monitors, show the list
        if ($self->monitor_eligibility->{monitor_count}) {
            return $self->render_monitors;
        }

        # Otherwise redirect to instructions page
        return $self->redirect($self->manage_url('/manage/monitors/new'));
    }

    if (my ($token, $status_check) =
        ($self->request->uri =~ m!^/manage/monitors/confirm/([^/]+)(/status)?$!))
    {
        return $self->render_confirm_monitor($token, $status_check);
    }

    if ($self->request->uri =~ m!^/manage/monitors/monitor$!) {
        return $self->render_monitor;
    }

    if ($self->request->uri =~ m!^/manage/monitors/admin$!) {
        return $self->render_admin_list();
    }

    if ($self->request->uri =~ m!^/manage/monitors/admin/defaults$!) {
        return $self->render_monitor_defaults;
    }

    if ($self->request->uri =~ m!^/manage/monitors/monitor/config$!) {
        return $self->render_monitor_config_update;
    }

    if ($self->request->uri =~ m!^/manage/monitors/monitor/status$!) {
        return $self->render_admin_status();
    }

    if ($self->request->uri =~ m!^/manage/monitors/monitor/confirm-delete$!) {
        return $self->render_confirm_delete();
    }

    if ($self->request->uri =~ m!^/manage/monitors/monitor/delete$!) {
        return $self->render_delete_monitor();
    }

    # return 403, "Permission denied"
    #   unless $mon->can_edit($self->user);

    # if ($self->request->uri =~ m!^/manage/monitors/api$!) {
    #     return $self->render_api_save($mon) if $self->request->method eq 'post';
    #     return $self->render_api($mon);
    # }

    return NOT_FOUND;
}

sub _fetch_monitor_details {
    my $self = shift;
    my $name = shift;

    unless ($name) {
        warn "no name provided to _fetch_monitor_details";
        return undef, NOT_FOUND;
    }

    my $result = get_monitor(
        $self->api_auth_params,
        account => $self->current_account->{id_token},
        name    => $name,
    );

    if ($result->{code} >= 300) {
        my $code = $self->_handle_capi_error($result);
        return undef, $code;
    }

    return $result->{data}->{monitor}, undef;
}

sub render_monitor {
    my $self = shift;
    my %opt  = @_;

    my $span = NP::Tracing->tracer->create_span(
        name => "monitor.render_monitor",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);
    defer { $span->end(); };

    my $name = $self->req_param('name');
    my ($mon, $error_code) = $self->_fetch_monitor_details($name);
    return $error_code if $error_code;

    $mon->{display} = monitor_display($mon);
    $self->tpl_param('mon', $mon);

    # The admin status form (show.html) posts to render_admin_status, which
    # calls update_monitor_status. get_monitor does not return the allowed
    # statuses, so supply the fixed enum here.
    $self->tpl_param('status_options', [qw(pending testing active paused deleted)]);

    # The log level form is for monitor admins; the API discloses the stored
    # levels only to them. After a failed save the form comes back as
    # submitted, with the expectations it was loaded with.
    my $level_form = $opt{level_form} || $self->_monitor_level_form($mon);
    if ($level_form) {
        $self->tpl_param('level_form', $level_form);
        $self->_tpl_param_levels;
    }
    $self->tpl_param('saved', $self->req_param('saved'));

    # Fetch metrics for this specific monitor
    my $metrics = $self->monitor_metrics(names => $name);
    $self->tpl_param('metrics', $metrics);

    # The history of the monitor (IPv4 and IPv6), for monitor admins.
    if ($self->user_is_monitor_admin) {
        $self->tpl_param('logs',
            $self->account_logs(monitor_tls_name => $mon->{tls_name}));
    }

    return ($opt{status} || OK), $self->evaluate_template('tpl/monitors/show.html');
}

sub _tpl_param_registration_result {
    my $self   = shift;
    my $result = shift;

    # ConnectRPC transport is always 200 on success; the semantic status the
    # templates branch on lives in data.code (see handoff doc).
    my $rdata = $result->{data} || {};
    my $code  = $result->{error} ? $result->{code} : $rdata->{code};

    $self->tpl_param('error',    $result->{error})    if $result->{error};
    $self->tpl_param('trace_id', $result->{trace_id}) if $result->{trace_id};
    $self->tpl_param('code',     $code);
    $self->tpl_param('data',     $rdata);

    return ($rdata, $code);
}

sub render_confirm_monitor {
    my $self             = shift;
    my $validation_token = shift;
    my $status_check     = shift;

    my $span = NP::Tracing->tracer->create_span(
        name => "monitor.render_confirm_monitor",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);
    defer { $span->end(); };

    $self->tpl_param('validation_token', $validation_token);

    if ($self->request->method ne 'get') {
        return 403 unless $self->check_auth_token;
    }
    else {
        # GET request
        my $result = get_registration_data(
            $self->api_auth_params,
            account => $self->current_account->{id_token},
            token   => $validation_token,
        );

        my ($rdata, $code) = $self->_tpl_param_registration_result($result);

        if ($status_check) {
            return OK, $self->evaluate_template('tpl/monitors/confirm_status.html');
        }

        if (   $code == 201
            || $code == 202
            || ($rdata->{status} && $rdata->{status} ne 'pending'))
        {
            return OK, $self->evaluate_template('tpl/monitors/confirm_status.html');
        }
        return OK, $self->evaluate_template('tpl/monitors/confirm_form.html');
    }

    unless ($self->request->method eq 'post') {
        return NOT_FOUND;
    }
    my $result = accept_registration(
        $self->api_auth_params,
        account       => $self->current_account->{id_token},
        token         => $validation_token,
        location_code => $self->req_param("location_code"),
    );

    $self->_tpl_param_registration_result($result);

    return OK, $self->evaluate_template('tpl/monitors/confirm_accept.html');

    # # if successful, show the monitor page
    # return $self->redirect(
    #     $self->manage_url(
    #         '/manage/monitors/monitor',

    #         # , {id => $mon->id_token}
    #     )
    # );
}

sub render_instructions {
    my $self = shift;
    return OK, $self->evaluate_template('tpl/monitors/instructions.html');
}

sub render_monitors {
    my $self = shift;

    my $span = NP::Tracing->tracer->create_span(
        name => "monitor.render_monitors",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);
    defer { $span->end(); };

    my $result = list_monitors($self->api_auth_params,
        account => $self->current_account->{id_token},);

    if ($result->{code} >= 300) {
        return $self->_handle_capi_error($result);
    }

    my $monitors = $result->{data}->{monitors} || [];
    $_->{display} = monitor_display($_) for @$monitors;
    $self->tpl_param('monitors', $monitors);

    # Fetch metrics for all monitors in this account
    my $metrics = $self->monitor_metrics(id_token => $self->current_account->{id_token});
    $self->tpl_param('metrics', $metrics);

    return OK, $self->evaluate_template('tpl/monitors/list.html');
}

sub render_admin_list {
    my $self = shift;

    my $span = NP::Tracing->tracer->create_span(
        name => "monitor.render_admin_list",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);
    defer { $span->end(); };

    my $result = list_monitors($self->api_auth_params, all_accounts => JSON::XS::true,);

    if ($result->{code} >= 300) {
        return $self->_handle_capi_error($result);
    }

    my $monitors = $result->{data}->{monitors} || [];
    $_->{display} = monitor_display($_) for @$monitors;
    flag_build_mismatches([map { $_->{display} } @$monitors]);
    $self->tpl_param('monitors',   $monitors);
    $self->tpl_param('admin_list', 1);

    # Fetch metrics for all accounts (admin view)
    my $metrics = $self->monitor_metrics(all_accounts => 1);
    $self->tpl_param('metrics', $metrics);

    return OK, $self->evaluate_template('tpl/monitors/admin_list.html');
}

sub render_admin_status {
    my $self = shift;
    my $mon  = shift;

    my $span = NP::Tracing->tracer->create_span(
        name => "monitor.render_admin_status",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);
    defer { $span->end(); };

    my $name   = $self->req_param('name') || '';
    my $result = update_monitor_status(
        $self->api_auth_params,
        account => $self->current_account->{id_token},
        name    => $name,
        ids     => [split /,/, ($self->req_param('id') || '')],
        status  => $self->req_param('status') || '',
    );
    if ($result->{code} >= 300) {
        return $self->_handle_capi_error($result);
    }

    # A deletion that left no address returns to the admin list; other
    # changes, deleting one address included, to the monitor page.
    if ($result->{data}->{deleted} && !$result->{data}->{monitor_remains}) {
        return $self->redirect($self->manage_url('/manage/monitors/admin'));
    }

    my $redirect = $self->manage_url('/manage/monitors/monitor', {name => $name});
    return $self->redirect($redirect);

}

# Newlines of a submitted textarea arrive as CRLF; the text the page rendered
# has LF. Compare and send both as LF.
sub _normalize_newlines {
    my $text = shift // '';
    $text =~ s/\r\n?/\n/g;
    return $text;
}

sub _pretty_checks {
    my $stored = shift;
    return '' if !defined $stored || $stored eq '';

    my $text = eval { $pretty_json->encode($pretty_json->decode($stored)) };
    if (my $err = $@) {
        warn "monitor defaults: stored base checks are not JSON: $err";
        return $stored;
    }
    $text =~ s/\n\z//;
    return $text;
}

# The option a shared level that is not one of the choices (hand edited data)
# gets of its own, so it still shows and is not rewritten. Undef for the
# empty level, the choices and the Mixed sentinel.
sub _extra_level_option {
    my $level = shift;

    return undef if $level eq '' || $level eq $LEVEL_MIXED;
    return undef if grep { $_ eq $level } @LEVELS;
    return $level;
}

# The level selection a set of stored levels shows: the one level they share,
# or the Mixed sentinel, and the extra option it needs, if any.
sub _level_selection {
    my @stored = @_;

    my %distinct = map { $_ => 1 } @stored;
    return ($LEVEL_MIXED, undef) if keys %distinct > 1;

    return ($stored[0], _extra_level_option($stored[0]));
}

# The level choices and the Mixed sentinel, for log_level_fields.html.
sub _tpl_param_levels {
    my $self = shift;
    $self->tpl_param('log_levels',  \@LEVELS);
    $self->tpl_param('level_mixed', $LEVEL_MIXED);
}

# Sets a form's level fields from the stored level of each address row it
# shows, given as [short, row id, level]: the expectations, and the
# selection with its extra option.
sub _set_level_fields {
    my ($form, @rows) = @_;

    for my $row (@rows) {
        my ($short, $id, $level) = @$row;
        $form->{"exp_${short}_id"}    = $id;
        $form->{"exp_${short}_level"} = $level;
    }

    my ($selected, $extra) = _level_selection(map { $_->[2] } @rows);
    $form->{selected} = $selected;
    $form->{orig}     = $selected;
    $form->{extra}    = $extra;
}

# Reads a submitted form's level fields into $form: the expectations from
# the hidden fields, the original selection rebuilt from them as
# _set_level_fields built it, and the new selection from the dropdown. With
# $require_both, both address rows must be present, otherwise at least one.
# Returns false for a request the form could not have produced.
sub _level_fields_from_post {
    my ($self, $form, $require_both) = @_;

    my @rows;
    for my $short (qw(v4 v6)) {
        my $id    = $self->req_param("exp_${short}_id");
        my $level = $self->req_param("exp_${short}_level");

        next if !$require_both && !(defined $id && $id ne '');
        return 0 unless defined $id && $id =~ /\A[0-9]+\z/ && defined $level;

        push @rows, [$short, $id, $level];
    }
    return 0 unless @rows;

    my $selected = $self->req_param('level');
    return 0 unless defined $selected;

    _set_level_fields($form, @rows);
    $form->{selected} = $selected;
    return 1;
}

# The level form of the monitor page, from what GetMonitor returned. Only
# address rows that exist count, and only for a monitor admin, for whom the
# API sets otlp_log_level. Returns undef when there is no form to show.
sub _monitor_level_form {
    my ($self, $mon) = @_;

    return undef unless $self->user_is_monitor_admin;

    my @rows;
    for my $row ([v4 => 'ipv4'], [v6 => 'ipv6']) {
        my ($short, $family) = @$row;
        my $addr = $mon->{$family};
        next unless $addr && $addr->{id} && exists $addr->{otlp_log_level};

        push @rows, [$short, $addr->{id}, $addr->{otlp_log_level} // ''];
    }
    return undef unless @rows;

    my %form;
    _set_level_fields(\%form, @rows);
    return \%form;
}

# The expected level of a row as the API takes it.
sub _expected_level {
    my ($form, $short) = @_;

    my $id = $form->{"exp_${short}_id"};
    return () unless defined $id;
    return (
        "expected_$short" => {
            row_id => 0 + $id,
            level  => '' . $form->{"exp_${short}_level"},
        }
    );
}

# After a failed save, tell the form what went wrong. Returns the HTTP status
# for an error the person can correct (and so is shown on the form), or undef
# for any other failure.
sub _form_error_status {
    my ($self, $form, $result) = @_;

    my $connect_code = $result->{connect_code} || '';
    my $status       = $LEVEL_ERROR_STATUS{$connect_code} or return undef;

    $form->{error}    = $result->{error};
    $form->{trace_id} = $result->{trace_id};
    return $status;
}

sub render_monitor_config_update {
    my $self = shift;

    return 405 unless $self->request->method eq 'post';
    return 403 unless $self->user_is_monitor_admin;

    my $name = $self->req_param('name');
    return 400 unless defined $name && $name ne '';

    my $form = {};
    return 400 unless $self->_level_fields_from_post($form, 0);

    # Nothing was changed: the answer is a successful save of nothing, and
    # the API is not called.
    if ($form->{selected} eq $form->{orig}) {
        return $self->redirect(
            $self->manage_url('/manage/monitors/monitor', {name => $name, saved => 0}));
    }

    # The Mixed option is display-only, and only a Mixed form has it.
    return 400 if $form->{selected} eq $LEVEL_MIXED;

    my $result = update_monitor_config(
        $self->api_auth_params,
        account        => $self->current_account->{id_token},
        name           => '' . $name,
        otlp_log_level => {
            _expected_level($form, 'v4'),
            _expected_level($form, 'v6'),
            value => '' . $form->{selected},
        },
        expected_codes => $LEVEL_ERROR_CODES,
    );

    if ($result->{error}) {
        if (my $status = $self->_form_error_status($form, $result)) {
            return $self->render_monitor(status => $status, level_form => $form);
        }
        return $self->_handle_capi_error($result);
    }

    return $self->redirect(
        $self->manage_url('/manage/monitors/monitor', {name => $name, saved => 1}));
}

# The defaults form from what GetMonitorDefaults returned.
sub _defaults_form_from_api {
    my ($self, $data) = @_;

    my %form;
    my @rows;
    for my $row ([v4 => 'ipv4'], [v6 => 'ipv6']) {
        my ($short, $family) = @$row;
        my $defaults = $data->{$family};
        return undef unless $defaults && $defaults->{row_id};

        push @rows, [$short, $defaults->{row_id}, $defaults->{otlp_log_level} // ''];

        my $expected = $defaults->{base_checks_json} // '';
        my $text     = _pretty_checks($expected);
        $form{$short} = {
            text     => $text,
            orig     => $text,
            expected => $expected,
            samples  => $defaults->{samples} // 0,
        };
    }

    _set_level_fields(\%form, @rows);
    return \%form;
}

# The defaults form as submitted. Returns undef for a request the form could
# not have produced.
sub _defaults_form_from_post {
    my $self = shift;

    my %form;
    return undef unless $self->_level_fields_from_post(\%form, 1);

    for my $short (qw(v4 v6)) {
        my $text     = $self->req_param("checks_$short");
        my $expected = $self->req_param("checks_${short}_expected");
        return undef unless defined $text && defined $expected;

        # The text the page rendered is rebuilt from the stored value.
        $form{$short} = {
            text     => _normalize_newlines($text),
            orig     => _pretty_checks($expected),
            expected => $expected,
            samples  => $self->req_param("samples_$short") // 0,
        };
    }
    return \%form;
}

sub _render_monitor_defaults_form {
    my ($self, $status, $form) = @_;

    $self->tpl_param('defaults_form', $form);
    $self->tpl_param('saved',         $self->req_param('saved'));
    $self->_tpl_param_levels;
    return $status, $self->evaluate_template('tpl/monitors/defaults.html');
}

sub render_monitor_defaults {
    my $self = shift;

    my $span = NP::Tracing->tracer->create_span(
        name => "monitor.render_monitor_defaults",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);
    defer { $span->end(); };

    my $method = $self->request->method;
    return 405 unless $method eq 'get' || $method eq 'post';
    return 403 unless $self->user_is_monitor_admin;

    return $self->_save_monitor_defaults if $method eq 'post';

    my $result =
      get_monitor_defaults($self->api_auth_params,
          expected_codes => ['failed_precondition']);

    if ($result->{error}) {

        # The settings rows are missing or ambiguous: say so on the page.
        if (($result->{connect_code} || '') eq 'failed_precondition') {
            $self->tpl_param('error',    $result->{error});
            $self->tpl_param('trace_id', $result->{trace_id});
            return $LEVEL_ERROR_STATUS{failed_precondition},
              $self->evaluate_template('tpl/monitors/defaults.html');
        }
        return $self->_handle_capi_error($result);
    }

    my $form = $self->_defaults_form_from_api($result->{data});
    unless ($form) {
        warn "GetMonitorDefaults returned no settings rows [trace: "
          . ($result->{trace_id} || 'none') . "]";
        return SERVER_ERROR;
    }

    return $self->_render_monitor_defaults_form(OK, $form);
}

sub _save_monitor_defaults {
    my $self = shift;

    my $form = $self->_defaults_form_from_post;
    return 400 unless $form;

    # Only what changed is sent. The level is compared with the option the
    # page selected, a list with the text the page rendered.
    my %edit;
    if ($form->{selected} ne $form->{orig}) {

        # The Mixed option is display-only, and only a Mixed form has it.
        return 400 if $form->{selected} eq $LEVEL_MIXED;

        $edit{otlp_log_level} = {
            _expected_level($form, 'v4'),
            _expected_level($form, 'v6'),
            value => '' . $form->{selected},
        };
    }
    for my $short (qw(v4 v6)) {
        my $checks = $form->{$short};
        next if $checks->{text} eq $checks->{orig};

        $edit{"base_checks_${short}_json"} = {
            expected_json => '' . $checks->{expected},
            value         => '' . $checks->{text},
        };
    }

    # Nothing was changed: the answer is a successful save of nothing, and
    # the API is not called.
    unless (%edit) {
        return $self->redirect(
            $self->manage_url('/manage/monitors/admin/defaults', {saved => 0}));
    }

    my $result = update_monitor_defaults($self->api_auth_params,
        %edit, expected_codes => $LEVEL_ERROR_CODES,);

    if ($result->{error}) {
        if (my $status = $self->_form_error_status($form, $result)) {
            return $self->_render_monitor_defaults_form($status, $form);
        }
        return $self->_handle_capi_error($result);
    }

    return $self->redirect(
        $self->manage_url('/manage/monitors/admin/defaults', {saved => 1}));
}

sub render_confirm_delete {
    my $self = shift;

    # Only allow GET requests for confirmation dialog
    return 405 unless $self->request->method eq 'get';

    my $name = $self->req_param('name');
    my $id   = $self->req_param('id');

    unless ($name && $id) {
        warn "Missing required parameters for delete confirmation: name=$name, id=$id";
        return NOT_FOUND;
    }

    # Get monitor details for display using shared method
    my ($mon, $error_code) = $self->_fetch_monitor_details($name);
    return $error_code if $error_code;

    # The id is the whole monitor or one address of a dual-stack monitor.
    my $address;
    if ($id ne $mon->{id_token}) {
        ($address) =
          grep { $_->{id_token} eq $id } @{monitor_display($mon)->{addresses}};
        return NOT_FOUND unless $address;
    }

    $self->tpl_param('monitor',        $mon);
    $self->tpl_param('delete_address', $address);
    return OK, $self->evaluate_template('tpl/monitors/confirm_delete_modal.html');
}

sub render_delete_monitor {
    my $self = shift;

    return 403 unless $self->check_auth_token;
    return 405 unless $self->request->method eq 'post';

    my $name = $self->req_param('name');
    my $id   = $self->req_param('id');

    unless ($name && $id) {
        warn "Missing required parameters for monitor deletion: name=$name, id=$id";
        if ($self->is_htmx) {
            $self->tpl_param('error', 'Unable to delete monitor');
            return OK, $self->evaluate_template('tpl/monitors/delete_error.html');
        }
        return $self->redirect($self->manage_url('/manage/monitors/'));
    }

    my $result = update_monitor_status(
        $self->api_auth_params,
        account => $self->current_account->{id_token},
        name    => $name,
        ids     => [split /,/, $id],
        status  => 'deleted',
    );

    if ($result->{code} < 300) {

        # Deleting one address of a dual-stack monitor leaves the monitor,
        # so go back to it; once no address is left, go to the list.
        my $redirect =
            $result->{data}->{monitor_remains}
          ? $self->manage_url('/manage/monitors/monitor', {name => $name})
          : $self->manage_url('/manage/monitors/');

        if ($self->is_htmx) {
            $self->request->header_out('HX-Redirect', $redirect);
            return OK, '';
        }
        return $self->redirect($redirect);
    }
    else {
        # Error case - use actual API error message
        my $error_msg = $result->{error}
          || 'Unable to delete monitor - please try again or contact support';

        if ($self->is_htmx) {
            $self->tpl_param('error',    $error_msg);
            $self->tpl_param('trace_id', $result->{trace_id}) if $result->{trace_id};
            return OK, $self->evaluate_template('tpl/monitors/delete_error.html');
        }

        # For non-HTMX, render the monitor page with error
        $self->tpl_param('error',    $error_msg);
        $self->tpl_param('trace_id', $result->{trace_id}) if $result->{trace_id};

        # Call render_monitor to show the page with error
        return $self->render_monitor();
    }
}

sub monitor_metrics {
    my $self   = shift;
    my %params = @_;

    # Determine the query mode + cache key. The Go API scopes by names, by the
    # X-Account header (account query), or across all accounts (admin).
    my $account_token;
    my $actual_names;
    my $all_accounts = 0;
    my %request;

    if ($params{id_token}) {
        $account_token = $params{id_token};
    }
    elsif ($params{names}) {
        $actual_names = $params{names};
        $request{names} = [split /,/, $params{names}];
    }
    elsif ($params{all_accounts}) {
        $all_accounts = 1;
        $request{all_accounts} = JSON::XS::true;
    }
    else {
        $account_token = $self->current_account->{id_token};
    }

    # Request-scoped caching to avoid multiple API calls
    my $cache_key =
        "_monitor_metrics_"
      . ($account_token || '') . '_'
      . ($actual_names  || '') . '_'
      . ($all_accounts ? 'all' : '');
    return $self->{$cache_key} if exists $self->{$cache_key};

    my $result = get_monitor_metrics_summary($self->api_auth_params,
        ($account_token ? (account => $account_token) : ()), %request,);

    if ($result->{code} == 200) {

        # breakdown_1h/breakdown_24h strings are pre-computed by the Go API.
        return $self->{$cache_key} = {
            success => 1,
            data    => $result->{data},
        };
    }

    # Graceful degradation: the page still renders with a metrics warning.
    return $self->{$cache_key} = {
        success  => 0,
        error    => $result->{error} || 'Metrics temporarily unavailable',
        trace_id => $result->{trace_id},
    };
}

1;
