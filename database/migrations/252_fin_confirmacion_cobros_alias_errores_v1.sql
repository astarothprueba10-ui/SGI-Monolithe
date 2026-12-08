-- 252: resolver colision record/alias al confirmar cuotas e iniciales; distinguir validaciones.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_decidir_cobro_cuotas_v2(p_actor bigint, p_voucher bigint, p_aprobar boolean, p_motivo character varying, p_obs character varying, p_cuenta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r public.pag_cargas_voucher_cuota%ROWTYPE; g record; p record; v record; d record; rev record; moneda integer; ep integer; ev integer; cat bigint; em integer; mov bigint; revision bigint; a jsonb; saldo numeric; motivo varchar:=nullif(btrim(p_motivo),''); obs varchar:=nullif(btrim(p_obs),''); accion varchar;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos de revisión.'; END IF;
 IF p_aprobar IS NULL OR length(coalesce(obs,''))>500 OR length(coalesce(motivo,''))>255 OR (p_aprobar AND (motivo IS NOT NULL OR p_cuenta IS NULL)) OR (NOT p_aprobar AND length(coalesce(motivo,''))<5)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Decisión inválida.'; END IF;
 accion:=CASE WHEN p_aprobar THEN 'APROBAR' ELSE 'RECHAZAR' END;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota WHERE id_voucher=p_voucher;
 IF NOT FOUND THEN RAISE EXCEPTION 'VOUCHER_NO_DISPONIBLE|Comprobante no disponible.'; END IF;
 SELECT id_moneda INTO moneda FROM public.pag_planes_pago WHERE id_plan_pago=r.id_plan_pago FOR UPDATE;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota WHERE id_voucher=p_voucher FOR UPDATE;
 SELECT * INTO STRICT g FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 WHERE id_carga=r.id_carga;
 SELECT pg.*,e.codigo estado INTO STRICT p FROM public.pag_pagos pg JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE pg.id_pago=r.id_pago FOR UPDATE OF pg;
 SELECT vv.*,e.codigo estado INTO STRICT v FROM public.pag_vouchers vv JOIN public.cfg_estados_voucher e USING(id_estado_voucher) WHERE vv.id_voucher=p_voucher AND vv.id_pago=p.id_pago FOR UPDATE OF vv;
 IF NOT v.activo OR p_actor IN(r.id_actor,p.id_usuario_registro,v.id_usuario_carga) THEN RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|El revisor debe ser distinto del registrador.'; END IF;
 IF p_aprobar AND p_cuenta IS DISTINCT FROM g.id_cuenta THEN RAISE EXCEPTION 'CUENTA_DECLARADA_DISTINTA|La cuenta debe coincidir con la declarada.'; END IF;
 SELECT * INTO rev FROM public.pag_vouchers_cuota_revisiones WHERE id_voucher=p_voucher;
 IF FOUND THEN
  IF rev.id_revisor=p_actor AND rev.decision=accion AND rev.motivo_rechazo IS NOT DISTINCT FROM motivo AND rev.observaciones IS NOT DISTINCT FROM obs
   AND ((p_aprobar AND p.estado='CONFIRMADO' AND v.estado='APROBADO') OR (NOT p_aprobar AND p.estado='ANULADO' AND v.estado='RECHAZADO'))
  THEN
   IF p_aprobar THEN
    SELECT id_movimiento INTO mov FROM public.fin_movimientos fm WHERE fm.id_pago=p.id_pago AND fm.id_cuenta_financiera=g.id_cuenta AND fm.monto=p.monto AND EXISTS(SELECT 1 FROM public.cfg_estados_movimiento_financiero e WHERE e.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero AND e.codigo='CONFIRMADO');
    IF mov IS NULL OR (SELECT coalesce(sum(monto_aplicado),0) FROM public.pag_aplicaciones_pago WHERE id_pago=p.id_pago AND activo)<>p.monto THEN RAISE EXCEPTION 'CONCILIACION_CONFLICTO|Pago previamente revertido o inconsistente.'; END IF;
   END IF;
   RETURN jsonb_build_object('idRevision',rev.id_revision,'idPago',p.id_pago,'idVoucher',p_voucher,'idCuota',r.id_cuota,'estadoPago',p.estado,'estadoVoucher',v.estado,'reutilizado',true,'resolucionAutomatica',p_aprobar,'saldoAplicado',CASE WHEN p_aprobar THEN p.monto ELSE 0 END,'idMovimiento',mov);
  END IF;
  RAISE EXCEPTION 'REVISION_CERRADA|El comprobante ya tiene una decisión.';
 END IF;
 IF p.estado<>'REGISTRADO' OR v.estado<>'PENDIENTE' OR p.monto<>r.monto OR p.id_venta<>r.id_venta OR p.id_plan_pago<>r.id_plan_pago
 OR EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago WHERE id_pago=p.id_pago AND activo) OR EXISTS(SELECT 1 FROM public.fin_movimientos WHERE id_pago=p.id_pago)
 THEN RAISE EXCEPTION 'REVISION_CERRADA|El pago no está disponible.'; END IF;
 IF p_aprobar THEN
  PERFORM 1 FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta FOR UPDATE;
  IF sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(p_cuenta,moneda,r.id_metodo_pago) IS DISTINCT FROM true THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta incompatible o no disponible.'; END IF;
  IF sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(r.id_carga) IS DISTINCT FROM true THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|Evidencias no disponibles o inconsistentes.'; END IF;
  FOR d IN SELECT * FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=r.id_carga ORDER BY id_cuota LOOP
   PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=d.id_cuota FOR UPDATE;
   saldo:=sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(r.id_plan_pago,d.id_cuota,r.id_carga);
   IF saldo IS DISTINCT FROM d.monto THEN RAISE EXCEPTION 'SALDO_CAMBIO|Otra operación cambió el saldo. Rechace o revise el cobro.'; END IF;
  END LOOP;
  IF p.monto IS DISTINCT FROM (SELECT sum(monto) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=r.id_carga) THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|Importe de cuotas incorrecto.'; END IF;
  IF r.numero_operacion IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended('FIN_VENTA:'||moneda::text||':'||lower(r.numero_operacion),0));
   IF EXISTS(SELECT 1 FROM public.pag_pagos px JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE px.id_pago<>p.id_pago AND px.id_moneda=moneda AND lower(btrim(px.numero_operacion))=lower(r.numero_operacion) AND e.codigo='CONFIRMADO') THEN RAISE EXCEPTION 'PAGO_DUPLICADO|Referencia ya confirmada.'; END IF;
  END IF;
 END IF;
 SELECT id_estado_pago INTO STRICT ep FROM public.cfg_estados_pago WHERE codigo=CASE WHEN p_aprobar THEN 'CONFIRMADO' ELSE 'ANULADO' END AND activo;
 SELECT id_estado_voucher INTO STRICT ev FROM public.cfg_estados_voucher WHERE codigo=CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'RECHAZADO' END AND activo;
 UPDATE public.pag_vouchers SET id_estado_voucher=ev,fecha_validacion=now(),id_usuario_validacion=p_actor,motivo_rechazo=motivo,observaciones_validacion=obs,fecha_actualizacion=now() WHERE id_voucher=p_voucher;
 IF p_aprobar THEN UPDATE public.pag_pagos SET id_estado_pago=ep,fecha_confirmacion=now(),id_usuario_confirmacion=p_actor,fecha_actualizacion=now() WHERE id_pago=p.id_pago;
 ELSE UPDATE public.pag_pagos SET id_estado_pago=ep,fecha_anulacion=now(),id_usuario_anulacion=p_actor,motivo_anulacion=motivo,fecha_actualizacion=now() WHERE id_pago=p.id_pago; END IF;
 INSERT INTO public.pag_vouchers_cuota_revisiones(id_voucher,id_pago,id_cuota,id_revisor,decision,motivo_rechazo,observaciones,monto_pago,saldo_en_revision)
 VALUES(p_voucher,p.id_pago,r.id_cuota,p_actor,accion,motivo,obs,p.monto,p.monto) RETURNING id_revision INTO revision;
 IF p_aprobar THEN
  FOR d IN SELECT * FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=r.id_carga ORDER BY id_cuota LOOP
   a:=public.sp_fin_aplicar_pago_confirmado_v1(p_actor,md5('fin-cuotas-v2:'||p.id_pago::text||':'||d.id_cuota::text)::uuid,p.id_pago,'CUOTA',d.id_cuota,d.monto,'Aplicación automática de cuota');
   IF (a->>'activo')::boolean IS DISTINCT FROM true OR (a->>'montoAplicado')::numeric IS DISTINCT FROM d.monto THEN RAISE EXCEPTION 'APLICACION_INCOMPLETA|No se aplicaron todas las cuotas.'; END IF;
  END LOOP;
  SELECT ca.id_categoria INTO STRICT cat FROM public.fin_categorias ca JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE ca.codigo='INGRESO_CUOTA_VENTA' AND ca.activo AND t.codigo='INGRESO';
  SELECT id_estado_movimiento_financiero INTO STRICT em FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
  INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
  VALUES(cat,p_cuenta,em,p.id_pago,'FIN-PAG-'||p.id_pago,p.monto,p.fecha_operacion,p.numero_operacion,'Ingreso de cuotas - '||p.codigo,'Confirmación y aplicación automática de cuotas',p_actor,p_actor,now()) RETURNING id_movimiento INTO mov;
 END IF;
 RETURN jsonb_build_object('idRevision',revision,'idPago',p.id_pago,'idVoucher',p_voucher,'idCuota',r.id_cuota,'estadoPago',CASE WHEN p_aprobar THEN 'CONFIRMADO' ELSE 'ANULADO' END,'estadoVoucher',CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'RECHAZADO' END,'reutilizado',false,'resolucionAutomatica',p_aprobar,'saldoAplicado',CASE WHEN p_aprobar THEN p.monto ELSE 0 END,'idMovimiento',mov);
END $function$;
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
