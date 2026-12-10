-- Compatibilidad con el rol JDBC interno usado por Docker local.
-- No otorgar permisos a anon, authenticated ni acceso directo a tablas.
BEGIN;
GRANT USAGE ON SCHEMA sgi_captacion_privada TO sigi_app_user;
GRANT EXECUTE ON FUNCTION sgi_captacion_privada.registrar_v1(uuid,text,text,bigint,boolean,text,text,text,text,text) TO sigi_app_user;
COMMIT;
