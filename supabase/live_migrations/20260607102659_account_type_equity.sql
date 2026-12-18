-- Add an "equity" account type for partner-capital / owner-equity accounts.
-- These are still real accounts in the books, but they're used as the
-- counterpart side when owners contribute capital or take drawings — and
-- the UI treats them separately from operating Bank/Cash accounts.
alter type public.account_type add value if not exists 'equity';