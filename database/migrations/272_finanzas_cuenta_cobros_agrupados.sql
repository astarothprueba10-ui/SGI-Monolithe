-- 272: respetar cuenta original de cobros agrupados (registrada en el grupo).
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(p_actor bigint, p_voucher bigint, p_cuenta bigint, p_observaciones character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r record; cuenta_receptora record; a jsonb; decision jsonb; v_categoria bigint; v_estado int;
 v_mov bigint; v_monto_aplicado numeric; v_tipo varchar; v_cuota bigint; v_plan bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view y finance.edit.'; END IF;
 IF p_voucher IS NULL OR p_voucher<=0 OR p_cuenta IS NULL OR p_cuenta<=0
 OR length(coalesce(p_observaciones,''))>500 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta y comprobante obligatorios.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota carga USING(id_carga) WHERE carga.id_voucher=p_voucher) THEN RETURN sgi_finanzas_privado.sp_fin_decidir_cobro_cuotas_v2(p_actor,p_voucher,true,NULL,p_observaciones,p_cuenta); END IF;
 IF NOT EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago) WHERE v.id_voucher=p_voucher AND p.id_cuenta_declarada=p_cuenta) THEN RAISE EXCEPTION 'CUENTA_DECLARADA_DISTINTA|Falta cuenta declarada o no coincide.'; END IF;
 SELECT p.id_plan_pago INTO v_plan FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago)
 WHERE v.id_voucher=p_voucher AND v.activo AND p.id_reserva IS NULL;
 IF v_plan IS NULL THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Pago sin plan.'; END IF;
 -- Mismo orden de bloqueos que los procedimientos de revisión e imputación.
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=v_plan FOR UPDATE;
 SELECT cc.id_cuota INTO v_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=p_voucher;
 IF v_cuota IS NOT NULL THEN v_tipo:='CUOTA';
 ELSIF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=p_voucher)
 THEN v_tipo:='INICIAL';
 ELSE RAISE EXCEPTION 'DESTINO_INVALIDO|Comprobante sin destino autorizado.'; END IF;
 IF v_cuota IS NOT NULL THEN PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=v_cuota AND id_plan_pago=v_plan FOR UPDATE; END IF;
 -- Los procedimientos existentes verifican archivo, segregación, saldo, contrato y auditoría.
 decision:=public.sp_finanzas_revisar_voucher_financiamiento_v2(p_actor,p_voucher,true,NULL::varchar,p_observaciones);
 SELECT p.*,mp.codigo metodo INTO STRICT r FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE p.id_pago=(decision->>'idPago')::bigint AND p.id_plan_pago=v_plan FOR UPDATE OF p;
 IF r.id_cuenta_declarada IS NOT NULL AND r.id_cuenta_declarada IS DISTINCT FROM p_cuenta THEN RAISE EXCEPTION 'CUENTA_DECLARADA_DISTINTA|La cuenta debe coincidir con la declarada.'; END IF;
 SELECT cf.id_moneda,cf.activo,cf.permite_ingresos,cf.fecha_cierre,cf.codigo,t.codigo tipo INTO cuenta_receptora
 FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
 IF NOT FOUND OR cuenta_receptora.activo IS DISTINCT FROM true OR cuenta_receptora.permite_ingresos IS DISTINCT FROM true
 OR cuenta_receptora.fecha_cierre IS NOT NULL OR cuenta_receptora.codigo ILIKE 'DEMO-%' OR cuenta_receptora.id_moneda IS DISTINCT FROM r.id_moneda
 OR NOT ((r.metodo IN ('TRANSFERENCIA','DEPOSITO') AND cuenta_receptora.tipo='BANCO')
 OR (r.metodo='EFECTIVO' AND cuenta_receptora.tipo='CAJA') OR (r.metodo='YAPE_PLIN' AND cuenta_receptora.tipo='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta real, activa, moneda y medio compatibles obligatorios.'; END IF;
 SELECT cat.id_categoria INTO STRICT v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 WHERE cat.activo AND t.codigo='INGRESO' AND cat.codigo=CASE WHEN v_tipo='CUOTA' THEN 'INGRESO_CUOTA_VENTA' ELSE 'INGRESO_INICIAL_VENTA' END;
 SELECT id_estado_movimiento_financiero INTO STRICT v_estado FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
 SELECT coalesce(sum(monto_aplicado),0) INTO v_monto_aplicado FROM public.pag_aplicaciones_pago WHERE id_pago=r.id_pago AND activo;
 SELECT id_movimiento INTO v_mov FROM public.fin_movimientos WHERE id_pago=r.id_pago;
 IF v_mov IS NOT NULL OR v_monto_aplicado<>0 OR (decision->>'reutilizado')::boolean THEN
   IF v_monto_aplicado=r.monto AND v_mov IS NOT NULL AND EXISTS(
     SELECT 1 FROM public.fin_movimientos fm WHERE fm.id_movimiento=v_mov AND fm.id_cuenta_financiera=p_cuenta
     AND fm.id_categoria=v_categoria AND fm.id_estado_movimiento_financiero=v_estado AND fm.monto=r.monto)
     AND EXISTS(SELECT 1 FROM public.pag_imputaciones_operaciones_v1 op JOIN public.pag_aplicaciones_pago ap USING(id_aplicacion_pago)
       WHERE op.id_pago=r.id_pago AND op.id_solicitud=md5('fin-auto-v1:'||r.id_pago::text)::uuid AND ap.activo)
   THEN RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'reutilizado',true); END IF;
   RAISE EXCEPTION 'CONCILIACION_CONFLICTO|Pago previamente procesado o revertido. Revisar incidencia.';
 END IF;
 a:=public.sp_fin_aplicar_pago_confirmado_v1(p_actor,md5('fin-auto-v1:'||r.id_pago::text)::uuid,r.id_pago,v_tipo,v_cuota,r.monto,'Aplicación automática al confirmar ingreso');
 IF (a->>'activo')::boolean IS DISTINCT FROM true OR (a->>'montoAplicado')::numeric IS DISTINCT FROM r.monto
 THEN RAISE EXCEPTION 'APLICACION_INCOMPLETA|No se pudo aplicar el importe completo.'; END IF;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
 VALUES(v_categoria,p_cuenta,v_estado,r.id_pago,'FIN-PAG-'||r.id_pago::text,r.monto,r.fecha_operacion,r.numero_operacion,
 left('Ingreso por '||lower(v_tipo)||' - '||r.codigo,180),'Confirmación financiera y aplicación automática',p_actor,p_actor,now())
 RETURNING id_movimiento INTO v_mov;
 RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'idAplicacion',a->'idAplicacion');
END $function$;
COMMIT;
