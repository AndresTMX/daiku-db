-- Input sanitation for client data. The frontend normalizes and validates first (names trimmed and without symbols,
-- lowercase e-mail, phone in one format); these CHECKs are the real barrier for any other client of the API.
-- Names keep their case: «S.A. de C.V.», «Dr.» and «Ñandú» must survive. Only the e-mail is lowercase.
-- «[[:cntrl:]]» rejects control characters (including newlines) in single-line fields.

alter table public.clients
  add constraint clients_name_sane check (char_length(name) <= 120 and name !~ '[[:cntrl:]]');

alter table public.client_contacts
  add constraint client_contacts_name_sane check (char_length(name) <= 120 and name !~ '[[:cntrl:]]'),
  add constraint client_contacts_phone_sane check (phone is null or phone ~ '^\+?[0-9 ]{7,20}$'),
  add constraint client_contacts_email_sane check (
    email is null or (char_length(email) <= 254 and email ~ '^[a-z0-9._%+-]+@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$' and email !~ '\.\.')
  );

alter table public.client_addresses
  add constraint client_addresses_label_sane check (char_length(label) <= 40 and label !~ '[[:cntrl:]]'),
  add constraint client_addresses_street_sane check (char_length(street) <= 120 and street !~ '[[:cntrl:]]'),
  add constraint client_addresses_area_sane check (
    (neighborhood is null or (char_length(neighborhood) <= 80 and neighborhood !~ '[[:cntrl:]]'))
    and (city is null or (char_length(city) <= 80 and city !~ '[[:cntrl:]]'))
    and (state is null or (char_length(state) <= 80 and state !~ '[[:cntrl:]]'))
  ),
  add constraint client_addresses_postal_code_sane check (postal_code is null or postal_code ~ '^[0-9]{5}$'),
  add constraint client_addresses_reference_sane check (reference is null or char_length(reference) <= 500);

alter table public.client_comments
  add constraint client_comments_body_sane check (char_length(body) <= 2000);
