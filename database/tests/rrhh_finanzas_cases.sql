DO $$
DECLARE periodo date:=(date_trunc('month',rrhh_contratos_privado.hoy())-interval '1 month')::date; w bigint; l bigint; o bigint; d jsonb; ev jsonb; h text; monto numeric; dia date:=rrhh_contratos_privado.hoy(); v bigint;
BEGIN
 SELECT id_trabajador INTO STRICT w FROM public.rrhh_trabajadores WHERE codigo='QA-LIQ';
 d:=public.sp_rrhh_preliquidar_v1(1,w,periodo); h:=d->>'huella'; monto:=(d->>'total')::numeric;
 d:=public.sp_rrhh_liquidacion_revisar_v1(1,w,periodo,h,'Revisión interna para prueba financiera'); l:=(d->>'id')::bigint;
 BEGIN PERFORM public.sp_rrhh_liquidacion_decidir_v1(1,l,'APROBAR',h,'No puede aprobar su revisión'); RAISE EXCEPTION 'FAIL: autoaprobación'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' AND SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 PERFORM public.sp_rrhh_liquidacion_decidir_v1(11,l,'APROBAR',h,'Gerencia aprueba liquidación sintética');
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.sp_rrhh_liquidaciones_listar_v1(1,periodo)->'liquidaciones') q WHERE (q->>'id_liquidacion')::bigint=l AND coalesce(q->>'aprobadoNombre','')<>'' AND EXISTS(SELECT 1 FROM jsonb_array_elements(q->'eventos') e WHERE e->>'evento'='APROBADA' AND coalesce(e->>'responsable','')<>'')) THEN RAISE EXCEPTION 'FAIL: trazabilidad de aprobación'; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.sp_asesores_fin_listar_v1(12)->'liquidaciones') q WHERE (q->>'id')::bigint=l AND (q->>'idTrabajador')::bigint=w AND q->>'tipoBeneficiario'='TRABAJADOR') THEN RAISE EXCEPTION 'FAIL: beneficiario no visible'; END IF;
 ev:=public.sp_asesores_fin_evidencia_v1(12,'LIQUIDACION',l,'qa.pdf','application/pdf',encode(convert_to('%PDF-1.7 prueba remuneración','UTF8'),'base64'));
 BEGIN PERFORM public.sp_asesores_fin_registrar_v1(12,'LIQUIDACION',l,1,dia,'QA-RRHH-333',monto+1,(ev->>'id')::uuid,ev->>'huella','Importe incorrecto en prueba'); RAISE EXCEPTION 'FAIL: importe alterado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 d:=public.sp_asesores_fin_registrar_v1(12,'LIQUIDACION',l,1,dia,'QA-RRHH-333',monto,(ev->>'id')::uuid,ev->>'huella','Registro de transferencia sintética'); o:=(d->>'id')::bigint; v:=(d->>'idMovimiento')::bigint;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE id=o AND id_trabajador=w AND id_asesor IS NULL AND estado='PENDIENTE') THEN RAISE EXCEPTION 'FAIL: operación sin beneficiario'; END IF;
 BEGIN PERFORM public.sp_asesores_fin_registrar_v1(12,'LIQUIDACION',l,1,dia,'QA-RRHH-333-B',monto,(ev->>'id')::uuid,ev->>'huella','Intento de egreso duplicado'); RAISE EXCEPTION 'FAIL: egreso duplicado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_liquidacion_decidir_v1(11,l,'ANULAR',h,'Anular con registro pendiente'); RAISE EXCEPTION 'FAIL: anuló pendiente'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_fin_decidir_v1(12,o,'CONFIRMAR','Auto confirmación no permitida'); RAISE EXCEPTION 'FAIL: auto confirmación'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_fin_decidir_v1(13,o,'RECHAZAR','Registro no acreditado sintético');
 IF (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=l)<>'APROBADA' OR (SELECT id_estado_movimiento_financiero FROM public.fin_movimientos WHERE id_movimiento=v)<>3 THEN RAISE EXCEPTION 'FAIL: rechazo alteró obligación'; END IF;
 ev:=public.sp_asesores_fin_evidencia_v1(12,'LIQUIDACION',l,'qa2.pdf','application/pdf',encode(convert_to('%PDF-1.7 prueba remuneración segunda','UTF8'),'base64'));
 d:=public.sp_asesores_fin_registrar_v1(12,'LIQUIDACION',l,1,dia,'QA-RRHH-333-C',monto,(ev->>'id')::uuid,ev->>'huella','Registro acreditado de prueba'); o:=(d->>'id')::bigint; v:=(d->>'idMovimiento')::bigint;
 PERFORM public.sp_asesores_fin_decidir_v1(13,o,'CONFIRMAR','Segundo responsable verifica transferencia');
 IF (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=l)<>'PAGADA' OR (SELECT id_estado_movimiento_financiero FROM public.fin_movimientos WHERE id_movimiento=v)<>2 THEN RAISE EXCEPTION 'FAIL: cierre financiero'; END IF;
 BEGIN UPDATE rrhh_contratos_privado.contratos SET fecha_terminacion=periodo+1 WHERE id_trabajador=w; RAISE EXCEPTION 'FAIL: contrato de periodo pagado editable'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_liquidacion_decidir_v1(11,l,'ANULAR',h,'Anular liquidación ya pagada'); RAISE EXCEPTION 'FAIL: anuló pago confirmado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 IF (SELECT count(*) FROM sgi_asesores_privado.fin_operaciones WHERE origen=l AND tipo='LIQUIDACION' AND estado='CONFIRMADO')<>1 THEN RAISE EXCEPTION 'FAIL: pago confirmado duplicado'; END IF;
 RAISE NOTICE 'RRHH 333: aprobación, beneficiario, evidencia, rechazo, reintento, pago y protección de cierre aprobados';
END $$;
