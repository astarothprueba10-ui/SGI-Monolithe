\set ON_ERROR_STOP on
BEGIN;
DO $test$
DECLARE p date:='2025-01-01'; hoy date:=(now() AT TIME ZONE 'America/Lima')::date; x jsonb; e jsonb; l bigint; z bigint; op bigint; mov bigint; rec bigint; cobro bigint; h text; motivo text:='Sustento sintético de prueba aislada';
BEGIN
 IF current_database()<>'monolithe_asesores_ci' THEN RAISE EXCEPTION 'Solo base desechable'; END IF;
 x:=sgi_asesores_privado.preliquidar(10,p);
 IF NOT (x->>'listo')::boolean OR (x->>'total')::numeric<>1356.67 THEN RAISE EXCEPTION 'Preliquidación incorrecta %',x; END IF;
 h:=x->>'huella'; x:=public.sp_asesores_liquidacion_revisar_v1(2,10,p,h,motivo);l:=(x->>'id')::bigint;
 BEGIN PERFORM public.sp_asesores_liquidacion_decidir_v1(2,l,'APROBAR',h,motivo); RAISE EXCEPTION 'RRHH aprobó'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_liquidacion_decidir_v1(1,l,'APROBAR',h,motivo);
 -- Zero net closes without movement, permanently reserves the period.
 x:=sgi_asesores_privado.preliquidar(20,p);
 IF NOT (x->>'listo')::boolean OR (x->>'total')::numeric<>0 THEN RAISE EXCEPTION 'Neto cero incorrecto %',x; END IF;
 h:=x->>'huella';x:=public.sp_asesores_liquidacion_revisar_v1(2,20,p,h,motivo);z:=(x->>'id')::bigint;
 x:=public.sp_asesores_liquidacion_decidir_v1(1,z,'APROBAR',h,motivo);
 IF x->>'estado'<>'LIQUIDADA_SIN_PAGO' OR EXISTS(SELECT 1 FROM public.fin_movimientos) THEN RAISE EXCEPTION 'Cierre cero generó egreso o estado incorrecto'; END IF;
 BEGIN UPDATE sgi_asesores_privado.asistencias SET descuento_propuesto=0 WHERE id_asesor=20; RAISE EXCEPTION 'Asistencia cerrada modificada'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN INSERT INTO sgi_asesores_privado.condiciones_laborales(id_asesor,id_trabajador,desde,sueldo_mensual,id_moneda) VALUES(20,20,'2025-01-05',200,1); RAISE EXCEPTION 'Sueldo cerrado modificado'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_liquidacion_decidir_v1(1,z,'ANULAR',h,motivo); RAISE EXCEPTION 'Cierre cero anulable'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 -- No individual payment or state transition without consolidated financial proof.
 BEGIN UPDATE public.com_comisiones SET id_estado_comision=3,fecha_pago=now(),id_usuario_pago=1 WHERE id_comision=1000; RAISE EXCEPTION 'Comisión pagada sin movimiento'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_comision,codigo,monto) VALUES(3,1,1,1000,'DIRECTO',600); RAISE EXCEPTION 'Egreso individual admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_fin_evidencia_v1(3,'LIQUIDACION',l,'test.pdf','application/pdf',encode(convert_to('invalid pdf content','UTF8'),'base64')); RAISE EXCEPTION 'Formato falso admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 e:=public.sp_asesores_fin_evidencia_v1(3,'LIQUIDACION',l,'test.pdf','application/pdf',encode(convert_to('%PDF-1.4 synthetic first','UTF8'),'base64'));
 BEGIN PERFORM public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,1,hoy,'CI-PAGO',1356.67,(e->>'id')::uuid,e->>'huella',motivo); RAISE EXCEPTION 'Cuenta no autorizada admitida'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_fin_cuenta_v1(3,1,true,motivo); RAISE EXCEPTION 'Finanzas autorizó cuenta'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_fin_cuenta_v1(1,1,true,motivo);
 BEGIN PERFORM public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,2,hoy,'CI-PAGO',1356.67,(e->>'id')::uuid,e->>'huella',motivo); RAISE EXCEPTION 'Otra moneda admitida'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,1,hoy,'CI-PAGO',1356.68,(e->>'id')::uuid,e->>'huella',motivo); RAISE EXCEPTION 'Importe incorrecto admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 x:=public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,1,hoy,'CI-PAGO',1356.67,(e->>'id')::uuid,e->>'huella',motivo);op:=(x->>'id')::bigint;mov:=(x->>'idMovimiento')::bigint;
 IF (SELECT id_estado_movimiento_financiero FROM public.fin_movimientos WHERE id_movimiento=mov)<>1 OR (sgi_asesores_privado.desembolso_comision(1000)->>'pendientes')::int<>1 THEN RAISE EXCEPTION 'Registro pendiente inconsistente'; END IF;
 BEGIN PERFORM public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,1,hoy,'CI-PAGO-2',1356.67,(e->>'id')::uuid,e->>'huella',motivo); RAISE EXCEPTION 'Duplicado admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_fin_decidir_v1(3,op,'CONFIRMAR',motivo); RAISE EXCEPTION 'Mismo responsable confirmó'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 -- Rejection preserves history but releases the obligation for new proof.
 PERFORM public.sp_asesores_fin_decidir_v1(1,op,'RECHAZAR',motivo);
 IF (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=l)<>'APROBADA' OR (SELECT id_estado_movimiento_financiero FROM public.fin_movimientos WHERE id_movimiento=mov)<>3 THEN RAISE EXCEPTION 'Rechazo incorrecto'; END IF;
 e:=public.sp_asesores_fin_evidencia_v1(3,'LIQUIDACION',l,'test2.pdf','application/pdf',encode(convert_to('%PDF-1.4 synthetic second','UTF8'),'base64'));
 x:=public.sp_asesores_fin_registrar_v1(3,'LIQUIDACION',l,1,hoy,'CI-PAGO-2',1356.67,(e->>'id')::uuid,e->>'huella',motivo);op:=(x->>'id')::bigint;mov:=(x->>'idMovimiento')::bigint;
 -- Inject a late failure in the final transaction and verify rollback of preceding writes.
 BEGIN
  UPDATE sgi_asesores_privado.liquidaciones SET estado='OBSERVADA' WHERE id_liquidacion=l;
  PERFORM public.sp_asesores_fin_decidir_v1(1,op,'CONFIRMAR',motivo);
  RAISE EXCEPTION 'Liquidación observada admitida';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_fin_decidir_v1(1,op,'CONFIRMAR',motivo);
 IF (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=l)<>'PAGADA' OR (SELECT id_estado_comision FROM public.com_comisiones WHERE id_comision=1000)<>3 OR (sgi_asesores_privado.desembolso_comision(1000)->>'confirmado')::numeric<>600 OR (SELECT sum(monto) FROM public.fin_movimientos WHERE id_estado_movimiento_financiero=2)<>1356.67 THEN RAISE EXCEPTION 'Confirmación consolidada incorrecta'; END IF;
 IF public.sp_asesores_fin_evidencia_leer_v1(1,op)->>'nombre'<>'test2.pdf' THEN RAISE EXCEPTION 'Voucher incorrecto'; END IF;
 BEGIN PERFORM public.sp_asesores_fin_decidir_v1(1,op,'CONFIRMAR',motivo); RAISE EXCEPTION 'Confirmación repetida admitida'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN UPDATE public.fin_movimientos SET monto=monto+1 WHERE id_movimiento=mov; RAISE EXCEPTION 'Egreso confirmado modificado'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN UPDATE public.com_comisiones SET monto_comision_final=601 WHERE id_comision=1000; RAISE EXCEPTION 'Comisión pagada modificada'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN DELETE FROM public.com_comisiones WHERE id_comision=1000; RAISE EXCEPTION 'Comisión pagada borrada'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 -- Cancellation after payment: original commission/egress preserved, independent recovery.
 INSERT INTO public.crm_solicitudes_anulacion VALUES(1,'VENTA',100,'SOLICITADA',NULL,1,NULL,motivo);
 UPDATE public.ven_ventas SET id_estado_venta=2 WHERE id_venta=100;
 UPDATE public.crm_solicitudes_anulacion SET estado='EJECUTADA',id_usuario_decision=1,id_usuario_ejecucion=1 WHERE id_solicitud=1;
 SELECT id_recuperacion INTO STRICT rec FROM sgi_asesores_privado.recuperaciones WHERE id_comision=1000 AND estado='PENDIENTE_EVALUACION' AND monto_pagado=600;
 -- Exercise alternative decisions in nested transactions, restoring the same real pending case.
 BEGIN PERFORM public.sp_asesores_recuperacion_decidir_v1(2,rec,'TOTAL',600,motivo); RAISE EXCEPTION 'RRHH autorizó recuperación'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_recuperacion_decidir_v1(3,rec,'TOTAL',600,motivo); RAISE EXCEPTION 'Finanzas autorizó recuperación'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_recuperacion_decidir_v1(1,rec,'PARCIAL',600,motivo); RAISE EXCEPTION 'Parcial igual al total admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_recuperacion_decidir_v1(1,rec,'TOTAL',601,motivo); RAISE EXCEPTION 'Total superior al pago admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_recuperacion_decidir_v1(1,rec,'NO_RECUPERAR',1,motivo); RAISE EXCEPTION 'No recuperar con importe admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_recuperacion_decidir_v1(1,rec,'PARCIAL',100,'corto'); RAISE EXCEPTION 'Sustento insuficiente admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 BEGIN
  x:=public.sp_asesores_recuperacion_decidir_v1(1,rec,'NO_RECUPERAR',0,motivo);
  IF x->>'estado'<>'SIN_RECUPERACION' OR (x->>'montoAutorizado')::numeric<>0 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE tipo='RECUPERACION') THEN RAISE EXCEPTION 'No recuperar incorrecto'; END IF;
  RAISE EXCEPTION USING ERRCODE='P9901',MESSAGE='Restaurar escenario';
 EXCEPTION WHEN SQLSTATE 'P9901' THEN NULL; END;
 BEGIN
  x:=public.sp_asesores_recuperacion_decidir_v1(1,rec,'TOTAL',600,motivo);
  IF x->>'estado'<>'RECUPERACION_AUTORIZADA' OR (x->>'montoAutorizado')::numeric<>600 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE tipo='RECUPERACION') THEN RAISE EXCEPTION 'Total incorrecto o cobro automático'; END IF;
  RAISE EXCEPTION USING ERRCODE='P9901',MESSAGE='Restaurar escenario';
 EXCEPTION WHEN SQLSTATE 'P9901' THEN NULL; END;
 PERFORM public.sp_asesores_recuperacion_decidir_v1(1,rec,'PARCIAL',300,motivo);
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE tipo='RECUPERACION') THEN RAISE EXCEPTION 'Autorización generó cobro'; END IF;
 BEGIN PERFORM public.sp_asesores_recuperacion_decidir_v1(1,rec,'TOTAL',600,motivo); RAISE EXCEPTION 'Caso decidido se pudo editar'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 e:=public.sp_asesores_fin_evidencia_v1(3,'RECUPERACION',rec,'rec.pdf','application/pdf',encode(convert_to('%PDF-1.4 synthetic recovery','UTF8'),'base64'));
 BEGIN PERFORM public.sp_asesores_fin_registrar_v1(3,'RECUPERACION',rec,1,hoy,'CI-REC',300.01,(e->>'id')::uuid,e->>'huella',motivo); RAISE EXCEPTION 'Exceso recuperación admitido'; EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 x:=public.sp_asesores_fin_registrar_v1(3,'RECUPERACION',rec,1,hoy,'CI-REC',100,(e->>'id')::uuid,e->>'huella',motivo);cobro:=(x->>'id')::bigint;
 PERFORM public.sp_asesores_fin_decidir_v1(1,cobro,'CONFIRMAR',motivo);
 IF (SELECT sum(monto) FROM sgi_asesores_privado.fin_operaciones WHERE tipo='RECUPERACION' AND origen=rec AND estado='CONFIRMADO')<>100 THEN RAISE EXCEPTION 'Cobro parcial incorrecto'; END IF;
 e:=public.sp_asesores_fin_evidencia_v1(3,'RECUPERACION',rec,'rec2.pdf','application/pdf',encode(convert_to('%PDF-1.4 synthetic recovery second','UTF8'),'base64'));
 x:=public.sp_asesores_fin_registrar_v1(3,'RECUPERACION',rec,1,hoy,'CI-REC-2',200,(e->>'id')::uuid,e->>'huella',motivo);cobro:=(x->>'id')::bigint;
 PERFORM public.sp_asesores_fin_decidir_v1(1,cobro,'CONFIRMAR',motivo);
 IF (SELECT sum(monto) FROM sgi_asesores_privado.fin_operaciones WHERE tipo='RECUPERACION' AND origen=rec AND estado='CONFIRMADO')<>300 OR (SELECT monto FROM public.fin_movimientos WHERE id_movimiento=mov)<>1356.67 OR (SELECT id_estado_comision FROM public.com_comisiones WHERE id_comision=1000)<>3 THEN RAISE EXCEPTION 'Recuperación total del autorizado o egreso original incorrectos'; END IF;
 RAISE NOTICE 'OK: cálculo, cierre cero, controles, rechazo/reintento, desembolso consolidado, anulación y recuperaciones.';
END $test$;
ROLLBACK;
