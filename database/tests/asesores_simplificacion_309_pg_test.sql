\set ON_ERROR_STOP on
-- Synthetic schema extensions only; never run outside the disposable CI database.
DO $$ BEGIN IF current_database()<>'monolithe_asesores_ci' THEN RAISE EXCEPTION 'Solo base desechable'; END IF; END $$;
ALTER TABLE public.seg_usuarios ADD COLUMN id_persona bigint;
UPDATE public.seg_usuarios SET id_persona=10 WHERE id_usuario=1;
CREATE FUNCTION public.sp_listar_asesores() RETURNS TABLE(id_asesor bigint) LANGUAGE sql STABLE AS $$ SELECT a.id_asesor FROM public.com_asesores a $$;
CREATE FUNCTION public.sp_asesores_comisiones_listar_v3(bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '[]'::jsonb $$;
CREATE TABLE sgi_asesores_privado.motor(unico boolean PRIMARY KEY,habilitado boolean NOT NULL,corte timestamptz,actualizado_por bigint,actualizado_en timestamptz,motivo text);
INSERT INTO sgi_asesores_privado.motor VALUES(true,false,NULL,NULL,now(),NULL);
CREATE TABLE sgi_asesores_privado.motor_eventos(habilitado boolean,corte timestamptz,actor bigint,motivo text);
CREATE TABLE sgi_asesores_privado.politicas(desde date);
INSERT INTO sgi_asesores_privado.politicas VALUES('2025-01-01');
CREATE OR REPLACE FUNCTION public.fn_usuario_tiene_permiso_seguridad(bigint,varchar) RETURNS boolean LANGUAGE sql AS $$ SELECT ($1=1 AND $2 IN ('annulments.view','annulments.approve','finance.view','advisors.labor_configure','advisors.view')) OR ($1=2 AND $2 IN ('advisors.labor_configure','advisors.view')) OR ($1=3 AND $2 IN ('annulments.view','annulments.review_finance','finance.view','advisors.view')) OR ($1=4 AND $2 IN ('annulments.view','annulments.review_legal')) $$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.exigir(p_actor bigint,p_permiso varchar,p_asesor bigint DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 IF NOT ((p_actor=1 AND p_permiso IN ('advisors.view','advisors.commercial_configure','advisors.labor_configure','finance.edit','finance.view','finance.create')) OR (p_actor=2 AND p_permiso IN ('advisors.view','advisors.labor_configure')) OR (p_actor=3 AND p_permiso IN ('advisors.view','finance.create','finance.edit','finance.view'))) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Fixture: permiso denegado'; END IF;
END $$;
\ir ../migrations/309_asesores_simplificacion_retenciones_descuentos_v1.sql
BEGIN;
DO $test$
DECLARE r jsonb; v jsonb; a bigint; monto numeric; antes numeric; despues numeric; l bigint; corte timestamptz; n integer; h date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 INSERT INTO public.seg_mfa_comercial VALUES('ASESOR_RETENCION_CONFIGURAR');
 r:=public.sp_crm_politica_retencion_configurar_v1(1,h+1,5,'Gastos administrativos');
 IF r->>'estado'<>'APROBADA' THEN RAISE EXCEPTION 'No aprobada en una operación'; END IF;
 v:=public.sp_crm_politicas_retencion_borrador_listar_v1(1)->'versiones'->0;
 IF v->>'actorNombre' IS DISTINCT FROM 'Asesor Uno Prueba' OR v->>'aprobadorNombre' IS DISTINCT FROM 'Asesor Uno Prueba' THEN RAISE EXCEPTION 'Nombre no resuelto: %',v; END IF;
 SELECT count(*) INTO n FROM sgi_asesores_privado.politicas_retencion_borrador;
 BEGIN PERFORM public.sp_crm_politica_retencion_configurar_v1(1,h+1,6,'Gastos administrativos');RAISE EXCEPTION 'Duplicado admitido';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'VERSION_DESACTUALIZADA|%' THEN RAISE; END IF;END;
 IF (SELECT count(*) FROM sgi_asesores_privado.politicas_retencion_borrador)<>n THEN RAISE EXCEPTION 'Borrador huérfano'; END IF;
 BEGIN PERFORM public.sp_crm_politica_retencion_configurar_v1(3,h+2,6,'Gastos administrativos');RAISE EXCEPTION 'Finanzas autorizó tasa';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DENEGADO|%' THEN RAISE; END IF;END;
 IF has_function_privilege('authenticated','public.sp_crm_politica_retencion_configurar_v1(bigint,date,numeric,text)','EXECUTE') THEN RAISE EXCEPTION 'RPC expuesta'; END IF;
 r:=public.sp_asesores_resumen_v1(1);
 SELECT (x->>'monto')::numeric INTO antes FROM jsonb_array_elements(r->'descuentosPendientes') x WHERE x->>'moneda'='PEN';
 SELECT id_asistencia,descuento_propuesto INTO a,monto FROM sgi_asesores_privado.asistencias WHERE estado='INJUSTIFICADA' AND descuento_propuesto>0 AND id_moneda=1 ORDER BY id_asistencia LIMIT 1;
 IF antes IS NULL OR monto IS NULL THEN RAISE EXCEPTION 'No se contabilizan faltas'; END IF;
 INSERT INTO sgi_asesores_privado.liquidaciones(id_asesor,periodo,hasta,estado,id_moneda) VALUES(10,'2025-01-01','2025-01-15','PAGADA',1) RETURNING id_liquidacion INTO l;
 INSERT INTO sgi_asesores_privado.liquidacion_conceptos(id_liquidacion,tipo,origen,importe,activo) VALUES(l,'DESCUENTO',a,-monto,true);
 SELECT coalesce(sum((x->>'monto')::numeric),0) INTO despues FROM jsonb_array_elements(public.sp_asesores_resumen_v1(1)->'descuentosPendientes') x WHERE x->>'moneda'='PEN';
 IF despues IS DISTINCT FROM antes-monto THEN RAISE EXCEPTION 'Descuento ya aplicado contado otra vez'; END IF;
 IF public.sp_asesores_resumen_v1(3)->'descuentosPendientes' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'Datos laborales sin permiso'; END IF;
 r:=public.sp_asesores_motor_configurar_v1(1,true,'Activación permanente');
 corte:=(r->>'corte')::timestamptz;
 IF NOT (r->>'habilitado')::boolean OR corte IS NULL THEN RAISE EXCEPTION 'Motor no activado'; END IF;
 IF (public.sp_asesores_motor_configurar_v1(1,true,'Activación permanente')->>'corte')::timestamptz IS DISTINCT FROM corte THEN RAISE EXCEPTION 'Corte histórico modificado'; END IF;
 BEGIN PERFORM public.sp_asesores_motor_configurar_v1(1,false,'Desactivar motor');RAISE EXCEPTION 'Motor desactivado';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF;END;
 BEGIN PERFORM public.sp_asesores_regularizar_v1(1,100,'Ensayo histórico cerrado',true,repeat('a',64));RAISE EXCEPTION 'Regularización admitida';EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF;END;
 IF public.sp_asesores_revision_motor_v1(1) ? 'ventas' THEN RAISE EXCEPTION 'Bandeja histórica no retirada'; END IF;
 RAISE NOTICE 'OK: retención atómica, nombres, permisos, descuentos pendientes y motor permanente.';
END $test$;
ROLLBACK;
