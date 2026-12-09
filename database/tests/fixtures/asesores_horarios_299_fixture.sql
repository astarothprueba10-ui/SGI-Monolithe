-- Base desechable para probar las jornadas, sin registros reales.
DO $$ DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['anon','authenticated','sigi_app_user','sgi_backend_user','service_role'] LOOP IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=n) THEN EXECUTE format('CREATE ROLE %I',n); END IF; END LOOP; END $$;
CREATE SCHEMA sgi_asesores_privado;
CREATE TABLE public.seg_usuarios(id_usuario bigint PRIMARY KEY);
CREATE TABLE public.cfg_tipos_asesor(id_tipo_asesor bigint PRIMARY KEY,codigo text);
CREATE TABLE public.com_asesores(id_asesor bigint PRIMARY KEY,id_tipo_asesor bigint REFERENCES public.cfg_tipos_asesor);
CREATE TABLE sgi_asesores_privado.condiciones_laborales(id_condicion bigint PRIMARY KEY,id_asesor bigint,desde date);
CREATE TABLE sgi_asesores_privado.asistencias(id_asesor bigint,fecha date);
CREATE TABLE sgi_asesores_privado.marcaciones_asistencia(id_asesor bigint,fecha date);
CREATE FUNCTION sgi_asesores_privado.exigir(bigint,text,bigint DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF $1<>1 THEN RAISE EXCEPTION 'denegado'; END IF; END $$;
CREATE FUNCTION public.sp_listar_asesores() RETURNS TABLE(id_asesor bigint) LANGUAGE sql AS $$ SELECT id_asesor FROM public.com_asesores $$;
INSERT INTO public.seg_usuarios VALUES(1);
INSERT INTO public.cfg_tipos_asesor VALUES(1,'INTERNO'),(2,'EXTERNO');
INSERT INTO public.com_asesores VALUES(1,1),(2,1),(3,1),(4,2),(5,1);
INSERT INTO sgi_asesores_privado.condiciones_laborales SELECT id_asesor,id_asesor,current_date-10 FROM public.com_asesores;
