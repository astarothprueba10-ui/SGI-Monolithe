-- 240: captura previa y proteccion de reversiones. No ejecuta devoluciones.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1 (
 id_solicitud uuid PRIMARY KEY REFERENCES sgi_finanzas_privado.pag_solicitudes_prepago_v1(id_solicitud),
 id_plan_origen bigint NOT NULL REFERENCES public.pag_planes_pago(id_plan_pago),
 estado_plan jsonb NOT NULL CHECK(jsonb_typeof(estado_plan)='object'),
 cuotas jsonb NOT NULL CHECK(jsonb_typeof(cuotas)='array'),
 estado_financiero jsonb NOT NULL CHECK(jsonb_typeof(estado_financiero)='object'),
 creado_en timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_snapshot_reversion_plan_v1 ON sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1(id_plan_origen);
ALTER TABLE sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

-- Huella estructurada de la venta. Excluir solo el pago del propio prepago al comparar.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_estado_financiero_v1(p_venta bigint,p_excluir_pago bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 WITH pagos AS (
 SELECT p.id_pago,p.id_plan_pago,p.id_estado_pago,p.monto,p.fecha_operacion,p.fecha_confirmacion,
 p.fecha_anulacion,p.id_metodo_pago,p.id_cuenta_declarada,p.numero_operacion
 FROM public.pag_pagos p WHERE p.id_venta=p_venta AND p.id_pago IS DISTINCT FROM p_excluir_pago
 ), aplicaciones AS (
 SELECT a.id_aplicacion_pago,a.id_pago,a.id_plan_pago,a.id_cuota,a.id_tipo_aplicacion_pago,a.monto_aplicado,
 a.activo,a.fecha_aplicacion,a.fecha_anulacion FROM public.pag_aplicaciones_pago a JOIN pagos p USING(id_pago)
 ), movimientos AS (
 SELECT m.id_movimiento,m.id_pago,m.id_categoria,m.id_cuenta_financiera,m.id_estado_movimiento_financiero,
 m.monto,m.fecha_movimiento,m.fecha_confirmacion,m.fecha_anulacion,m.numero_operacion
 FROM public.fin_movimientos m JOIN pagos p USING(id_pago)
 ), vouchers AS (
 SELECT v.id_voucher,v.id_pago,v.id_estado_voucher,v.numero_version,v.activo,v.fecha_validacion,v.clave_archivo
 FROM public.pag_vouchers v JOIN pagos p USING(id_pago)
 )
 SELECT jsonb_build_object(
 'pagos',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.id_pago),'[]'::jsonb) FROM pagos p),
 'aplicaciones',(SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.id_aplicacion_pago),'[]'::jsonb) FROM aplicaciones a),
 'movimientos',(SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY m.id_movimiento),'[]'::jsonb) FROM movimientos m),
 'vouchers',(SELECT coalesce(jsonb_agg(to_jsonb(v) ORDER BY v.id_voucher),'[]'::jsonb) FROM vouchers v))
$$;

