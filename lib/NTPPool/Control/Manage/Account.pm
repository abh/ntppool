package NTPPool::Control::Manage::Account;
use strict;
use NTPPool::Control::Manage;
use base              qw(NTPPool::Control::Manage);
use Combust::Constant qw(OK NOT_FOUND SERVER_ERROR);
use NP::CAPI::Account qw(
    get_account_users get_account_invites
    create_account get_account update_account remove_user_from_account create_user_task
    list_user_tasks get_user_task
    check_user_deletion_eligibility
    schedule_account_deletion cancel_account_deletion
    create_account_invite accept_account_invite resend_account_invite
    update_account_flags
);
use NP::CAPI::User qw(get_user schedule_user_deletion);
use DateTime;
use JSON::XS qw(encode_json decode_json);
use OpenTelemetry::Trace;
use OpenTelemetry -all;
use OpenTelemetry::Constants qw( SPAN_KIND_SERVER SPAN_STATUS_ERROR SPAN_STATUS_OK );
use experimental             qw( defer );
use Syntax::Keyword::Dynamically;

sub _get_request_context {
    my $self            = shift;
    my $x_forwarded_for = $self->request->header_in('X-Forwarded-For');
    return $x_forwarded_for ? {x_forwarded_for => $x_forwarded_for} : undef;
}

sub _account_users {
    my ($self, $account) = @_;
    my $cache_key = '_account_users_' . $account->{account_id};
    return $self->{$cache_key} if exists $self->{$cache_key};

    my $result =
      get_account_users($self->api_auth_params, account => $account->{id_token},);

    # undef (not an empty list) so callers can tell a failed lookup from an
    # empty team. connect_rpc logs the error.
    return $self->{$cache_key} = undef if $result->{error};

    # ✅ GOOD: Return API hashrefs directly (no ORM objects!)
    return $self->{$cache_key} = $result->{data}{users} || [];
}

sub _account_invites {
    my ($self, $account) = @_;
    my $cache_key = '_account_invites_' . $account->{account_id};
    return $self->{$cache_key} if exists $self->{$cache_key};

    my $result = get_account_invites(
        $self->api_auth_params,
        account  => $account->{id_token},
        for_user => JSON::XS::false,
    );

    # undef (not an empty list) so the page can say the list failed to load
    # rather than showing no invitations. connect_rpc logs the error.
    return $self->{$cache_key} = undef if $result->{error};

    # ✅ GOOD: Return API hashrefs directly (no ORM objects!)
    return $self->{$cache_key} = $result->{data}{invites} || [];
}

# _create_account returns the new account, or undef and the API result
# that had no account. connect_rpc logs an API error with its trace ID.
sub _create_account {
    my ($self, $name) = @_;

    $name ||= $self->user->{name} || 'My Account';

    my $data    = create_account($self->api_auth_params, name => $name,);
    my $account = !$data->{error} && $data->{data} && $data->{data}{account};
    return $account if $account;

    warn "CreateAccount returned no account [trace: "
      . ($data->{trace_id} || 'none') . "]"
      unless $data->{error};
    return undef, $data;
}

