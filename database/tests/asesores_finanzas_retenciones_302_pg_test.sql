\set ON_ERROR_STOP on
BEGIN;
ALTER TABLE public.crm_solicitudes_anulacion ADD COLUMN id_reserva bigint,ADD COLUMN version integer DEFAULT 1,ADD COLUMN categoria_motivo text DEFAULT 'DESISTIMIENTO_CLIENTE';
CREATE FUNCTION public.fn_usuario_tiene_permiso_seguridad(bigint,varchar) RETURNS boolean LANGUAGE sql AS $$ SELECT ($1=1 AND $2 IN ('annulments.view','annulments.approve')) OR ($1=3 AND $2 IN ('annulments.view','annulments.review_finance')) $$;
CREATE FUNCTION public.fn_crm_puede_consultar_operacion_anulacion_v1(bigint,varchar,bigint) RETURNS boolean LANGUAGE sql AS $$ SELECT $1 IN (1,3) AND $3=100 $$;
CREATE FUNCTION public.fn_crm_resumen_financiero_anulacion_v1(varchar,bigint) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('importeConfirmado',10000,'importeConciliado',10000,'importeEnRevision',0,'declaracionesPendientes',0,'desglosesPendientes',0,'moneda','PEN') $$;
DO $test$
DECLARE p bigint; r jsonb; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 IF current_database()<>'monolithe_asesores_ci' THEN RAISE EXCEPTION 'Solo base desechable'; END IF;
 IF public.sp_crm_politicas_retencion_borrador_listar_v1(1)->'versiones'<>'[]'::jsonb THEN RAISE EXCEPTION 'Tasa inicial no vacía'; END IF;
 BEGIN PERFORM public.sp_crm_politica_retencion_borrador_crear_v1(3,hoy,10,'Sustento de ensayo superior a cuarenta caracteres'); RAISE EXCEPTION 'Finanzas pudo configurar'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DENEGADO|%' THEN RAISE; END IF; END;
 p:=(public.sp_crm_politica_retencion_borrador_crear_v1(1,hoy,10,'Sustento de ensayo superior a cuarenta caracteres')->>'id')::bigint;
 INSERT INTO public.crm_solicitudes_anulacion(id_solicitud,tipo_operacion,id_venta,estado,id_usuario_solicitante,motivo) VALUES(11,'VENTA',100,'SOLICITADA',2,'Prueba de desistimiento');
 r:=public.sp_crm_previsualizar_retencion_v1(3,11,1,NULL);
 IF r->>'estado' IS DISTINCT FROM 'TASA_PENDIENTE' THEN RAISE EXCEPTION 'Sin tasa se calculó: %',r; END IF;
 r:=public.sp_crm_previsualizar_retencion_v1(3,11,1,p);
 IF r->>'estado' IS DISTINCT FROM 'CALCULADA' OR (r->>'retencionTotal')::numeric IS DISTINCT FROM 1000 OR (r->>'devolucionPropuesta')::numeric IS DISTINCT FROM 9000 OR (r->>'habilitada')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'Previsualización incorrecta: %',r; END IF;
 BEGIN PERFORM public.sp_crm_previsualizar_retencion_v1(3,11,2,p); RAISE EXCEPTION 'Versión desactualizada admitida'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'VERSION_DESACTUALIZADA|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_crm_previsualizar_retencion_v1(2,11,1,p); RAISE EXCEPTION 'Sin permiso admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DENEGADO|%' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.fin_movimientos) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.recuperaciones) THEN RAISE EXCEPTION 'Vista previa generó cambios financieros'; END IF;
 IF has_table_privilege('authenticated','sgi_asesores_privado.politicas_retencion_borrador','SELECT') THEN RAISE EXCEPTION 'Tabla expuesta'; END IF;
 RAISE NOTICE 'OK: borradores, alcance, cálculo de expediente y ausencia de movimientos.';
END $test$;
ROLLBACK;
