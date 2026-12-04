ALTER TABLE harpy_catalog.tickets
  DROP COLUMN obsolete,
  ALTER COLUMN title TYPE varchar(80);