sub manage_dispatch {
    my $self = shift;
    $self->set_span_name("manage.account");

    my $account;

    if ($self->request->uri =~ m!^/manage/account/invite/!) {
        return $self->handle_invitation;
    }
    elsif ($self->request->uri =~ m!^/manage/account/invites/!) {
        return $self->render_user_invitations;
    }

    $self->tpl_params->{page}->{is_account} = 1;

    # Don't create an account for a server settings request.
    my $is_server_settings = $self->request->uri =~ m!^/manage/account/server-settings$!;
    return NOT_FOUND if $is_server_settings and ($self->req_param('a') || '') eq 'new';

    # support for creating a new account; we deliberately
    # don't want to look for a default account
    if (($self->req_param('a') || '') eq 'new') {
        return 403 unless $self->check_auth_token;

        ($account, my $failure) = $self->_create_account($self->req_param('name'));
        unless ($account) {

            # An answer without an error and without an account is the
            # API's fault, not the request's.
            my $status =
              $failure->{error} ? $self->capi_error_status($failure) : SERVER_ERROR;

            # A 4xx is about the request (a name the API refuses, say), and
            # the API's message says what; anything else gets the trace ID.
            if ($status >= 500) {
                $self->tpl_param('error',
                    'Could not create the account. Please try again. If this keeps happening, contact support and include the trace ID below.'
                );
                $self->tpl_param('trace_id', $failure->{trace_id});
            }
            else {
                $self->tpl_param('error',
                    "Could not create the account: $failure->{error}");
            }
            $self->tpl_param('account_error_title', 'Account not created');
            $self->tpl_param('account_error_back',  $self->manage_url('/manage/account'));
            return $status, $self->evaluate_template('tpl/user/account_error.html');
        }

        # Show the new account on its own page load. This request validated
        # the session for the previous account, so its sidebar, account list
        # and links are that account's, and the CreateAccount response has no
        # permissions for the form to check.
        return $self->redirect(
            $self->manage_url('/manage/account', {a => $account->{id_token}}));
    }

    $account = $self->current_account unless $account;

    unless ($account) {

        # A non-logged-in request can reach here with a truthy-but-invalid
        # user stub (validate_session returns valid:false at HTTP 200); send
        # those to login rather than an account error.
        return $self->login unless $self->is_logged_in;

        # The Go API auto-creates an account at login when the user has none
        # and no pending invitations. So a logged-in user with no account
        # should only get here if they have an invitation to act on...
        my $invites = $self->user_invites;
        unless (defined $invites) {
            $self->tpl_param('error',
                'We could not check your account invitations. Please reload the page to try again. If this keeps happening, contact support and include the trace ID below.'
            );
            my $failure = $self->{_user_invites_failure};
            $self->tpl_param('trace_id', $failure->{trace_id});
            return $self->capi_error_status($failure),
              $self->evaluate_template('tpl/user/account_error.html');
        }
        if (@$invites) {
            return $self->redirect("/manage/account/invites/");
        }

        # ...otherwise this is an unexpected backend state (e.g. the API
        # returned no account when one should exist). Surface it as an error
        # with the trace ID rather than a misleading "create an account" page.
        warn "no account and no invites for logged-in user "
          . ($self->user->{id_token} || '?');
        $self->tpl_param('error',
            'We could not load your account. Please try logging in again. If this keeps happening, contact support and include the trace ID below.'
        );
        return SERVER_ERROR, $self->evaluate_template('tpl/user/account_error.html');
    }

    # check access
    # Note: Account hashrefs from current_account() include permissions
    #
    # A frozen (pending-deletion) account has can_edit == 0, but its staff/owner
    # must still reach the dissolve page to see the scheduled state and cancel
    # it. The dissolve route enforces its own staff/member-cancel access below.
    my $is_dissolve = $self->request->uri =~ m!^/manage/account/dissolve$!;

    # A frozen account (scheduled for deletion) redirects, for everyone.
    # /manage/account must still render so a member sees the "scheduled for
    # deletion" banner and can cancel from it, and so staff sees the "deletion
    # scheduled" link. Only that one URI is excepted; the edit POST is refused
    # below and the Go API (ErrAccountFrozen) is the real enforcement.
    #
    # Anyone who may select a writable account sees its pages: its members
    # and any staff role. Changing the account and its team takes can_edit
    # (members, support_staff and vendor_admin); the monitor settings on the
    # same page are for monitor_admin.
    my $is_frozen_account_page = $account->{deletion_on}
      && $self->request->uri =~ m!^/manage/account$!;

    return $self->redirect("/manage/")
      unless ($account->{account_id} == 0
          or !$account->{deletion_on}
          or $is_dissolve
          or $is_frozen_account_page);

    if ($self->request->method eq 'post') {
        return 403 unless $self->check_auth_token;
    }

    if ($self->request->uri =~ m!^/manage/account$!) {
        if ($self->request->method eq 'post' and !$self->req_param('new_form')) {

            # The Go API refuses these writes too (FailedPrecondition for a
            # frozen account, PermissionDenied without can_edit); this turns
            # the frozen case into a clean message instead of a raw API error.
            if ($is_frozen_account_page) {
                $self->tpl_param('error',
                    'This account is scheduled for deletion and cannot be changed. Cancel the scheduled deletion first.'
                );
            }
            elsif ($account->{account_id} == 0 or $account->{permissions}{can_edit}) {
                return $self->render_account_edit;
            }
            else {
                return 403;
            }
        }
        return $self->render_account_form($account);
    }
    elsif ($self->request->uri =~ m!^/manage/account/monitor-config$!) {
        return 403 unless $self->user_is_monitor_admin;
        if ($self->request->method eq 'post') {
            return $self->render_monitor_config_update($account);
        }
        else {
            # GET request - return the edit form
            return $self->render_monitor_config_form($account);
        }
    }
    elsif ($is_server_settings) {
        return 403       unless $self->user_is_support_staff;
        return NOT_FOUND unless $self->request->method eq 'post';
        return $self->render_server_settings_update($account);
    }
    elsif ($self->request->uri =~ m!^/manage/account/team$!) {
        if ($self->request->method eq 'post') {

            # team.html shows the forms only to editors; a POST from anyone
            # else (a stale page, a crafted request) is refused, not ignored.
            return 403 unless $account->{permissions}{can_edit};

            return $self->render_users_invite($account, $self->req_param('invite_email'))
              if $self->req_param('invite_email');

            if (my $resend_id = $self->req_param('resend_invite_id')) {
                return $self->render_resend_invite($account, $resend_id);
            }

            # Self-removal used to be short-circuited here, which silently
            # no-op'd instead of telling the user why. The Go API owns the rule
            # (RemoveUserFromAccount: "you cannot remove yourself from an
            # account", no staff exemption), so pass it through and show the
            # API's message.
            if (my $delete_user_id = $self->req_param('user_id')) {
                return $self->_remove_user_from_account($account, $delete_user_id);
            }
        }
        return $self->render_users($account);
    }
    elsif ($self->request->uri =~ m!^/manage/account/download(/data/.*)?$!) {
        return $self->render_download($self->user);
    }
    elsif ($self->request->uri =~ m!^/manage/account/delete$!) {
        my $self_token   = $self->user->{id_token};
        my $target_token = $self_token;
        my $is_self      = 1;
        if (my $u_token = $self->req_param('u')) {
            if ($u_token ne $self_token) {
                return 403 unless $self->user_is_support_staff;

                my $lookup = get_user($self->api_auth_params, id_token => $u_token,);
                if (my $status = $self->capi_error_status($lookup, $lookup->{data}{user}))
                {
                    return $status;
                }

                $target_token = $u_token;
                $is_self      = 0;
            }
        }
        return $self->render_user_delete($target_token, $is_self);
    }
    elsif ($self->request->uri =~ m!^/manage/account/dissolve$!) {

        # Staff can do everything (view confirmation, schedule, cancel).
        # Any account member may POST a cancel to stop a scheduled deletion;
        # reaching here means current_account already authorized access to
        # this account. The GET confirmation page and the schedule POST stay
        # staff-only. The Go CancelAccountDeletion is the real enforcement.
        my $member_cancel = $self->request->method eq 'post'
          && $self->req_param('cancel');

        return 403 unless $self->user_is_support_staff || $member_cancel;
        return $self->render_account_dissolve($account);
    }

    return NOT_FOUND;
}

