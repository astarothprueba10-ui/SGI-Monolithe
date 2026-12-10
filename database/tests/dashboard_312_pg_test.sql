\set ON_ERROR_STOP on
-- Exclusivamente PostgreSQL desechable: fixture sintético.
DO $$ DECLARE n text; BEGIN FOREACH n IN ARRAY ARRAY['anon','authenticated','sigi_app_user','sgi_backend_user','service_role'] LOOP IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=n) THEN EXECUTE format('CREATE ROLE %I NOLOGIN',n); END IF; END LOOP; END $$;
CREATE SCHEMA sgi_asesores_privado;
CREATE TABLE public.seg_usuarios(id_usuario bigint PRIMARY KEY,id_persona bigint);
CREATE TABLE public.seg_roles(id_rol integer PRIMARY KEY,codigo text,activo boolean);
CREATE TABLE public.seg_usuarios_roles(id_usuario bigint,id_rol integer,activo boolean,fecha_revocacion timestamptz);
CREATE TABLE public.com_asesores(id_asesor bigint PRIMARY KEY,id_persona bigint);
CREATE TABLE public.inm_lotes(id_lote bigint PRIMARY KEY,id_proyecto bigint);
CREATE TABLE public.cfg_monedas(id_moneda integer PRIMARY KEY,codigo text);
CREATE TABLE public.cfg_estados_venta(id_estado_venta integer PRIMARY KEY,codigo text);
CREATE TABLE public.cfg_estados_comision(id_estado_comision integer PRIMARY KEY,codigo text);
CREATE TABLE public.ven_ventas(id_venta bigint PRIMARY KEY,id_lote bigint,id_moneda integer,id_estado_venta integer,precio_venta numeric,fecha_venta timestamptz,id_usuario_registro bigint);
CREATE TABLE public.com_ventas_asesores(id_venta_asesor bigint PRIMARY KEY,id_venta bigint,id_asesor bigint,porcentaje_participacion numeric);
CREATE TABLE public.com_comisiones(id_comision bigint PRIMARY KEY,id_venta_asesor bigint,id_moneda integer,id_estado_comision integer,monto_comision_final numeric,fecha_generacion timestamptz,fecha_pago timestamptz,snapshot_motor jsonb);
CREATE TABLE sgi_asesores_privado.liquidacion_conceptos(tipo text,origen bigint,activo boolean);
CREATE FUNCTION public.fn_usuario_tiene_permiso_seguridad(a bigint,p varchar) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT a IN (1,2,3) AND (p IN ('dashboard.view','sales.view') OR (a=3 AND p='advisors.view')) $$;
CREATE FUNCTION public.fn_crm_puede_consultar_venta_v1(a bigint,v bigint) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT a=3 OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN public.com_asesores c USING(id_asesor) JOIN public.seg_usuarios u USING(id_persona) WHERE va.id_venta=v AND u.id_usuario=a) $$;
CREATE FUNCTION sgi_asesores_privado.anulacion_bloqueante(v bigint) RETURNS bigint LANGUAGE sql STABLE AS $$ SELECT NULL::bigint $$;
INSERT INTO public.seg_usuarios VALUES(1,10),(2,20),(3,30);
INSERT INTO public.seg_roles VALUES(1,'ASESOR',true),(2,'GERENCIA',true);
INSERT INTO public.seg_usuarios_roles VALUES(1,1,true,null),(2,1,true,null),(3,2,true,null);
INSERT INTO public.com_asesores VALUES(1,10),(2,20);
INSERT INTO public.inm_lotes VALUES(1,1),(2,2),(3,1),(4,1);
INSERT INTO public.cfg_monedas VALUES(1,'PEN'),(2,'USD');
INSERT INTO public.cfg_estados_venta VALUES(1,'CONTRATADA'),(2,'ANULADA'),(3,'PENDIENTE');
INSERT INTO public.cfg_estados_comision VALUES(1,'PENDIENTE'),(2,'APROBADA'),(3,'PAGADA');
INSERT INTO public.ven_ventas VALUES(100,1,1,1,100000,'2026-12-05T12:00:00-05:00',1),(101,2,2,1,20000,'2026-12-05T12:00:00-05:00',2),(102,3,1,2,50000,'2026-11-05T12:00:00-05:00',1),(103,4,1,3,90000,'2026-12-05T12:00:00-05:00',1);
INSERT INTO public.com_ventas_asesores VALUES(1000,100,1,50),(1001,100,2,50),(1002,101,2,100),(1003,102,1,100),(1004,103,1,100);
INSERT INTO public.com_comisiones VALUES
 (1,1000,1,1,1000,'2026-12-05T12:00:00-05:00',null,'{}'),
 (2,1001,1,2,2000,'2026-12-05T12:00:00-05:00',null,'{}'),
 (3,1002,2,3,300,'2026-11-05T12:00:00-05:00','2026-12-07T12:00:00-05:00','{}'),
 (4,1003,1,3,500,'2026-11-05T12:00:00-05:00','2026-12-07T12:00:00-05:00','{}');
