\set ON_ERROR_STOP on
-- Se ejecuta después de captacion_web_313_pg_test.sql, solo en BD desechable.
CREATE ROLE sigi_app_user NOLOGIN;
ALTER TABLE public.crm_prospectos_intereses ADD COLUMN id_lote_interes bigint;
CREATE TABLE public.inm_etapas(id_etapa bigint PRIMARY KEY,id_proyecto bigint,nombre varchar,activo boolean);
CREATE TABLE public.inm_manzanas(id_manzana bigint PRIMARY KEY,id_etapa bigint,id_proyecto bigint,codigo varchar,activo boolean);
CREATE TABLE public.cfg_estados_lote(id_estado_lote int PRIMARY KEY,codigo varchar,activo boolean,permite_reserva boolean,permite_venta boolean);
CREATE TABLE public.inm_lotes(id_lote bigint PRIMARY KEY,id_manzana bigint,id_proyecto bigint,id_estado_lote int,codigo varchar,numero varchar,area_m2 numeric,activo boolean);
CREATE TABLE public.inm_planos_interactivos(id_plano_interactivo bigint PRIMARY KEY,id_proyecto bigint,id_etapa bigint,ancho_referencia numeric,alto_referencia numeric,vigente boolean);
CREATE TABLE public.inm_lotes_geometrias(id_plano_interactivo bigint,id_lote bigint,id_proyecto bigint,puntos jsonb,etiqueta_x numeric,etiqueta_y numeric,rotacion_etiqueta numeric,orden_capa int,activo boolean,visible boolean);
INSERT INTO public.inm_proyectos VALUES(3,'Proyecto sin plano',true);
INSERT INTO public.cms_proyectos_visibilidad VALUES(3,true);
INSERT INTO public.inm_etapas VALUES(1,1,'Etapa 1',true),(2,2,'Etapa oculta',true),(3,3,'Etapa 3',true);
INSERT INTO public.inm_manzanas VALUES(1,1,1,'A',true),(2,2,2,'B',true),(3,3,3,'C',true);
INSERT INTO public.cfg_estados_lote VALUES(1,'DISPONIBLE',true,true,true),(2,'VENDIDO',true,false,false);
INSERT INTO public.inm_lotes VALUES(1,1,1,1,'A1','1',120,true),(2,1,1,2,'A2','2',120,true),(3,2,2,1,'B1','1',100,true),(4,3,3,1,'C1','1',110,true),(5,1,1,1,'A3','3',120,false);
INSERT INTO public.inm_planos_interactivos VALUES(1,1,NULL,100,100,true);
INSERT INTO public.inm_lotes_geometrias VALUES
(1,1,1,'[{"x":0,"y":0,"datoPrivado":"no publicar"},{"x":10,"y":0},{"x":10,"y":10},{"x":0,"y":10}]',5,5,0,0,true,true),
(1,2,1,'[{"x":10,"y":0},{"x":20,"y":0},{"x":20,"y":10},{"x":10,"y":10}]',15,5,0,0,true,false);
\ir ../migrations/315_captacion_permiso_jdbc_local_v1.sql
\ir ../migrations/316_plano_publico_cotizacion_lotes_v1.sql
SET ROLE sigi_cms_user;
SELECT sgi_captacion_privada.registrar_lote_v1('00000000-0000-4000-8000-000000000316','Lead Plano','987654323',1,true,NULL,NULL,NULL,NULL,NULL,1);
SELECT sgi_captacion_privada.registrar_lote_v1('00000000-0000-4000-8000-000000000316','Lead Plano','987654323',1,true,NULL,NULL,NULL,NULL,NULL,1);
RESET ROLE;
SET ROLE sigi_app_user;
SELECT sgi_captacion_privada.plano_publico_v1(1);
SELECT sgi_captacion_privada.registrar_lote_v1('00000000-0000-4000-8000-000000000317','Lead Plano','987654323',1,true,NULL,NULL,NULL,NULL,NULL,1);
RESET ROLE;
DO $$
DECLARE j jsonb; p bigint;
BEGIN
 j:=sgi_captacion_privada.plano_publico_v1(1);
 IF jsonb_array_length(j->'lotes')<>2 OR jsonb_array_length(j->'planos'->0->'figuras')<>1 OR j::text LIKE '%datoPrivado%' THEN RAISE EXCEPTION 'Plano público incorrecto'; END IF;
 IF sgi_captacion_privada.plano_publico_v1(2) IS NOT NULL OR sgi_captacion_privada.plano_publico_v1(-1) IS NOT NULL THEN RAISE EXCEPTION 'Proyecto oculto expuesto'; END IF;
 j:=sgi_captacion_privada.plano_publico_v1(3);
 IF jsonb_array_length(j->'lotes')<>1 OR jsonb_array_length(j->'planos')<>0 THEN RAISE EXCEPTION 'Inventario sin plano incorrecto'; END IF;
 SELECT id_prospecto INTO STRICT p FROM public.crm_captaciones WHERE id_solicitud='00000000-0000-4000-8000-000000000316';
 IF (SELECT id_prospecto FROM public.crm_captaciones WHERE id_solicitud='00000000-0000-4000-8000-000000000317')<>p OR (SELECT count(*) FROM public.crm_prospectos_intereses WHERE id_prospecto=p AND id_lote_interes=1)<>1 THEN RAISE EXCEPTION 'Duplicó lead o interés'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.sp_listar_prospectos() WHERE id_prospecto=p AND interes='Proyecto visible · Lote A1') THEN RAISE EXCEPTION 'Lote no visible en CRM'; END IF;
 IF has_function_privilege('anon','sgi_captacion_privada.plano_publico_v1(bigint)','EXECUTE') OR has_function_privilege('authenticated','sgi_captacion_privada.registrar_lote_v1(uuid,text,text,bigint,boolean,text,text,text,text,text,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Permisos excesivos'; END IF;
 BEGIN PERFORM sgi_captacion_privada.registrar_lote_v1(gen_random_uuid(),'Lead Plano','987654323',3,true,NULL,NULL,NULL,NULL,NULL,1);RAISE EXCEPTION 'Aceptó lote ajeno';EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'LEAD_LOTE_NO_DISPONIBLE|%' THEN RAISE; END IF;END;
 UPDATE public.inm_lotes SET id_estado_lote=2 WHERE id_lote=1;
 j:=sgi_captacion_privada.plano_publico_v1(1);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'lotes') l WHERE l->>'codigo'='A1' AND l->>'estado'='VENDIDO') THEN RAISE EXCEPTION 'Estado desactualizado'; END IF;
 BEGIN PERFORM sgi_captacion_privada.registrar_lote_v1(gen_random_uuid(),'Lead Plano','987654323',1,true,NULL,NULL,NULL,NULL,NULL,1);RAISE EXCEPTION 'Aceptó lote vendido';EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'LEAD_LOTE_NO_DISPONIBLE|%' THEN RAISE; END IF;END;
 -- El reintento de una solicitud ya confirmada conserva idempotencia.
 PERFORM sgi_captacion_privada.registrar_lote_v1('00000000-0000-4000-8000-000000000316','Lead Plano','987654323',1,true,NULL,NULL,NULL,NULL,NULL,1);
END $$;