-- Llamar dentro de la transaccion de aplicacion, despues de bloqueos/prevalidacion,
-- antes de alterar cualquier pago, cuota o plan. Nunca sobrescribir una captura.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_capturar_estado_v1(p_solicitud uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE a record; p record; cuotas jsonb;
BEGIN
 SELECT id_solicitud,id_venta,id_plan_origen,estado,id_pago INTO a
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR a.estado<>'CONFORME' OR a.id_pago IS NOT NULL
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Solicitud no apta para captura.'; END IF;
 SELECT pp.id_plan_pago,pp.id_venta,pp.id_estado_plan_pago,pp.numero_version,pp.es_vigente,
 pp.fecha_cierre,pp.motivo_cierre,pp.capital_financiado,pp.capital_apertura_prepago,
 pp.monto_interes_total,pp.monto_total_financiado,pp.fecha_inicio,pp.fecha_primera_cuota,
 pp.numero_cuotas,pp.politica_financiera_snapshot
 INTO p FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=a.id_plan_origen AND pp.id_venta=a.id_venta AND pp.es_vigente;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Plan previo no vigente.'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idCuota',c.id_cuota,'numero',c.numero_cuota,
 'idEstado',c.id_estado_cuota,'fechaVencimiento',c.fecha_vencimiento,'capital',c.monto_capital,
 'interes',c.monto_interes,'importe',c.monto_cuota,'fechaPagoCompleto',c.fecha_pago_completo)
 ORDER BY c.numero_cuota),'[]'::jsonb) INTO cuotas FROM public.pag_cuotas c WHERE c.id_plan_pago=p.id_plan_pago;
 IF jsonb_array_length(cuotas)<>p.numero_cuotas THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cronograma incompleto.'; END IF;
 INSERT INTO sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1(id_solicitud,id_plan_origen,estado_plan,cuotas,estado_financiero)
 VALUES(p_solicitud,p.id_plan_pago,to_jsonb(p),cuotas,sgi_finanzas_privado.fn_prepago_estado_financiero_v1(a.id_venta,NULL));
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Ya existe captura previa.';
END $$;

