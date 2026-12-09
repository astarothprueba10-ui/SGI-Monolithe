\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE p bigint; futuro bigint; devolucion bigint; r jsonb; x jsonb; e jsonb; h text; l bigint; op bigint; mov bigint; hoy date:=(now() AT TIME ZONE 'America/Lima')::date; periodo date:='2025-01-01'; motivo text:='Sustento sintético de prueba de retenciones y contrato aplicable';
BEGIN
 IF current_database()<>'monolithe_asesores_ci' THEN RAISE EXCEPTION 'Solo base desechable'; END IF;
 futuro:=(public.sp_crm_politica_retencion_borrador_crear_v1(1,hoy+10,10,motivo)->>'id')::bigint;
 BEGIN PERFORM public.sp_crm_politica_retencion_aprobar_v1(3,futuro,motivo); RAISE EXCEPTION 'Finanzas aprobó'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DENEGADO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_crm_politica_retencion_aprobar_v1(1,futuro,motivo);
 BEGIN PERFORM public.sp_crm_politica_retencion_aprobar_v1(1,futuro,motivo); RAISE EXCEPTION 'Duplicada'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'VERSION_DESACTUALIZADA|%' THEN RAISE; END IF; END;
 INSERT INTO public.ven_contratos VALUES(10,100,hoy-5);
 IF sgi_asesores_privado.politica_retencion_contrato_v1(100) IS NOT NULL THEN RAISE EXCEPTION 'Política futura aplicada retroactivamente'; END IF;
 -- Simular una versión cuya vigencia ya empezó (solo datos sintéticos).
 INSERT INTO sgi_asesores_privado.politicas_retencion_borrador(desde,tasa,sustento,actor,creado_en) VALUES(hoy-3,10,motivo,1,(hoy-10)::timestamp AT TIME ZONE 'America/Lima') RETURNING id INTO p;
 INSERT INTO sgi_asesores_privado.politicas_retencion_aprobadas(id_politica,desde,actor,sustento,aprobado_en) VALUES(p,hoy-3,1,motivo,(hoy-9)::timestamp AT TIME ZONE 'America/Lima');
 IF sgi_asesores_privado.politica_retencion_contrato_v1(100) IS NOT NULL THEN RAISE EXCEPTION 'Contrato anterior afectado'; END IF;
 UPDATE public.ven_contratos SET fecha_firma=hoy-2 WHERE id_contrato=10;
 IF (sgi_asesores_privado.politica_retencion_contrato_v1(100)->>'idPolitica')::bigint IS DISTINCT FROM p THEN RAISE EXCEPTION 'No eligió política de fecha de firma'; END IF;
 -- Desembolso consolidado real con las funciones existentes.
 x:=sgi_asesores_privado.preliquidar(10,periodo); h:=x->>'huella';
 x:=public.sp_asesores_liquidacion_revisar_v1(2,10,periodo,h,motivo);l:=(x->>'id')::bigint;
 PERFORM public.sp_asesores_liquidacion_decidir_v1(1,l,'APROBAR',h,motivo);
 PERFORM public.sp_asesores_fin_cuenta_v1(1,1,true,motivo);
 e:=public.sp_asesores_fin_evidencia_v1(3,'LIQUIDACION',l,'retencion-cierre.pdf','application/pdf',encode(convert_to('%PDF-1.4 synthetic close','UTF8'),'base64'));
 x:=public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,1,hoy,'CI-CIERRE',1356.67,(e->>'id')::uuid,e->>'huella',motivo);
 op:=(x->>'id')::bigint;mov:=(x->>'idMovimiento')::bigint;
 PERFORM public.sp_asesores_fin_decidir_v1(1,op,'CONFIRMAR',motivo);
 INSERT INTO public.crm_solicitudes_anulacion(id_solicitud,tipo_operacion,id_venta,estado,id_usuario_solicitante,motivo) VALUES(21,'VENTA',100,'PENDIENTE_FINANZAS',2,motivo);
 r:=public.sp_crm_retencion_expediente_v2(3,21,1,NULL);
 IF (r->>'habilitada')::boolean IS DISTINCT FROM true OR (r->>'retencionTotal')::numeric IS DISTINCT FROM 1600 THEN RAISE EXCEPTION 'Cálculo aplicable incorrecto: %',r; END IF;
 r:=public.sp_crm_retencion_expediente_v2(3,21,1,futuro);
 IF (r->>'habilitada')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'Simulación habilitó cobro'; END IF;
 BEGIN UPDATE public.crm_solicitudes_anulacion SET estado='EJECUTADA',id_usuario_ejecucion=1 WHERE id_solicitud=21; RAISE EXCEPTION 'Cierre sin desglose'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'REVISION_DESACTUALIZADA|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_crm_enviar_evaluacion_financiera_anulacion_v1(3,21,1,'CONFORME',8400,1600,motivo); RAISE EXCEPTION 'Propuesta manual sin desglose admitida'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'REVISION_OBLIGATORIA|%' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.sp_crm_enviar_retencion_desglosada_v1(3,21,1,false,motivo);
  IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.anulaciones_retenciones_desglose WHERE id_solicitud=21 AND (calculo->>'devolucionPropuesta')::numeric=10000 AND (calculo->>'retencionTotal')::numeric=0 AND (calculo->>'aplicaRetencion')::boolean IS FALSE) THEN RAISE EXCEPTION 'Excepción contractual incorrecta'; END IF;
  RAISE EXCEPTION USING ERRCODE='P9901',MESSAGE='Restaurar escenario';
 EXCEPTION WHEN SQLSTATE 'P9901' THEN NULL; END;
 PERFORM public.sp_crm_enviar_retencion_desglosada_v1(3,21,1,true,motivo);
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.anulaciones_retenciones_desglose WHERE id_solicitud=21 AND version_propuesta=2 AND (calculo->>'retencionTotal')::numeric=1600) THEN RAISE EXCEPTION 'Desglose no persistió'; END IF;
 r:=public.sp_crm_retencion_expediente_v2(4,21,3,NULL);
 IF (r->'desgloseGuardado'->>'retencionTotal')::numeric IS DISTINCT FROM 1600 THEN RAISE EXCEPTION 'Legal no puede revisar desglose'; END IF;
 BEGIN UPDATE public.crm_solicitudes_anulacion SET estado='EJECUTADA',id_usuario_ejecucion=1 WHERE id_solicitud=21; RAISE EXCEPTION 'Cierre sin Legal'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'REVISION_LEGAL_OBLIGATORIA|%' THEN RAISE; END IF; END;
 INSERT INTO public.crm_anulaciones_revisiones(id_solicitud,tipo_revision,resultado,referencia_evidencia,version_solicitud,id_usuario_revisor) VALUES(21,'LEGAL','CONFORME','42',3,4);
 UPDATE sgi_asesores_privado.retenciones_ci_cobros SET importe=10001;
 BEGIN UPDATE public.crm_solicitudes_anulacion SET estado='EJECUTADA',id_usuario_ejecucion=1 WHERE id_solicitud=21; RAISE EXCEPTION 'Cierre con cobros cambiados'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'REVISION_DESACTUALIZADA|%' THEN RAISE; END IF; END;
 UPDATE sgi_asesores_privado.retenciones_ci_cobros SET importe=10000;
 UPDATE public.ven_ventas SET id_estado_venta=2 WHERE id_venta=100;
 UPDATE public.crm_solicitudes_anulacion SET estado='EJECUTADA',id_usuario_ejecucion=1 WHERE id_solicitud=21;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.recuperaciones) OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.anulaciones_eventos WHERE id_solicitud=21 AND evento='COMISION_CONSERVADA') OR (SELECT id_estado_comision FROM public.com_comisiones WHERE id_comision=1000)<>3 OR (SELECT count(*) FROM public.fin_movimientos)<>1 OR (SELECT monto FROM public.fin_movimientos WHERE id_movimiento=mov)<>1356.67 THEN RAISE EXCEPTION 'Comisión o egreso original no conservado'; END IF;
 IF public.sp_finanzas_retenciones_anulaciones_v1(3,hoy,hoy)->'items'<>'[]'::jsonb OR public.sp_portal_cliente_retenciones_cerradas_v1(4)->'items'<>'[]'::jsonb THEN RAISE EXCEPTION 'Se publicó sin cierre acreditado'; END IF;
 -- Simula el registro de devolución ya acreditada por el flujo comercial existente.
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,codigo,monto,fecha_movimiento,numero_operacion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion) VALUES(4,1,2,'DEV-ANU-21',8400,now(),'CI-DEV-21',3,1,now()) RETURNING id_movimiento INTO devolucion;
 INSERT INTO public.crm_anulaciones_regularizacion(id_solicitud,fecha_cierre,id_movimiento) VALUES(21,now(),devolucion);
 r:=public.sp_finanzas_retenciones_anulaciones_v1(3,hoy,hoy);
 IF (r->'items'->0->>'retencionTotal')::numeric IS DISTINCT FROM 1600 OR (r->'items'->0->>'devolucion')::numeric IS DISTINCT FROM 8400 THEN RAISE EXCEPTION 'Indicadores incorrectos: %',r; END IF;
 r:=public.sp_portal_cliente_retenciones_cerradas_v1(4);
 IF (r->'items'->0->>'comisionRetenida')::numeric IS DISTINCT FROM 600 OR (r->'items'->0->>'administrativosRetenidos')::numeric IS DISTINCT FROM 1000 OR (r->'items'->0->>'devolucion')::numeric IS DISTINCT FROM 8400 OR r->'items'->0 ? 'comisiones' THEN RAISE EXCEPTION 'Desglose cliente incorrecto: %',r; END IF;
 IF public.sp_portal_cliente_retenciones_cerradas_v1(2)->'items'<>'[]'::jsonb OR public.sp_finanzas_retenciones_anulaciones_v1(3,hoy-1,hoy-1)->'items'<>'[]'::jsonb THEN RAISE EXCEPTION 'Fuga de alcance o periodo'; END IF;
 BEGIN PERFORM public.sp_finanzas_retenciones_anulaciones_v1(2,hoy,hoy); RAISE EXCEPTION 'Usuario ajeno accedió a Finanzas'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'DENEGADO|%' THEN RAISE; END IF; END;
 IF (SELECT count(*) FROM public.fin_movimientos)<>2 THEN RAISE EXCEPTION 'Consulta duplicó movimientos'; END IF;
 RAISE NOTICE 'OK: política futura, desglose, control legal, cierre obsoleto, comisión conservada, reporte por moneda y portal privado.';
END $test$;
ROLLBACK;
