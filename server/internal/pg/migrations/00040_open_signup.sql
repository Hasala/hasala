-- +goose Up

-- +goose StatementBegin
DO $$
BEGIN
  IF current_user <> 'hasala_migrate' THEN
    RAISE EXCEPTION 'migrations must be applied as hasala_migrate, not %', current_user;
  END IF;
END $$;
-- +goose StatementEnd

ALTER TABLE signup_ceremonies
  ALTER COLUMN invite_code_hash DROP NOT NULL,
  DROP CONSTRAINT signup_ceremonies_sizes,
  ADD CONSTRAINT signup_ceremonies_sizes CHECK (
    (invite_code_hash IS NULL OR octet_length(invite_code_hash) = 32)
    AND octet_length(email_tag) = 32 AND octet_length(signup_nonce) = 32);

-- +goose Down
DELETE FROM signup_ceremonies WHERE invite_code_hash IS NULL;

ALTER TABLE signup_ceremonies
  DROP CONSTRAINT signup_ceremonies_sizes,
  ALTER COLUMN invite_code_hash SET NOT NULL,
  ADD CONSTRAINT signup_ceremonies_sizes CHECK (
    octet_length(invite_code_hash) = 32 AND octet_length(email_tag) = 32 AND octet_length(signup_nonce) = 32);
