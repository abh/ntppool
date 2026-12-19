use strict;
use warnings;
use Test::More;
use lib 'lib';
use NP::InvoiceTax qw(invoice_tax_terms customer_form_fields @INVOICE_TAX_FIELDS);

my ($terms, $error) = invoice_tax_terms({});
is $terms, undef, 'no terms without a country';
like $error, qr/country/i, 'the country is required';

($terms, $error) = invoice_tax_terms({billing_country => 'DE'});
is $error, undef, 'a country alone is enough';
is_deeply $terms, {billing_address => {country => 'DE'}}, 'only the country is sent';

($terms, $error) = invoice_tax_terms(
    {   billing_country     => 'de',
        billing_postal_code => '10115',
        billing_line1       => 'Example Str. 1',
        billing_city        => 'Berlin',
        billing_line2       => '',
        billing_state       => '',
        vat_id              => 'DE123456789',
        legal_name          => 'Example GmbH',
    }
);
is $error, undef, 'all fields';
is_deeply $terms,
  {   billing_address => {
          country     => 'de',
          postal_code => '10115',
          line1       => 'Example Str. 1',
          city        => 'Berlin',
      },
      vat_id     => 'DE123456789',
      legal_name => 'Example GmbH',
  },
  'empty fields are left out; the API checks and normalizes the rest';

ok scalar(grep { $_ eq 'billing_postal_code' } @INVOICE_TAX_FIELDS),
  'the postal code is a form field';
ok scalar(grep { $_ eq 'vat_id' } @INVOICE_TAX_FIELDS), 'the VAT ID is a form field';

is_deeply { customer_form_fields(undef) }, {}, 'no details fill in nothing';
is_deeply { customer_form_fields({}) }, {},
  'a customer with none of them fills in nothing';
is_deeply {
    customer_form_fields(
        {   billing_address => {
                line1       => 'Example Str. 1',
                city        => 'Berlin',
                postal_code => '10115',
                country     => 'DE',
            },
            vat_id     => 'DE123456789',
            legal_name => 'Example GmbH',
        }
    )
},
  {   billing_line1       => 'Example Str. 1',
      billing_line2       => '',
      billing_city        => 'Berlin',
      billing_state       => '',
      billing_postal_code => '10115',
      billing_country     => 'DE',
      vat_id              => 'DE123456789',
      legal_name          => 'Example GmbH',
  },
  'the Stripe customer fills in the address, VAT ID and legal name';

done_testing;
