package NP::InvoiceTax;
use strict;
use warnings;
use Exporter 'import';

# The invoice form's fields for Stripe Tax: the customer's billing address,
# VAT ID and legal name. Only the country is required.

our @EXPORT_OK = qw(invoice_tax_terms customer_form_fields @INVOICE_TAX_FIELDS);

my @ADDRESS_FIELDS = qw(line1 line2 city state postal_code country);

our @INVOICE_TAX_FIELDS = ((map {"billing_$_"} @ADDRESS_FIELDS), qw(vat_id legal_name));

# invoice_tax_terms takes the form values (already trimmed) and returns
# ($terms, $error): the billing_address, vat_id and legal_name parts of the
# API's InvoiceTerms, or a message when the country is missing. Empty fields
# are left out. The API checks the country code and the VAT ID.
sub invoice_tax_terms {
    my $form = shift;

    return undef, "Enter the customer's country as a two-letter code, for example DE."
      unless length($form->{billing_country} // '');

    my %address;
    for my $field (@ADDRESS_FIELDS) {
        my $value = $form->{"billing_$field"} // '';
        $address{$field} = $value if length $value;
    }

    my %terms = (billing_address => \%address);
    for my $field (qw(vat_id legal_name)) {
        my $value = $form->{$field} // '';
        $terms{$field} = $value if length $value;
    }
    return \%terms, undef;
}

# customer_form_fields turns the Stripe customer's details from the API
# (GetInvoiceCustomerDetails: billing_address, vat_id, legal_name) into the
# form's fields, for the form to start from. A detail the customer doesn't
# have fills in nothing.
sub customer_form_fields {
    my $details = shift or return;
    my %fields;
    if (my $address = $details->{billing_address}) {
        $fields{"billing_$_"} = $address->{$_} // '' for @ADDRESS_FIELDS;
    }
    for my $field (qw(vat_id legal_name)) {
        $fields{$field} = $details->{$field} if defined $details->{$field};
    }
    return %fields;
}

1;