sub _remove_user_from_account {
    my ($self, $account, $user_id) = @_;
    my $users = $self->_account_users($account);
    unless (defined $users) {
        $self->tpl_param('error',
            'Could not load the account team, so no one was removed. Please try again.'
        );
        return $self->render_users($account);
    }
    my ($user) = grep { $_->{user_id} == $user_id } @$users;
    return $self->render_users($account)
      unless $user;

    my $data = remove_user_from_account(
        $self->api_auth_params,
        account  => $account->{id_token},
        id_token => $user->{id_token},
    );

    if ($data->{error}) {
        warn "Failed to remove user from account via API: " . $data->{error};
        warn "Trace ID: " . $data->{trace_id} if $data->{trace_id};

        # The API's messages are already user-facing ("you cannot remove
        # yourself from an account", "cannot remove the last user from an
        # account"), so show them rather than a generic retry prompt.
        $self->tpl_param('error',    $data->{error});
        $self->tpl_param('trace_id', $data->{trace_id});
        return $self->render_users($account);
    }

    # The API writes the audit log and queues the email.

    # _account_users cached the pre-removal list above to validate
    # $user_id; render_users below calls it again for the same account, so
    # without invalidating here it would replay that stale list instead of
    # reflecting the removal.
    delete $self->{'_account_users_' . $account->{account_id}};

    $self->render_users($account);
}