-- No permitir que una reversion ordinaria invalide el saldo usado por un prepago.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_guard_reversion_legada_v1(p_plan bigint)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE venta bigint;
BEGIN
 SELECT id_venta INTO venta FROM public.pag_planes_pago WHERE id_plan_pago=p_plan;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e
 JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
 WHERE a.id_venta=venta AND a.estado<>'REVERTIDA')
 OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_versiones_prepago_v1 v WHERE v.id_venta=venta)
 THEN RAISE EXCEPTION 'PREPAGO_REVISION_OBLIGATORIA|Aplicacion vinculada a un historial de prepagos; requiere revision especializada.'; END IF;
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_diagnostico_reversion_v1(p_actor bigint,p_solicitud uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE e record; s record; p record; actual jsonb; motivos jsonb:='[]'::jsonb;
 posteriores bigint; otras bigint; cambios boolean:=true; pago_ok boolean; movimiento_ok boolean; voucher_ok boolean;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 SELECT x.id_solicitud,x.id_pago,x.id_voucher,x.id_movimiento,x.id_plan_anterior,x.id_plan_nuevo,
 x.id_actor,x.fecha_efectiva,x.ingreso,x.capital_amortizado,x.interes_devengado,x.creado_en,a.id_venta,a.estado
 INTO e FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
 WHERE x.id_solicitud=p_solicitud;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Ejecucion no disponible.'; END IF;
 SELECT id_plan_pago,capital_apertura_prepago,numero_version INTO p FROM public.pag_planes_pago WHERE id_venta=e.id_venta AND es_vigente;
 IF p.id_plan_pago IS DISTINCT FROM coalesce(e.id_plan_nuevo,e.id_plan_anterior)
 THEN motivos:=motivos||jsonb_build_array('PLAN_VIGENTE_DISTINTO'); END IF;
 IF e.estado<>'APLICADA' THEN motivos:=motivos||jsonb_build_array('SOLICITUD_NO_APLICADA'); END IF;
 IF e.id_actor=p_actor THEN motivos:=motivos||jsonb_build_array('REQUIERE_SEGUNDO_REVISOR'); END IF;
 IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(e.id_venta,NULL::bigint)
 THEN motivos:=motivos||jsonb_build_array('ANULACION_EN_CURSO'); END IF;
 SELECT id_plan_origen,estado_financiero INTO s FROM sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1 WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR s.id_plan_origen IS DISTINCT FROM e.id_plan_anterior THEN
 motivos:=motivos||jsonb_build_array('SIN_CAPTURA_PREVIA_VALIDA');
 ELSE
 actual:=sgi_finanzas_privado.fn_prepago_estado_financiero_v1(e.id_venta,e.id_pago);
 cambios:=actual IS DISTINCT FROM s.estado_financiero;
 IF cambios THEN motivos:=motivos||jsonb_build_array('HISTORIAL_FINANCIERO_CAMBIO'); END IF;
 END IF;
 SELECT count(*) INTO posteriores FROM public.pag_pagos pg
 WHERE pg.id_venta=e.id_venta AND pg.id_pago<>e.id_pago
 AND (pg.fecha_creacion>e.creado_en OR pg.fecha_confirmacion>e.creado_en);
 SELECT count(*) INTO otras FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x
 JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
 WHERE a.id_venta=e.id_venta AND x.id_solicitud<>p_solicitud AND (x.creado_en>=e.creado_en OR x.id_plan_anterior=e.id_plan_nuevo)
 AND a.estado<>'REVERTIDA';
 IF posteriores>0 THEN motivos:=motivos||jsonb_build_array('PAGOS_POSTERIORES'); END IF;
 IF otras>0 THEN motivos:=motivos||jsonb_build_array('PREPAGOS_POSTERIORES'); END IF;
 SELECT EXISTS(SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago st USING(id_estado_pago)
 WHERE pg.id_pago=e.id_pago AND pg.id_venta=e.id_venta AND pg.monto=e.ingreso AND st.codigo='CONFIRMADO') INTO pago_ok;
 SELECT EXISTS(SELECT 1 FROM public.fin_movimientos m JOIN public.cfg_estados_movimiento_financiero st USING(id_estado_movimiento_financiero)
 WHERE m.id_movimiento=e.id_movimiento AND m.id_pago=e.id_pago AND m.monto=e.ingreso AND st.codigo='CONFIRMADO') INTO movimiento_ok;
 SELECT EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher st USING(id_estado_voucher)
 WHERE v.id_voucher=e.id_voucher AND v.id_pago=e.id_pago AND v.activo AND st.codigo='APROBADO') INTO voucher_ok;
 IF NOT (pago_ok AND movimiento_ok AND voucher_ok) THEN motivos:=motivos||jsonb_build_array('PAGO_O_EVIDENCIA_INCONSISTENTE'); END IF;
 IF (SELECT coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='AMORTIZACION_CAPITAL'),0)
 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
 WHERE a.id_pago=e.id_pago AND a.activo)<>e.capital_amortizado
 OR (SELECT coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='INTERES_DEVENGADO'),0)
 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
 WHERE a.id_pago=e.id_pago AND a.activo)<>e.interes_devengado
 OR (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=e.id_pago AND a.activo)<>e.ingreso
 THEN motivos:=motivos||jsonb_build_array('IMPUTACIONES_INCONSISTENTES'); END IF;
 RETURN jsonb_build_object('idSolicitud',p_solicitud,'idVenta',e.id_venta,'idPlanAnterior',e.id_plan_anterior,
 'idPlanNuevo',e.id_plan_nuevo,'pagosPosteriores',posteriores,'prepagosPosteriores',otras,'historialCambio',cambios,
 'motivos',motivos,'controlesPreliminaresSuperados',jsonb_array_length(motivos)=0,
 'reversionHabilitada',false,'devolucionHabilitada',false,
 'advertencia','Diagnostico de dependencias; no autoriza reversion, devolucion ni reactivacion de plan.');
