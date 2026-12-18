alter function set_updated_at() set search_path = public;

revoke execute on function claim_partner_seat(text, text) from anon;
revoke execute on function is_partner()              from anon;
revoke execute on function next_doc_no(text)          from anon;
revoke execute on function receive_purchase(uuid)     from anon;
revoke execute on function confirm_sale(uuid)         from anon;