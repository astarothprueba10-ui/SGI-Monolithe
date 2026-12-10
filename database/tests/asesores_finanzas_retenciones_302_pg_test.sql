\set ON_ERROR_STOP on
BEGIN;
ALTER TABLE public.crm_solicitudes_anulacion ADD COLUMN id_reserva bigint,ADD COLUMN version integer DEFAULT 1,ADD COLUMN categoria_motivo text DEFAULT 'DESISTIMIENTO_CLIENTE';
CREATE FUNCTION public.fn_usuario_tiene_permiso_seguridad(bigint,varchar) RETURNS boolean LANGUAGE sql AS $$ SELECT ($1=1 AND $2 IN ('annulments.view','annulments.approve')) OR ($1=3 AND $2 IN ('annulments.view','annulments.review_finance')) $$;
CREATE FUNCTION public.fn_crm_puede_consultar_operacion_anulacion_v1(bigint,varchar,bigint) RETURNS boolean LANGUAGE sql AS $$ SELECT $1 IN (1,3) AND $3=100 $$;
CREATE FUNCTION public.fn_crm_resumen_financiero_anulacion_v1(varchar,bigint) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object('importeConfirmado',10000,'importeConciliado',10000,'importeEnRevision',0,'declaracionesPendientes',0,'desglosesPendientes',0,'moneda','PEN') $$;
DO $test$
DECLARE p bigint; r jsonb; x jsonb; e jsonb; h text; l bigint; op bigint; mov bigint; hoy date:=(now() AT TIME ZONE 'America/Lima')::date; periodo date:='2025-01-01'; motivo text:='Sustento sintético de prueba de retenciones';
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
 -- Cancelar la solicitud de prueba para completar el desembolso real, luego abrir nuevo expediente.
 UPDATE public.crm_solicitudes_anulacion SET estado='CANCELADA',id_usuario_decision=1 WHERE id_solicitud=11;
 x:=sgi_asesores_privado.preliquidar(10,periodo); h:=x->>'huella';
 x:=public.sp_asesores_liquidacion_revisar_v1(2,10,periodo,h,motivo);l:=(x->>'id')::bigint;
 PERFORM public.sp_asesores_liquidacion_decidir_v1(1,l,'APROBAR',h,motivo);
 PERFORM public.sp_asesores_fin_cuenta_v1(1,1,true,motivo);
 e:=public.sp_asesores_fin_evidencia_v1(3,'LIQUIDACION',l,'retencion-prueba.pdf','application/pdf',encode(convert_to('%PDF-1.4 synthetic retention','UTF8'),'base64'));
 x:=public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,1,hoy,'CI-RETENCION',1356.67,(e->>'id')::uuid,e->>'huella',motivo);
 op:=(x->>'id')::bigint;mov:=(x->>'idMovimiento')::bigint;
 PERFORM public.sp_asesores_fin_decidir_v1(1,op,'CONFIRMAR',motivo);
 INSERT INTO public.crm_solicitudes_anulacion(id_solicitud,tipo_operacion,id_venta,estado,id_usuario_solicitante,motivo) VALUES(12,'VENTA',100,'SOLICITADA',2,'Prueba tras desembolso confirmado');
 r:=public.sp_crm_previsualizar_retencion_v1(3,12,1,p);
 IF (r->>'comisionPagada')::numeric IS DISTINCT FROM 600 OR (r->>'retencionTotal')::numeric IS DISTINCT FROM 1600 OR (r->>'devolucionPropuesta')::numeric IS DISTINCT FROM 8400 THEN RAISE EXCEPTION 'No se recuperó comisión consolidada: %',r; END IF;
 IF (SELECT count(*) FROM public.fin_movimientos)<>1 OR (SELECT monto FROM public.fin_movimientos WHERE id_movimiento=mov)<>1356.67 OR (SELECT id_estado_comision FROM public.com_comisiones WHERE id_comision=1000)<>3 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.recuperaciones) THEN RAISE EXCEPTION 'Vista previa alteró pago original'; END IF;
 UPDATE public.crm_solicitudes_anulacion SET categoria_motivo='ERROR_COMERCIAL' WHERE id_solicitud=12;
 IF public.sp_crm_previsualizar_retencion_v1(3,12,1,p)->>'estado' IS DISTINCT FROM 'NO_APLICA' THEN RAISE EXCEPTION 'Causal ajena admitida'; END IF;
 IF has_table_privilege('authenticated','sgi_asesores_privado.politicas_retencion_borrador','SELECT') THEN RAISE EXCEPTION 'Tabla expuesta'; END IF;
 RAISE NOTICE 'OK: borradores, alcance, cálculo de expediente y ausencia de movimientos.';
END $test$;
ROLLBACK;