END $$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_estado_financiero_v1(bigint,bigint),
 sgi_finanzas_privado.fn_prepago_capturar_estado_v1(uuid),
 sgi_finanzas_privado.fn_prepago_guard_reversion_legada_v1(bigint),
 sgi_finanzas_privado.sp_fin_prepago_diagnostico_reversion_v1(bigint,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_diagnostico_reversion_v1(bigint,uuid)
 TO sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(p_actor bigint, p_carga uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 p public.pag_planes_pago%ROWTYPE; nuevo public.pag_planes_pago%ROWTYPE;
 ejec sgi_finanzas_privado.pag_ejecuciones_prepago_v1%ROWTYPE;
 b jsonb; control jsonb; cuota jsonb; saldo numeric; interes numeric; ahorro numeric;
 pago bigint; voucher bigint; movimiento bigint; plan_nuevo bigint;
 estado_pago integer; estado_voucher integer; estado_mov integer; estado_sust integer; estado_completo integer;
 estado_cuota_sust integer; estado_cuota_pend integer; tipo_capital integer; tipo_interes integer; categoria bigint;
 fecha_banco timestamptz; tipo_cuenta text; metodo text;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 IF NOT sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1()
 THEN RAISE EXCEPTION 'PREPAGO_EJECUCION_BLOQUEADA|Falta integracion y aprobacion de politica.'; END IF;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Evidencia no disponible.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud;
 -- Escritores legados bloquean primero el plan; revisar orden global antes de activar.
 SELECT * INTO p FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud FOR UPDATE;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga FOR UPDATE;
 SELECT * INTO ejec FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 WHERE id_solicitud=a.id_solicitud;
 IF FOUND THEN
  IF ejec.id_carga<>p_carga THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Ya existe otra ejecucion.'; END IF;
  RETURN to_jsonb(ejec)||jsonb_build_object('reutilizado',true);
 END IF;
 IF NOT p.es_vigente OR p.numero_version<>1 OR a.monto_obligaciones_previas<>0
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Plan fuera de alcance.'; END IF;
 IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(a.id_venta,NULL::bigint)
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Venta en anulacion.'; END IF;
 control:=sgi_finanzas_privado.sp_fin_prepago_prevalidar_aplicacion_v1(p_actor,p_carga);
 IF control->>'controlesPreliminaresSuperados' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Prevalidacion no superada.'; END IF;
 b:=a.simulacion; PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 saldo:=(b->>'capitalDespues')::numeric; interes:=(b->>'interesFuturoNuevo')::numeric; ahorro:=(b->>'ahorroEstimado')::numeric;
 IF (b->>'capitalAntes')::numeric<>a.capital_antes OR (b->>'capitalExtraordinario')::numeric<>a.capital_extraordinario
 OR (b->>'interesDevengado')::numeric<>a.interes_devengado OR (b->>'montoReferencialDeposito')::numeric<>e.monto_verificado
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Distribucion distinta.'; END IF;
 SELECT tc.codigo INTO STRICT tipo_cuenta FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera tc USING(id_tipo_cuenta_financiera)
 WHERE c.id_cuenta_financiera=e.id_cuenta_verificada AND c.activo AND c.permite_ingresos AND c.id_moneda=a.id_moneda FOR UPDATE OF c;
 SELECT codigo INTO STRICT metodo FROM public.cfg_metodos_pago WHERE id_metodo_pago=e.id_metodo_pago AND activo;
 IF NOT ((metodo IN ('TRANSFERENCIA','DEPOSITO') AND tipo_cuenta='BANCO') OR (metodo='YAPE_PLIN' AND tipo_cuenta='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Medio y cuenta incompatibles.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('PREPAGO-BANCO:'||e.id_cuenta_verificada||':'||e.fecha_verificada||':'||e.numero_verificado,0));
 IF EXISTS(SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago st USING(id_estado_pago)
 WHERE st.codigo<>'ANULADO' AND lower(btrim(pg.numero_operacion))=e.numero_verificado
 AND (pg.id_venta=a.id_venta OR ((pg.fecha_operacion AT TIME ZONE 'America/Lima')::date=e.fecha_verificada
 AND (pg.id_cuenta_declarada=e.id_cuenta_verificada OR EXISTS(SELECT 1 FROM public.fin_movimientos fm
 WHERE fm.id_pago=pg.id_pago AND fm.id_cuenta_financiera=e.id_cuenta_verificada)))))
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion bancaria duplicada.'; END IF;
 SELECT id_estado_pago INTO STRICT estado_pago FROM public.cfg_estados_pago WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_voucher INTO STRICT estado_voucher FROM public.cfg_estados_voucher WHERE codigo='APROBADO' AND activo;
 SELECT id_estado_movimiento_financiero INTO STRICT estado_mov FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_plan_pago INTO STRICT estado_sust FROM public.cfg_estados_plan_pago WHERE codigo='SUSTITUIDO' AND activo;
 SELECT id_estado_plan_pago INTO STRICT estado_completo FROM public.cfg_estados_plan_pago WHERE codigo='COMPLETADO' AND activo;
 SELECT id_estado_cuota INTO STRICT estado_cuota_sust FROM public.cfg_estados_cuota WHERE codigo='SUSTITUIDA' AND activo;
 SELECT id_estado_cuota INTO STRICT estado_cuota_pend FROM public.cfg_estados_cuota WHERE codigo='PENDIENTE' AND activo;
 SELECT id_tipo_aplicacion_pago INTO STRICT tipo_capital FROM public.cfg_tipos_aplicacion_pago WHERE codigo='AMORTIZACION_CAPITAL' AND activo;
 SELECT id_tipo_aplicacion_pago INTO STRICT tipo_interes FROM public.cfg_tipos_aplicacion_pago WHERE codigo='INTERES_DEVENGADO' AND activo;
 SELECT c.id_categoria INTO STRICT categoria FROM public.fin_categorias c JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 WHERE c.codigo='INGRESO_PREPAGO_VENTA' AND c.activo AND t.codigo='INGRESO';
 PERFORM sgi_finanzas_privado.fn_prepago_capturar_estado_v1(a.id_solicitud);
 fecha_banco:=(e.fecha_verificada+time '12:00') AT TIME ZONE 'America/Lima';
 INSERT INTO public.pag_pagos(id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,codigo,monto,fecha_operacion,
 numero_operacion,observaciones,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion,id_cuenta_declarada)
 VALUES(a.id_venta,p.id_plan_pago,estado_pago,e.id_metodo_pago,a.id_moneda,'PRE-'||replace(a.id_solicitud::text,'-',''),
 e.monto_verificado,fecha_banco,e.numero_verificado,'Prepago conforme',a.id_actor,p_actor,now(),e.id_cuenta_verificada)
 RETURNING id_pago INTO pago;
 INSERT INTO public.pag_vouchers(id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,clave_archivo,
 tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,fecha_validacion,id_usuario_validacion,activo)
 VALUES(pago,estado_voucher,'PRE-'||replace(e.id_carga::text,'-',''),1,e.nombre_archivo,e.clave_archivo,
 e.tipo_mime,e.tamanio_bytes,e.recibido_en,e.id_actor,now(),p_actor,true) RETURNING id_voucher INTO voucher;
 INSERT INTO public.pag_aplicaciones_pago(id_pago,id_tipo_aplicacion_pago,id_plan_pago,monto_aplicado,id_usuario_aplicacion)
 VALUES(pago,tipo_capital,p.id_plan_pago,a.capital_extraordinario,p_actor);
 IF a.interes_devengado>0 THEN
 INSERT INTO public.pag_aplicaciones_pago(id_pago,id_tipo_aplicacion_pago,id_plan_pago,monto_aplicado,id_usuario_aplicacion)
 VALUES(pago,tipo_interes,p.id_plan_pago,a.interes_devengado,p_actor);
 END IF;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,
 monto,fecha_movimiento,numero_operacion,concepto,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
 VALUES(categoria,e.id_cuenta_verificada,estado_mov,pago,'FIN-PRE-'||pago,e.monto_verificado,fecha_banco,e.numero_verificado,
 'Ingreso por prepago',p_actor,p_actor,now()) RETURNING id_movimiento INTO movimiento;
 -- Solo cuotas futuras sin pagos: las pagadas se conservan.
 UPDATE public.pag_cuotas c SET id_estado_cuota=estado_cuota_sust,fecha_actualizacion=now()
 WHERE c.id_plan_pago=p.id_plan_pago AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)=c.monto_cuota;
 IF saldo>0 THEN
  UPDATE public.pag_planes_pago SET es_vigente=false,id_estado_plan_pago=estado_sust,
  fecha_cierre=now(),motivo_cierre='Sustitucion por prepago',fecha_actualizacion=now() WHERE id_plan_pago=p.id_plan_pago;
  INSERT INTO public.pag_planes_pago(id_venta,id_estado_plan_pago,id_moneda,codigo,numero_version,monto_venta,monto_inicial,
  monto_reserva_aplicada,capital_financiado,capital_apertura_prepago,tasa_interes_pct,monto_interes_total,monto_total_financiado,
  numero_cuotas,fecha_inicio,fecha_primera_cuota,es_vigente)
  VALUES(p.id_venta,p.id_estado_plan_pago,p.id_moneda,'PLP-'||replace(a.id_solicitud::text,'-',''),p.numero_version+1,
  p.monto_venta,p.monto_inicial,p.monto_reserva_aplicada,p.capital_financiado,saldo,p.tasa_interes_pct,interes,saldo+interes,
  jsonb_array_length(b->'cuotas'),e.fecha_verificada,(b->'cuotas'->0->>'vencimiento')::date,true) RETURNING * INTO nuevo;
  IF nuevo.politica_financiera_snapshot IS DISTINCT FROM p.politica_financiera_snapshot
  THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Snapshot heredado distinto.'; END IF;
  plan_nuevo:=nuevo.id_plan_pago;
  FOR cuota IN SELECT value FROM jsonb_array_elements(b->'cuotas') LOOP
   INSERT INTO public.pag_cuotas(id_plan_pago,id_estado_cuota,numero_cuota,fecha_vencimiento,monto_capital,monto_interes,monto_cuota)
   VALUES(plan_nuevo,estado_cuota_pend,(cuota->>'numero')::integer,(cuota->>'vencimiento')::date,
   (cuota->>'capital')::numeric,(cuota->>'interes')::numeric,(cuota->>'importe')::numeric);
  END LOOP;
  INSERT INTO sgi_finanzas_privado.pag_versiones_prepago_v1(id_plan_nuevo,id_plan_anterior,id_venta,id_moneda,id_solicitud,
  capital_apertura,interes_futuro,fecha_efectiva) VALUES(plan_nuevo,p.id_plan_pago,p.id_venta,p.id_moneda,a.id_solicitud,saldo,interes,e.fecha_verificada);
  INSERT INTO public.pag_planes_pago_historial_estado(id_plan_pago,id_estado_anterior,id_estado_nuevo,motivo,id_usuario_cambio)
  VALUES(p.id_plan_pago,p.id_estado_plan_pago,estado_sust,'Sustitucion por prepago',p_actor),
  (plan_nuevo,NULL,p.id_estado_plan_pago,'Nueva version por prepago',p_actor);
 ELSE
  -- Liquidacion: no insertar plan ni cuotas de importe cero.
  UPDATE public.pag_planes_pago SET id_estado_plan_pago=estado_completo,fecha_actualizacion=now() WHERE id_plan_pago=p.id_plan_pago;
  INSERT INTO public.pag_planes_pago_historial_estado(id_plan_pago,id_estado_anterior,id_estado_nuevo,motivo,id_usuario_cambio)
  VALUES(p.id_plan_pago,p.id_estado_plan_pago,estado_completo,'Liquidacion anticipada',p_actor);
 END IF;
 INSERT INTO sgi_finanzas_privado.pag_ejecuciones_prepago_v1(id_solicitud,id_carga,id_pago,id_voucher,id_movimiento,id_plan_anterior,
 id_plan_nuevo,id_actor,fecha_efectiva,capital_antes,capital_amortizado,capital_despues,interes_devengado,ingreso,ahorro_intereses)
 VALUES(a.id_solicitud,p_carga,pago,voucher,movimiento,p.id_plan_pago,plan_nuevo,p_actor,e.fecha_verificada,a.capital_antes,
 a.capital_extraordinario,saldo,a.interes_devengado,e.monto_verificado,ahorro) RETURNING * INTO ejec;
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='APLICADA',id_pago=pago,actualizado_en=now() WHERE id_solicitud=a.id_solicitud;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),a.id_solicitud,p_actor,'APLICACION',to_jsonb(ejec));
 RETURN to_jsonb(ejec)||jsonb_build_object('reutilizado',false);
END $function$;
CREATE OR REPLACE FUNCTION public.sp_fin_revertir_aplicacion_v1(p_actor bigint, p_id_aplicacion bigint, p_motivo character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 r record;
 v_plan bigint;v_cuota bigint;v_pago bigint;
 v_motivo varchar:=nullif(btrim(p_motivo),'');
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.view'::varchar),false)
    OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Reversión requiere finance.view y finance.edit.'; END IF;
 IF p_id_aplicacion IS NULL OR p_id_aplicacion<=0
   OR v_motivo IS NULL OR length(v_motivo) NOT BETWEEN 5 AND 255
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Se requiere motivo de reversión.'; END IF;
 SELECT id_plan_pago,id_cuota,id_pago INTO v_plan,v_cuota,v_pago
 FROM public.pag_imputaciones_operaciones_v1
 WHERE id_aplicacion_pago=p_id_aplicacion;
 IF v_plan IS NULL THEN
   RAISE EXCEPTION 'APLICACION_NO_DISPONIBLE|No se puede revertir una aplicación histórica.'; END IF;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=v_plan FOR UPDATE;
 PERFORM sgi_finanzas_privado.fn_prepago_guard_reversion_legada_v1(v_plan);
 IF v_cuota IS NOT NULL THEN
   PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=v_cuota FOR UPDATE;
 END IF;
 PERFORM 1 FROM public.pag_pagos WHERE id_pago=v_pago FOR UPDATE;
 SELECT a.id_aplicacion_pago,a.activo,a.id_usuario_aplicacion,
   a.fecha_anulacion,a.id_usuario_anulacion,a.motivo_anulacion,
   a.monto_aplicado,o.tipo,o.id_cuota,o.id_pago
 INTO r
 FROM public.pag_aplicaciones_pago a
 JOIN public.pag_imputaciones_operaciones_v1 o ON o.id_aplicacion_pago=a.id_aplicacion_pago
 WHERE a.id_aplicacion_pago=p_id_aplicacion FOR UPDATE OF a;
 IF NOT FOUND THEN RAISE EXCEPTION 'APLICACION_NO_DISPONIBLE|Aplicación inexistente.'; END IF;
 IF r.id_usuario_aplicacion=p_actor THEN
   RAISE EXCEPTION 'AUTOANULACION_DENEGADA|La reversión exige un segundo revisor.'; END IF;
 IF NOT r.activo THEN
   IF r.id_usuario_anulacion=p_actor AND r.motivo_anulacion=v_motivo
   THEN RETURN jsonb_build_object('idAplicacion',p_id_aplicacion,
      'idPago',r.id_pago,'tipo',r.tipo,'montoRevertido',r.monto_aplicado,
      'activo',false,'reutilizado',true);
   END IF;
   RAISE EXCEPTION 'APLICACION_CERRADA|La aplicación ya fue revertida.'; END IF;
 UPDATE public.pag_aplicaciones_pago SET activo=false,
     fecha_anulacion=now(),id_usuario_anulacion=p_actor,
     motivo_anulacion=v_motivo,fecha_actualizacion=now()
 WHERE id_aplicacion_pago=p_id_aplicacion;
 RETURN jsonb_build_object('idAplicacion',p_id_aplicacion,
    'idPago',r.id_pago,'tipo',r.tipo,'montoRevertido',r.monto_aplicado,
    'activo',false,'reutilizado',false);
END;
$function$;
COMMIT;