sub handle_invitation {
    my $self = shift;

    my ($code) = ($self->request->path =~ m{^/manage/account/invite/([^/]+)});
    warn "CODE: $code -- method: ", $self->request->method;
    return 404 unless $code;

    # on post requests the auth token has already been checked, so if it's
    # something else we show a confirmation page (GET request).
    if ($self->request->method ne 'post') {

        # For GET request, we need to fetch the invite to show confirmation page
        # Use get_account_invites to check if this code exists and get details
        my $invites_result = get_account_invites(
            $self->api_auth_params,
            for_user => JSON::XS::true,    # Get invites for the current user
        );

        if (my $status =
            $self->capi_error_status($invites_result, $invites_result->{data}))
        {
            return $status;
        }

        # Find the invite with matching code
        my $invite =
          (grep { $_->{code} eq $code } @{$invites_result->{data}{invites} // []})[0];
        return 404 unless $invite;

        if ($invite->{status} ne "pending") {
            return $self->render_invite_error("Invitation code has been used or expired");
        }

        return $self->render_user_invitations;
    }

    # POST request - accept the invitation via Go API
    # The API handles transaction, adding user to account, and logging
    my $result = accept_account_invite($self->api_auth_params, code => $code,);

    if ($result->{error}) {

        # Map CAPI error codes to user-friendly messages
        my $code_type = $result->{connect_code} // 'internal';

        if ($code_type eq 'not_found') {
            return $self->render_invite_error("Invitation not found");
        }
        elsif ($code_type eq 'failed_precondition') {
            return $self->render_invite_error("Invitation code has been used or expired");
        }
        elsif ($code_type eq 'permission_denied') {
            return $self->render_invite_error("This invitation is not for you");
        }
        elsif ($code_type eq 'unauthenticated') {
            return $self->render_invite_error(
                "You must be logged in to accept invitations");
        }
        else {
            return $self->render_invite_error(
                "Error accepting invitation: " . ($result->{error} // 'Unknown error'));
        }
    }

    # Success - user has been added to account
    my $account_id = $result->{data}{account_id};

    # we accepted an invite for a new user that didn't have a account yet, so
    # just 'start over' ...
    unless ($self->current_account) {
        return $self->redirect($self->manage_url("/manage"));
    }

    # Fetch the account to get its id_token for the redirect
    my $account_result = get_account($self->api_auth_params, id => $account_id,);

    if ($account_result->{error}) {

        # Fallback to manage page if we can't get account details
        return $self->redirect($self->manage_url("/manage"));
    }

    # go to the team page for the "new" account
    return $self->redirect(
        $self->manage_url(
            "/manage/account/team", {a => $account_result->{data}{account}{id_token}}
        )
    );
}

sub render_invite_error {
    my $self  = shift;
    my $error = shift;
    $self->tpl_param('invite_error', $error);
    return OK, $self->evaluate_template('tpl/account/invite_error.html');
}

sub render_users_invite {
    my ($self, $account, $email_address) = @_;

    my %errors = ();

    # Create invitation via Go API
    # The API handles all validation, email sending, and limits
    my $result = create_account_invite(
        $self->api_auth_params,
        account => $account->{id_token},
        email   => $email_address,
    );

    if ($result->{error}) {

        # Map CAPI error codes to user-friendly messages
        my $code = $result->{connect_code} // 'internal';

        if ($code eq 'already_exists') {

            # The API says whether the user is already on the account or
            # already has a pending invitation.
            $errors{invite_email} = $result->{error}
              || 'This email address is already on or invited to this account';
        }
        elsif ($code eq 'resource_exhausted') {
            $errors{invite_email} = 'Too many recent account invitations (limit: 5)';
        }
        elsif ($code eq 'permission_denied') {
            $errors{invite_email} =
              "You don't have permission to invite users to this account";
        }
        elsif ($code eq 'invalid_argument') {
            $errors{invite_email} = "Invalid email address";
        }
        else {
            $errors{invite_email} =
              "Failed to create invitation: " . ($result->{error} // 'Unknown error');
        }

        $self->tpl_param(errors => \%errors);
        return $self->render_users($account);
    }

    # Success - invitation created and email sent by Go API
    # Note: Logging is handled by Go API (audit log)
    return $self->render_users($account);
}

sub render_resend_invite {
    my ($self, $account, $invite_id) = @_;

    # The Go API enforces the rate limit (minimum gap between sends and a cap
    # per 24h window) and extends the invitation expiry; it also writes the
    # audit log. Perl just relays the result.
    my $result = resend_account_invite(
        $self->api_auth_params,
        account   => $account->{id_token},
        invite_id => 0 + int($invite_id),
    );

    if ($result->{error}) {
        my $code   = $result->{connect_code} // 'internal';
        my %errors = ();

        if ($code eq 'resource_exhausted') {
            $errors{resend} =
              $result->{error} || 'Too many invitation emails sent recently';
        }
        elsif ($code eq 'failed_precondition') {
            $errors{resend} =
              $result->{error} || 'This invitation can no longer be resent';
        }
        elsif ($code eq 'permission_denied') {
            $errors{resend} =
              "You don't have permission to manage invites for this account";
        }
        elsif ($code eq 'not_found') {
            $errors{resend} = 'Invitation not found';
        }
        else {
            $errors{resend} =
              "Failed to resend invitation: " . ($result->{error} // 'Unknown error');
        }

        $self->tpl_param(errors => \%errors);
        return $self->render_users($account);
    }

    # Success - email resent by Go API
    $self->tpl_param(resend_success => 1);
    return $self->render_users($account);
}

sub render_user_invitations {
    my $self = shift;

    my $user    = $self->user;
    my $invites = $self->user_invites;

    $self->tpl_param('user',    $user);
    $self->tpl_param('invites', $invites);

    my $status = OK;
    unless (defined $invites) {
        $self->tpl_param('invites_error', 1);
        $status = $self->capi_error_status($self->{_user_invites_failure});
    }
    return $status, $self->evaluate_template('tpl/user/invites.html');
}

sub render_users {
    my ($self, $account) = @_;

    my $invites = $self->_account_invites($account);
    my $users   = $self->_account_users($account);

    $self->tpl_param('invites',       $invites);
    $self->tpl_param('invites_error', 1) unless defined $invites;
    $self->tpl_param('users',         $users);
    $self->tpl_param('users_error',   1) unless defined $users;

    if ($self->user_is_any_staff) {

      # Use new AuditService API (eliminates N+1 query problem: ~150 queries → ~5 queries)
        my $logs = $self->account_logs(types => ['invitation', 'account-users'],);
        $self->tpl_param('logs', $logs);
    }

    return OK, $self->evaluate_template('tpl/account/team.html');
}

sub render_account_form {
    my ($self, $account) = @_;
    $self->tpl_param('account', $account);

    # One GetAccount call for the staff panels: the flags for support and
    # monitor staff, the counts for every staff role.
    if ($account && $self->user_is_any_staff) {
        my $want_flags = $self->user_is_support_staff || $self->user_is_monitor_admin;
        my $details    = $self->account_details(
            $account,
            include_flags  => $want_flags,
            include_counts => 1,
        );
        if ($details) {
            if ($want_flags && (my $flags = $details->{flags})) {
                $self->tpl_param('account_flags',  $flags);
                $self->tpl_param('monitor_config', $flags->{monitor_config});
            }
            $self->tpl_param('account_counts', $details->{counts});
        }
    }

    # todo: how do you end up here without an account?
    if ($self->user_is_any_staff && $self->current_account) {

      # Use new AuditService API (eliminates N+1 query problem: ~150 queries → ~5 queries)
        my $logs = $self->account_logs();
        $self->tpl_param('logs', $logs);
    }

    return OK, $self->evaluate_template('tpl/account/form.html');
}

sub render_account_edit {
    my $self = shift;

    my $id_token = $self->req_param('a');

    # manage_dispatch creates the account for a=new and redirects, so this
    # only edits existing accounts.

    # During PostgreSQL migration, we can't decode tokens or fetch from MySQL
    # Instead, we'll get the account from the API after updates
    return 404 unless $id_token;

    # Get account from API to populate the form before updates
    my $result = get_account($self->api_auth_params, account => $id_token,);

    if (my $status = $self->capi_error_status($result, $result->{data}{account})) {
        warn "Failed to get account via API: " . $result->{error} if $result->{error};
        warn "Trace ID: " . $result->{trace_id}                   if $result->{trace_id};
        return $status;
    }

    my $account_obj = $result->{data}{account};
    my $account     = $account_obj;

    my $old = {%$account};    # Shallow copy for logging

    my %update_data = ();
    for my $f (qw(name organization_name organization_url url_slug)) {
        my $v = $self->req_param($f) // '';
        $v =~ s/^\s+//;
        $v =~ s/\s+$//;
        $v = undef if ($f eq 'url_slug' and $v eq '');
        if (defined($v) && $v ne ($account->{$f} // '')) {
            $update_data{$f} = $v;
        }
    }

    # Handle boolean separately
    my $public_profile =
      $self->req_param('public_profile') ? JSON::XS::true : JSON::XS::false;
    if ($public_profile
        != ($account->{public_profile} ? JSON::XS::true : JSON::XS::false))
    {
        $update_data{public_profile} = $public_profile;
    }

    if (%update_data) {
        my $data = update_account(
            $self->api_auth_params,
            account => $account->{id_token},
            %update_data,
        );

        if ($data->{error}) {
            warn "Failed to update account via API: " . $data->{error};
            warn "Trace ID: " . $data->{trace_id} if $data->{trace_id};

            # Extract user-friendly error message if available
            my $error_msg =
              $data->{error} || 'Failed to update account. Please try again.';
            $self->tpl_param('error',    $error_msg);
            $self->tpl_param('trace_id', $data->{trace_id}) if $data->{trace_id};

            # Re-render with the values the user submitted so their input isn't
            # discarded on a validation error (e.g. a bad/reserved/duplicate slug).
            my %submitted = %$account;
            for my $f (qw(name organization_name organization_url url_slug)) {
                my $v = $self->req_param($f);
                $submitted{$f} = $v if defined $v;
            }
            $submitted{public_profile} = $self->req_param('public_profile') ? 1 : 0;
            return $self->render_account_form(\%submitted);
        }

        # Use the updated account returned by the API (no need for second call)
        $account_obj = $data->{data}{account};
        $account     = $account_obj;

# Note: Logging moved to Go API (UpdateAccount service)
# During PostgreSQL migration, cannot log to MySQL with account_id that only exists in PostgreSQL

    # Refresh account context so sidebar shows updated account name immediately
    # Without this, cached data persists and sidebar shows stale name until next page load
        $self->refresh_account_context();
    }

    return $self->render_account_form($account);
}

sub _format_task_for_template {
    my ($task) = @_;
    return unless $task;

    # Convert created_on_unix to formatted timestamp
    my $created_on = '';
    if ($task->{created_on_unix}) {
        my $dt = DateTime->from_epoch(epoch => $task->{created_on_unix});
        $created_on = $dt->ymd('-') . ' ' . $dt->hms(':');
    }

    return {
        id           => $task->{id},
        task         => $task->{task},
        status       => $task->{status},
        traceid      => $task->{traceid},
        created_on   => $created_on,
        download_url => $task->{download_url},
        status_url   => $task->{status_url},
        status_error => $task->{status_error},
    };
}

sub render_download {
    my ($self, $user) = @_;

    if ($self->request->uri
        =~ (m!^/manage/account/download/data/([^/]+)/([^/]+(\.tar\.gz|\.zip))$!))
    {
        my $traceid  = $1;
        my $filename = $2;
        return NOT_FOUND unless $traceid && $filename;
        warn "checking downloads for $traceid / $filename";

        my $result = get_user_task($self->api_auth_params, traceid => $traceid,);

        if (my $status = $self->capi_error_status($result, $result->{data}{task})) {
            return $status;
        }
        my $task = $result->{data}{task};
        return NOT_FOUND unless $task->{status_url};

        # Verify filename matches what's in the download_url
        return NOT_FOUND
          unless $task->{download_url} && $task->{download_url} =~ /\Q$filename\E$/;

        $self->request->header_out('Fastly-Follow' => '1');
        return $self->redirect($task->{status_url}, 302);
    }

    $self->tpl_param('user', $user);

    my $result = list_user_tasks($self->api_auth_params, task_type => 'download',);

    my $requests = [];
    if (!$result->{error} && $result->{data}{tasks}) {
        $requests = [map { _format_task_for_template($_) } @{$result->{data}{tasks}}];
    }

    $self->tpl_param('requests', $requests);

    if (@$requests && grep { !$_->{status} } @$requests) {
        $self->tpl_param('pending_requests', 1);
    }
    else {
        if ($self->request->method eq 'post') {
            my $data = create_user_task(
                $self->api_auth_params,
                task_type => 'download',
                status    => '',
            );

            if ($data->{error}) {
                warn "Failed to create download task via API: " . $data->{error};
                warn "Trace ID: " . $data->{trace_id} if $data->{trace_id};
                $self->tpl_param('error',
                    'Failed to create download request. Please try again.');
                return OK, $self->evaluate_template('tpl/user/download.html');
            }

            # to a GET request so reloading the page works
            return $self->redirect($self->manage_url('/manage/account/download'));
        }
    }
    return OK, $self->evaluate_template('tpl/user/download.html');
}

sub render_user_delete {
    my ($self, $target_id_token, $is_self) = @_;

    my $tracer = NP::Tracing->tracer;
    my $span   = $tracer->create_span(
        name => "render_user_delete",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);

    # Fetch target user for template rendering. When acting on self, use the
    # already-loaded session user; otherwise look up the target via the API.
    my $user;
    if ($is_self) {
        $user = $self->user;
    }
    else {
        my $lookup = get_user($self->api_auth_params, id_token => $target_id_token,);
        return NOT_FOUND if $lookup->{error};
        $user = $lookup->{data}{user} or return NOT_FOUND;
    }

    $self->tpl_param('user', $user);

    # Check deletion eligibility using new consolidated API.
    # Pass id_token only when targeting another user; the API treats the
    # caller as self when id_token is omitted.
    my $result =
      check_user_deletion_eligibility($self->api_auth_params,
          ($is_self ? () : (id_token => $target_id_token)),
      );

    if ($result->{error}) {
        warn "CheckUserDeletionEligibility error: " . $result->{error};
        warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};
        $self->tpl_param('delete_available', 0);
        $self->tpl_param('delete_blockers',
            ["Error checking deletion eligibility: " . $result->{error}]);
        return OK, $self->evaluate_template('tpl/user/delete_confirmation.html');
    }

    my $eligibility = $result->{data};

    $self->tpl_param('delete_available', $eligibility->{can_delete});
    $self->tpl_param('delete_blockers',  $eligibility->{blockers})
      if @{$eligibility->{blockers} || []};

    return OK, $self->evaluate_template('tpl/user/delete_confirmation.html')
      unless $eligibility->{can_delete};

    if ($self->request->method eq 'post') {

        my $result =
          schedule_user_deletion($self->api_auth_params,
              ($is_self ? () : (id_token => $target_id_token)),
          );

        if ($result->{error}) {
            warn "Failed to schedule user deletion: " . $result->{error};
            warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};
            $self->tpl_param('error',
                "Failed to schedule account deletion: " . $result->{error});
            $self->tpl_param('trace_id', $result->{trace_id});
            return OK, $self->evaluate_template('tpl/user/delete_confirmation.html');
        }

        # The API schedules the deletion task and queues the email to the target user.
        my $updated_user = $result->{data}{user};

        if ($is_self) {
            return $self->redirect($self->manage_url('/manage/logout'));
        }

        $self->tpl_param('user', $updated_user);
        return OK, $self->evaluate_template('tpl/user/delete_scheduled.html');
    }

    return OK, $self->evaluate_template('tpl/user/delete_confirmation.html');
}

sub render_account_dissolve {
    my ($self, $account) = @_;

    my $tracer = NP::Tracing->tracer;
    my $span   = $tracer->create_span(
        name => "render_account_dissolve",
        kind => SPAN_KIND_SERVER,
    );
    dynamically otel_current_context = otel_context_with_span($span);

    $self->tpl_param('account', $account);

    # Cancel an already-scheduled deletion
    if ($self->request->method eq 'post' and $self->req_param('cancel')) {
        my $result = cancel_account_deletion($self->api_auth_params,
            account_id_token => $account->{id_token},);

        if ($result->{error}) {
            warn "Failed to cancel account deletion: " . $result->{error};
            warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};
            $self->tpl_param('error',
                "Could not cancel scheduled deletion: " . $result->{error});
            $self->tpl_param('trace_id', $result->{trace_id});
            return OK, $self->evaluate_template('tpl/account/dissolve_confirmation.html');
        }

        return $self->redirect(
            $self->manage_url('/manage/account', {a => $account->{id_token}}));
    }

    # Schedule a deletion. The API picks the deletion date (fixed 7-day delay).
    if ($self->request->method eq 'post') {
        my $result = schedule_account_deletion($self->api_auth_params,
            account_id_token => $account->{id_token},);

        if ($result->{error}) {
            warn "Failed to schedule account deletion: " . $result->{error};
            warn "Trace ID: " . $result->{trace_id} if $result->{trace_id};
            $self->tpl_param('error', "Could not schedule deletion: " . $result->{error});
            $self->tpl_param('trace_id', $result->{trace_id});
            return OK, $self->evaluate_template('tpl/account/dissolve_confirmation.html');
        }

        my $data = $result->{data} || {};

        if ($data->{scheduled}) {

            # Land on the dissolve page so the just-scheduled pending state
            # (and the cancel option) is shown. /manage/account renders for a
            # frozen account too, but it only carries a link back here.
            return $self->redirect(
                $self->manage_url(
                    '/manage/account/dissolve', {a => $account->{id_token}}
                )
            );
        }

        # Blockers: surface them on the confirmation page. The API also
        # returns a structured details hashref but the blockers list already
        # carries the human-readable strings the template needs.
        $self->tpl_param('blockers',        $data->{blockers}             || []);
        $self->tpl_param('orphaned_emails', $data->{orphaned_user_emails} || []);

        return OK, $self->evaluate_template('tpl/account/dissolve_confirmation.html');
    }

    # GET: show pending state or scheduling form
    if ($account->{deletion_on}) {
        my $display = $account->{deletion_on};
        $display =~ s/T.*//;    # date-only display for RFC3339 input

        $self->tpl_param('pending',     1);
        $self->tpl_param('deletion_on', $display);
    }

    return OK, $self->evaluate_template('tpl/account/dissolve_confirmation.html');
}

sub render_monitor_config_form {
    my ($self, $account) = @_;

    # Check if this is a cancel request
    if ($self->request->header('X-Cancel')) {
        return $self->render_monitor_config_display($account);
    }

    # This method returns the monitor config form for HTMX requests
    my $config = $self->account_monitor_config($account);

    # account_monitor_config() already logged the error; fall back to the
    # display template so the error alert renders instead of an editable form
    # with a blank config.
    return $self->render_monitor_config_display($account) unless $config;

    $self->tpl_param('monitor_config', $config);
    $self->tpl_param('account',        $account);

    return OK, $self->evaluate_template('tpl/account/monitor_config_edit_form.html');
}

sub render_monitor_config_update {
    my ($self, $account) = @_;

    my %update_data = ();

    # Process form parameters
    # Always include monitor_enabled since checkboxes don't send unchecked values
    # API expects boolean values, not integers
    $update_data{monitor_enabled} =
      $self->req_param('monitor_enabled') ? JSON::XS::true : JSON::XS::false;

    if (defined $self->req_param('monitor_limit')) {
        my $limit = $self->req_param('monitor_limit');
        if ($limit =~ /^\-?\d+$/) {
            $update_data{monitor_limit} = 0 + $limit;
        }
    }

    if (defined $self->req_param('monitors_per_server_limit')) {
        my $per_server = $self->req_param('monitors_per_server_limit');

        # 0 is meaningful: it clears the per-account override, the same way
        # monitor_limit = 0 does. Don't reject it.
        if ($per_server =~ /^\d+$/) {
            $update_data{monitors_per_server_limit} = 0 + $per_server;
        }
    }

    my $result = update_account_flags(
        $self->api_auth_params,
        account => $account->{id_token},
        %update_data,
    );

    # The response carries the effective config (defaults already applied), so
    # the display below renders the new values without a second round trip.
    my $config = $result->{data}{flags}{monitor_config};
    unless ($self->capi_error_status($result, $config)) {
        $self->tpl_param('success', 'Monitor configuration updated successfully');
    }

    return $self->render_monitor_config_display($account, $config);
}

sub render_monitor_config_display {
    my ($self, $account, $config) = @_;

    # This method returns the monitor config display section for HTMX updates.
    # The update path passes the values the API just returned; everyone else
    # fetches them. A failed fetch leaves monitor_config unset so the template
    # renders the error alert instead of a blank config.
    $config ||= $self->account_monitor_config($account);
    $self->tpl_param('monitor_config', $config) if $config;
    $self->tpl_param('account',        $account);
    $self->tpl_param('error',          'Unable to load monitor configuration')
      if !$config && !$self->tpl_param('error');

    # Use clean template for HTMX responses (no debug sections)
    return OK, $self->evaluate_template('tpl/account/monitor_config_display_clean.html');
}

sub render_server_settings_update {
    my ($self, $account) = @_;

    my $allow =
      defined $self->req_param('allow_unverified_servers')
      ? JSON::XS::true
      : JSON::XS::false;
    my $result = update_account_flags(
        $self->api_auth_params,
        account                  => $account->{id_token},
        allow_unverified_servers => $allow,
    );

    my $flags     = $result->{data}{flags};
    my $have_flag = $flags && exists $flags->{allow_unverified_servers};
    if ($self->capi_error_status($result, $have_flag)) {
        $self->tpl_param('server_settings_error',
            $result->{error} || 'Unable to update server settings');
        $self->tpl_param('trace_id', $result->{trace_id}) if $result->{trace_id};

        # Show the submitted value again rather than asking the API a second time.
        $flags = {allow_unverified_servers => $allow};
    }
    else {
        $self->tpl_param('server_settings_saved', 1);
    }

    $self->tpl_param('account',       $account);
    $self->tpl_param('account_flags', $flags);
    return OK, $self->evaluate_template('tpl/account/server_settings_section.html');
}

1;
