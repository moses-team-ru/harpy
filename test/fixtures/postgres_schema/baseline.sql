CREATE SCHEMA harpy_catalog;
CREATE SCHEMA harpy_catalog_partial;
CREATE SCHEMA harpy_catalog_private;

CREATE TABLE harpy_catalog.teams (
  tenant_id integer NOT NULL,
  team_id integer NOT NULL,
  PRIMARY KEY (tenant_id, team_id)
);

CREATE TABLE harpy_catalog.tickets (
  tenant_id integer NOT NULL,
  id integer NOT NULL,
  team_id integer NOT NULL,
  title varchar(120),
  obsolete text,
  PRIMARY KEY (tenant_id, id),
  FOREIGN KEY (tenant_id, team_id)
    REFERENCES harpy_catalog.teams (tenant_id, team_id)
);

CREATE INDEX tickets_team ON harpy_catalog.tickets (tenant_id, team_id)
  WHERE title IS NOT NULL;
CREATE VIEW harpy_catalog.ticket_ids AS
  SELECT tenant_id, id FROM harpy_catalog.tickets;

INSERT INTO harpy_catalog.teams VALUES (1, 7);
INSERT INTO harpy_catalog.tickets VALUES (1, 2, 7, 'SYNTHETIC_ROW_NOT_METADATA', NULL);

CREATE TABLE harpy_catalog_partial.visible (id int);
CREATE TABLE harpy_catalog_partial.withheld (id int, withheld_value text);
CREATE TABLE harpy_catalog_private.withheld_schema_relation (id int);

CREATE ROLE harpy_catalog_reader LOGIN PASSWORD 'harpy-synthetic-only';
GRANT USAGE ON SCHEMA harpy_catalog, harpy_catalog_partial TO harpy_catalog_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA harpy_catalog TO harpy_catalog_reader;
GRANT SELECT ON harpy_catalog_partial.visible TO harpy_catalog_reader;
GRANT SELECT (id) ON harpy_catalog_partial.withheld TO harpy_catalog_reader;
