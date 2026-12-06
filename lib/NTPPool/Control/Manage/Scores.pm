package NTPPool::Control::Manage::Scores;
use strict;

# Manage site wrapper for Scores controller
# Inherits from Manage (first) to get account context setup via init()
# Inherits from Scores to get server_data and other methods

use NTPPool::Control::Manage;
use NTPPool::Control::Scores;
use parent     qw(NTPPool::Control::Manage NTPPool::Control::Scores);
use List::Util qw(any);

# init comes from Manage (sets up account context)
# Explicitly use Scores::render since Manage::render would be found first in MRO
sub render {
    my $self = shift;
    return $self->NTPPool::Control::Scores::render(@_);
}

sub score_account_links {
    my ($self, $account) = @_;

    my $profile_url =
      ($account->{public_profile} && $account->{public_url})
      ? $self->www_url($account->{public_url})
      : undef;

    my $token = $account->{id_token};
    my $manage_url;
    if ($token
        && ($self->user_is_support_staff
            || any { $_->{id_token} eq $token } @{$self->user_accounts})
      )
    {
        $manage_url = $self->manage_url('/manage/account', {a => $token});
    }

    return {
        name_url   => $profile_url || $manage_url,
        manage_url => $profile_url ? $manage_url : undef,
    };
}

1;
