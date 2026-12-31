-- Immich's extensions in its database, made and updated by Postgres's own user: only a superuser may make vchord. Safe to
-- run again. Before every start of Immich (immich.nix), and before a copy of its database goes back in (put-back.sh). Both
-- run it in one transaction, so a power cut can't keep an update and lose its reindex
SELECT COALESCE(installed_version, '') AS vchord_before FROM pg_available_extensions WHERE name = 'vchord' \gset

CREATE EXTENSION IF NOT EXISTS unaccent;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS cube;
CREATE EXTENSION IF NOT EXISTS earthdistance;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS vector;
CREATE EXTENSION IF NOT EXISTS vchord;
ALTER EXTENSION unaccent UPDATE;
ALTER EXTENSION "uuid-ossp" UPDATE;
ALTER EXTENSION cube UPDATE;
ALTER EXTENSION earthdistance UPDATE;
ALTER EXTENSION pg_trgm UPDATE;
ALTER EXTENSION vector UPDATE;
ALTER EXTENSION vchord UPDATE;
ALTER SCHEMA public OWNER TO immich;

-- Reason: a new VectorChord can't use the old one's indexes (Immich's docs, "Updating VectorChord")
SELECT COALESCE(installed_version, '') AS vchord_after FROM pg_available_extensions WHERE name = 'vchord' \gset
SELECT (:'vchord_before' != '' AND :'vchord_before' != :'vchord_after') AS vchord_updated \gset
-- Only the ones there: a first start of Immich that failed made none
\if :vchord_updated
  SELECT format('REINDEX INDEX public.%I', relname) FROM pg_class
    WHERE relkind = 'i' AND relnamespace = 'public'::regnamespace AND relname IN ('face_index', 'clip_index') \gexec
\endif
