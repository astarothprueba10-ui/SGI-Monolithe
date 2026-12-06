-- 242: candidato de rectificacion de imputacion conservando el ingreso.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE sgi_finanzas_privado.pag_rectificaciones_prepago_v1 (
 id_solicitud uuid PRIMARY KEY REFERENCES sgi_finanzas_privado.pag_ejecuciones_prepago_v1(id_solicitud),
 id_operacion uuid NOT NULL UNIQUE,
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 10 AND 250),
 referencia_evidencia text NOT NULL CHECK(length(btrim(referencia_evidencia)) BETWEEN 5 AND 180),
 id_plan_restaurado bigint NOT NULL REFERENCES public.pag_planes_pago(id_plan_pago),
 importe_sin_imputar numeric(14,2) NOT NULL CHECK(importe_sin_imputar>0),
 creado_en timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ix_rectificacion_prepago_actor_v1 ON sgi_finanzas_privado.pag_rectificaciones_prepago_v1(id_actor);
CREATE INDEX ix_rectificacion_prepago_plan_v1 ON sgi_finanzas_privado.pag_rectificaciones_prepago_v1(id_plan_restaurado);
ALTER TABLE sgi_finanzas_privado.pag_rectificaciones_prepago_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.pag_rectificaciones_prepago_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

-- Gate distinto al de aplicacion. Esta entrega no puede rectificar ni devolver fondos.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1()
RETURNS boolean LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$ SELECT false $$;