INSERT INTO sgi_asesores_privado.liquidacion_conceptos VALUES('COMISION',2,true);
\ir ../migrations/312_dashboard_comercial_indicadores_v1.sql
DO $$
DECLARE j jsonb;
BEGIN
 j:=sgi_dashboard_privado.comercial_v1(1,'ASESOR','2026-12-01 00:00-05','2027-01-01 00:00-05',NULL);
 IF jsonb_array_length(j->'ventas')<>1 OR (j->'ventas'->0->>'importe')::numeric<>50000 OR (j->'ventas'->0->>'cantidad')::int<>1 THEN RAISE EXCEPTION 'Venta atribuida incorrecta: %',j; END IF;
 IF jsonb_array_length(j->'comisiones')<>1 OR (j->'comisiones'->0->>'generadas')::numeric<>1000 OR (j->'comisiones'->0->>'pagadas')::numeric<>500 THEN RAISE EXCEPTION 'Comisión propia o conservación incorrecta: %',j; END IF;
 j:=sgi_dashboard_privado.comercial_v1(3,'GERENCIA','2026-12-01 00:00-05','2027-01-01 00:00-05',NULL);
 IF jsonb_array_length(j->'ventas')<>2 OR (j->'ventas'->0->>'importe')::numeric<>100000 OR (j->'ventas'->1->>'importe')::numeric<>20000 THEN RAISE EXCEPTION 'Total global o monedas incorrectos: %',j; END IF;
 IF (j->'comisiones'->0->>'reservadas')::numeric<>2000 OR (j->'comisiones'->1->>'pagadas')::numeric<>300 THEN RAISE EXCEPTION 'Situaciones incorrectas: %',j; END IF;
 j:=sgi_dashboard_privado.comercial_v1(3,'GERENCIA','2026-12-01 00:00-05','2027-01-01 00:00-05',2);
 IF jsonb_array_length(j->'ventas')<>1 OR j->'ventas'->0->>'moneda'<>'USD' OR (j->'ventas'->0->>'importe')::numeric<>20000 THEN RAISE EXCEPTION 'Proyecto incorrecto: %',j; END IF;
 BEGIN PERFORM sgi_dashboard_privado.comercial_v1(1,'GERENCIA','2026-12-01 00:00-05','2027-01-01 00:00-05',NULL); RAISE EXCEPTION 'El asesor pudo consultar Gerencia'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DASHBOARD_DENEGADO|%' THEN RAISE; END IF; END;
 IF has_schema_privilege('anon','sgi_dashboard_privado','USAGE') OR has_function_privilege('anon','sgi_dashboard_privado.comercial_v1(bigint,text,timestamptz,timestamptz,bigint)','EXECUTE') OR has_function_privilege('authenticated','sgi_dashboard_privado.comercial_v1(bigint,text,timestamptz,timestamptz,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Permiso público indebido'; END IF;
END $$;
