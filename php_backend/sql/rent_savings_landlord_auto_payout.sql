-- Landlord Auto-Payout columns for Rent Savings accounts
ALTER TABLE rent_savings_accounts
  ADD COLUMN IF NOT EXISTS landlord_name VARCHAR(120) NULL,
  ADD COLUMN IF NOT EXISTS landlord_phone VARCHAR(30) NULL,
  ADD COLUMN IF NOT EXISTS landlord_operator VARCHAR(20) NULL,
  ADD COLUMN IF NOT EXISTS auto_payout TINYINT(1) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_auto_payout_at DATETIME NULL;