-- Compara importes/fechas originales conservando las transiciones de estado.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_validar_cuotas_restauracion_v1(p_original jsonb,p_actual jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE a jsonb; b jsonb; i integer;
BEGIN
 IF jsonb_typeof(p_original) IS DISTINCT FROM 'array' OR jsonb_typeof(p_actual) IS DISTINCT FROM 'array'
 OR jsonb_array_length(p_original)=0 OR jsonb_array_length(p_original)<>jsonb_array_length(p_actual)
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Cronograma anterior distinto.'; END IF;
 FOR i IN 0..jsonb_array_length(p_original)-1 LOOP
  a:=p_original->i; b:=p_actual->i;
  IF NOT (a ?& ARRAY['idCuota','numero','idEstado','fechaVencimiento','capital','interes','importe','fechaPagoCompleto'])
   OR a-'idEstado' IS DISTINCT FROM b-'idEstado'
  THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Datos de cuota anterior modificados.'; END IF;
 END LOOP;
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_rectificar_imputacion_v1(
 p_actor bigint,p_solicitud uuid,p_operacion uuid,p_motivo text,p_evidencia text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE x sgi_finanzas_privado.pag_ejecuciones_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 s sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1%ROWTYPE;
 r sgi_finanzas_privado.pag_rectificaciones_prepago_v1%ROWTYPE;
 pp public.pag_planes_pago%ROWTYPE; pn public.pag_planes_pago%ROWTYPE;
 control jsonb; cuotas jsonb; nuevo_cuotas jsonb; c jsonb; actual_estado integer;
 estado_sust integer; estado_completo integer; cuota_sust integer; estado_activo integer;
 motivo text:=nullif(btrim(p_motivo),''); evidencia text:=nullif(btrim(p_evidencia),'');
 n integer;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 IF NOT sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1()
 THEN RAISE EXCEPTION 'PREPAGO_REVISION_BLOQUEADA|Rectificacion no habilitada.'; END IF;
 IF p_solicitud IS NULL OR p_operacion IS NULL OR motivo IS NULL OR length(motivo) NOT BETWEEN 10 AND 250
 OR evidencia IS NULL OR length(evidencia) NOT BETWEEN 5 AND 180
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Motivo y evidencia documental requeridos.'; END IF;
 SELECT * INTO x FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 WHERE id_solicitud=p_solicitud;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Ejecucion no disponible.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud;
 -- Mantener el orden de plan, venta, solicitud; falta armonizar los escritores legados.
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago IN (x.id_plan_anterior,x.id_plan_nuevo) ORDER BY id_plan_pago FOR UPDATE;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud FOR UPDATE;
 SELECT * INTO r FROM sgi_finanzas_privado.pag_rectificaciones_prepago_v1 WHERE id_solicitud=p_solicitud;
 IF FOUND THEN
  IF r.id_operacion<>p_operacion OR r.id_actor<>p_actor OR r.motivo<>motivo OR r.referencia_evidencia<>evidencia
    OR a.estado<>'REVERTIDA' THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Rectificacion ya registrada.'; END IF;
  RETURN to_jsonb(r)||jsonb_build_object('reutilizado',true,'ingresoConservado',true,'devolucion',false);
 END IF;
 PERFORM 1 FROM public.pag_pagos WHERE id_venta=a.id_venta ORDER BY id_pago FOR UPDATE;
 PERFORM 1 FROM public.pag_cuotas WHERE id_plan_pago IN (x.id_plan_anterior,x.id_plan_nuevo) ORDER BY id_cuota FOR UPDATE;
 PERFORM 1 FROM public.pag_aplicaciones_pago WHERE id_pago IN (SELECT id_pago FROM public.pag_pagos WHERE id_venta=a.id_venta) ORDER BY id_aplicacion_pago FOR UPDATE;
 PERFORM 1 FROM public.fin_movimientos WHERE id_pago IN (SELECT id_pago FROM public.pag_pagos WHERE id_venta=a.id_venta) ORDER BY id_movimiento FOR UPDATE;
 PERFORM 1 FROM public.pag_vouchers WHERE id_pago IN (SELECT id_pago FROM public.pag_pagos WHERE id_venta=a.id_venta) ORDER BY id_voucher FOR UPDATE;
 control:=sgi_finanzas_privado.sp_fin_prepago_diagnostico_reversion_v1(p_actor,p_solicitud);
 IF control->>'controlesPreliminaresSuperados' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'PREPAGO_REVISION_OBLIGATORIA|Existen dependencias o cambios financieros.'; END IF;
 SELECT * INTO STRICT s FROM sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1 WHERE id_solicitud=p_solicitud;
 SELECT * INTO STRICT pp FROM public.pag_planes_pago WHERE id_plan_pago=x.id_plan_anterior AND id_venta=a.id_venta;
 SELECT id_estado_plan_pago INTO STRICT estado_sust FROM public.cfg_estados_plan_pago WHERE codigo='SUSTITUIDO' AND activo;
 SELECT id_estado_plan_pago INTO STRICT estado_completo FROM public.cfg_estados_plan_pago WHERE codigo='COMPLETADO' AND activo;
 SELECT id_estado_plan_pago INTO STRICT estado_activo FROM public.cfg_estados_plan_pago WHERE codigo='ACTIVO' AND activo;
 SELECT id_estado_cuota INTO STRICT cuota_sust FROM public.cfg_estados_cuota WHERE codigo='SUSTITUIDA' AND activo;
 IF (s.estado_plan->>'id_estado_plan_pago')::integer IS DISTINCT FROM estado_activo
 OR (s.estado_plan->>'es_vigente')::boolean IS DISTINCT FROM true
 OR pp.id_estado_plan_pago IS DISTINCT FROM (CASE WHEN x.id_plan_nuevo IS NULL THEN estado_completo ELSE estado_sust END)
 OR pp.es_vigente IS DISTINCT FROM (x.id_plan_nuevo IS NULL)
 OR pp.capital_financiado IS DISTINCT FROM (s.estado_plan->>'capital_financiado')::numeric
 OR pp.capital_apertura_prepago IS DISTINCT FROM (s.estado_plan->>'capital_apertura_prepago')::numeric
 OR pp.monto_interes_total IS DISTINCT FROM (s.estado_plan->>'monto_interes_total')::numeric
 OR pp.monto_total_financiado IS DISTINCT FROM (s.estado_plan->>'monto_total_financiado')::numeric
 OR pp.numero_version IS DISTINCT FROM (s.estado_plan->>'numero_version')::integer
 OR pp.fecha_inicio IS DISTINCT FROM (s.estado_plan->>'fecha_inicio')::date
 OR pp.fecha_primera_cuota IS DISTINCT FROM (s.estado_plan->>'fecha_primera_cuota')::date
 OR coalesce(pp.politica_financiera_snapshot,'null'::jsonb) IS DISTINCT FROM s.estado_plan->'politica_financiera_snapshot'
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Plan previo alterado.'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idCuota',q.id_cuota,'numero',q.numero_cuota,'idEstado',q.id_estado_cuota,
 'fechaVencimiento',q.fecha_vencimiento,'capital',q.monto_capital,'interes',q.monto_interes,'importe',q.monto_cuota,
 'fechaPagoCompleto',q.fecha_pago_completo) ORDER BY q.numero_cuota),'[]'::jsonb)
 INTO cuotas FROM public.pag_cuotas q WHERE q.id_plan_pago=pp.id_plan_pago;
 PERFORM sgi_finanzas_privado.fn_prepago_validar_cuotas_restauracion_v1(s.cuotas,cuotas);
 FOR c IN SELECT value FROM jsonb_array_elements(s.cuotas) LOOP
  SELECT q.id_estado_cuota INTO STRICT actual_estado FROM public.pag_cuotas q WHERE q.id_cuota=(c->>'idCuota')::bigint;
  IF actual_estado IS DISTINCT FROM (CASE WHEN public.fn_fin_saldo_cuota_confirmado_v1((c->>'idCuota')::bigint)=(c->>'importe')::numeric
    THEN cuota_sust ELSE (c->>'idEstado')::integer END)
  THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Estado de cuota anterior distinto.'; END IF;
 END LOOP;
 IF x.id_plan_nuevo IS NOT NULL THEN
  SELECT * INTO STRICT pn FROM public.pag_planes_pago WHERE id_plan_pago=x.id_plan_nuevo AND id_venta=a.id_venta;
  IF NOT pn.es_vigente OR pn.id_estado_plan_pago<>estado_activo
   OR EXISTS(SELECT 1 FROM public.pag_cuotas q WHERE q.id_plan_pago=pn.id_plan_pago
     AND public.fn_fin_saldo_cuota_confirmado_v1(q.id_cuota) IS DISTINCT FROM q.monto_cuota)
  THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Plan nuevo tiene cambios o abonos.'; END IF;
  PERFORM sgi_finanzas_privado.fn_prepago_origen_persistido_v1(pn.id_plan_pago);
  SELECT coalesce(jsonb_agg(jsonb_build_object('numero',q.numero_cuota,'vencimiento',q.fecha_vencimiento,
  'capital',q.monto_capital,'interes',q.monto_interes,'importe',q.monto_cuota) ORDER BY q.numero_cuota),'[]'::jsonb)
  INTO nuevo_cuotas FROM public.pag_cuotas q WHERE q.id_plan_pago=pn.id_plan_pago;
  PERFORM sgi_finanzas_privado.fn_prepago_validar_origen_v1(a.simulacion,pn.capital_apertura_prepago,pn.fecha_inicio,
     (a.simulacion->>'tasaNominalAnualPct')::numeric,pn.monto_interes_total,nuevo_cuotas);
  UPDATE public.pag_cuotas SET id_estado_cuota=cuota_sust,fecha_actualizacion=now() WHERE id_plan_pago=pn.id_plan_pago;
  UPDATE public.pag_planes_pago SET id_estado_plan_pago=estado_sust,es_vigente=false,fecha_cierre=now(),
    motivo_cierre='Rectificacion de imputacion prepago',fecha_actualizacion=now() WHERE id_plan_pago=pn.id_plan_pago;
  INSERT INTO public.pag_planes_pago_historial_estado(id_plan_pago,id_estado_anterior,id_estado_nuevo,motivo,id_usuario_cambio)
  VALUES(pn.id_plan_pago,pn.id_estado_plan_pago,estado_sust,'Rectificacion de imputacion prepago',p_actor);
 END IF;
 -- Mantener el ingreso y voucher confirmado. Solo desactivar la imputacion erronea.
 UPDATE public.pag_aplicaciones_pago SET activo=false,fecha_anulacion=now(),id_usuario_anulacion=p_actor,
 motivo_anulacion=motivo,fecha_actualizacion=now() WHERE id_pago=x.id_pago AND activo;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<1 OR EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago WHERE id_pago=x.id_pago AND activo)
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Imputacion no rectificada.'; END IF;
 FOR c IN SELECT value FROM jsonb_array_elements(s.cuotas) LOOP
  UPDATE public.pag_cuotas SET id_estado_cuota=(c->>'idEstado')::integer,
  fecha_actualizacion=now() WHERE id_cuota=(c->>'idCuota')::bigint AND id_plan_pago=pp.id_plan_pago;
 END LOOP;
 UPDATE public.pag_planes_pago SET id_estado_plan_pago=estado_activo,es_vigente=true,fecha_cierre=NULL,
 motivo_cierre=NULL,fecha_actualizacion=now() WHERE id_plan_pago=pp.id_plan_pago;
 INSERT INTO public.pag_planes_pago_historial_estado(id_plan_pago,id_estado_anterior,id_estado_nuevo,motivo,id_usuario_cambio)
 VALUES(pp.id_plan_pago,pp.id_estado_plan_pago,estado_activo,'Rectificacion de imputacion prepago',p_actor);
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='REVERTIDA',actualizado_en=now() WHERE id_solicitud=p_solicitud;
 INSERT INTO sgi_finanzas_privado.pag_rectificaciones_prepago_v1(id_solicitud,id_operacion,id_actor,motivo,referencia_evidencia,id_plan_restaurado,importe_sin_imputar)
 VALUES(p_solicitud,p_operacion,p_actor,motivo,evidencia,pp.id_plan_pago,x.ingreso) RETURNING * INTO r;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),p_solicitud,p_actor,'REVERSION',to_jsonb(r)||jsonb_build_object('ingresoConservado',true,'devolucion',false));
 RETURN to_jsonb(r)||jsonb_build_object('reutilizado',false,'ingresoConservado',true,'devolucion',false);
