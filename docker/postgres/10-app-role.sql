-- The Mix setup, reset, and test tasks create their own databases.
-- This local app role does not administer the PostgreSQL cluster.
CREATE ROLE becerra WITH LOGIN CREATEDB NOSUPERUSER NOCREATEROLE NOREPLICATION NOBYPASSRLS
    PASSWORD 'becerra';
