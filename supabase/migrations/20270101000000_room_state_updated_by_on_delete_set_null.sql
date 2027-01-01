-- Ensure deleting a user account does not fail due to room_state.updated_by
-- referencing auth.users(id) without ON DELETE SET NULL.
DO $$
DECLARE
  fk_name text;
BEGIN
  SELECT tc.constraint_name
  INTO fk_name
  FROM information_schema.table_constraints tc
  JOIN information_schema.key_column_usage kcu
    ON tc.constraint_name = kcu.constraint_name
   AND tc.table_schema = kcu.table_schema
  WHERE tc.table_schema = 'public'
    AND tc.table_name = 'room_state'
    AND kcu.column_name = 'updated_by'
    AND tc.constraint_type = 'FOREIGN KEY'
  LIMIT 1;

  IF fk_name IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.room_state DROP CONSTRAINT %I', fk_name);
  END IF;

  ALTER TABLE public.room_state
    ADD CONSTRAINT room_state_updated_by_fkey
    FOREIGN KEY (updated_by) REFERENCES auth.users(id)
    ON DELETE SET NULL;
END $$;