END $$;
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
  IF a.estado IS DISTINCT FROM 'APLICADA' THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Ejecucion historica no vigente.'; END IF;
  RETURN to_jsonb(ejec)||jsonb_build_object('reutilizado',true);
 END IF;
 IF NOT p.es_vigente OR (p.numero_version>1 AND p.capital_apertura_prepago IS NULL) OR a.monto_obligaciones_previas<>0
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Plan fuera de alcance.'; END IF;
 IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(a.id_venta,NULL::bigint)
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Venta en anulacion.'; END IF;
 control:=sgi_finanzas_privado.sp_fin_prepago_prevalidar_aplicacion_v1(p_actor,p_carga);
 IF control->>'controlesPreliminaresSuperados' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Prevalidacion no superada.'; END IF;
 b:=a.simulacion; PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 IF b->>'metodo' IS DISTINCT FROM 'PRORRATA_DIAS_PERIODO_V2' THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cotizacion anterior requiere recotizacion.'; END IF;
 IF p.numero_version>1 THEN PERFORM sgi_finanzas_privado.fn_prepago_origen_persistido_v1(p.id_plan_pago); END IF;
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
  VALUES(p.id_venta,p.id_estado_plan_pago,p.id_moneda,'PLP-'||replace(a.id_solicitud::text,'-',''),(SELECT max(h.numero_version)+1 FROM public.pag_planes_pago h WHERE h.id_venta=p.id_venta),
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
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1(),
 sgi_finanzas_privado.fn_prepago_validar_cuotas_restauracion_v1(jsonb,jsonb),
 sgi_finanzas_privado.sp_fin_prepago_rectificar_imputacion_v1(bigint,uuid,uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
