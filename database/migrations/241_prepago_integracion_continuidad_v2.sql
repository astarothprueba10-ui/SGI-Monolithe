-- 241: integrar continuidad al lector real y candidato atomico, sin activar escrituras.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_validar_origen_v1(
 p_anterior jsonb,p_apertura numeric,p_inicio date,p_tasa numeric,p_interes numeric,p_cuotas jsonb)
RETURNS date LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog,sgi_finanzas_privado AS $$
DECLARE origen date; esperado jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(p_anterior);
 IF p_anterior->>'metodo' IS DISTINCT FROM 'PRORRATA_DIAS_PERIODO_V2'
 OR (p_anterior->>'capitalDespues')::numeric IS DISTINCT FROM p_apertura
 OR (p_anterior->>'interesFuturoNuevo')::numeric IS DISTINCT FROM p_interes
 OR (p_anterior->>'fechaCorte')::date IS DISTINCT FROM p_inicio
 OR (p_anterior->>'tasaNominalAnualPct')::numeric IS DISTINCT FROM p_tasa
 OR p_apertura IS NULL OR p_apertura<=0 OR p_tasa IS NULL OR p_interes IS NULL
 OR p_inicio IS NULL OR NOT isfinite(p_inicio)
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Origen de version inconsistente.'; END IF;
 origen:=(p_anterior->>'inicioPeriodoOriginal')::date;
 IF origen IS NULL OR NOT isfinite(origen) OR origen>p_inicio
 OR (p_anterior->>'primerVencimientoOriginal')::date IS DISTINCT FROM (p_anterior->'cuotas'->0->>'vencimiento')::date
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Periodo original no verificable.'; END IF;
 SELECT jsonb_agg(q-'saldo' ORDER BY ord) INTO esperado FROM jsonb_array_elements(p_anterior->'cuotas') WITH ORDINALITY x(q,ord);
 IF esperado IS DISTINCT FROM p_cuotas THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cuotas distintas de la proyeccion aplicada.'; END IF;
 RETURN origen;
END $$;

-- Verifica cada eslabon ascendente. No acepta versiones sin ejecucion confirmada,
-- ni recupera una tasa contractual ausente. No usa datos del navegador.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_origen_persistido_v1(p_plan bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE p record; h record; actual bigint:=p_plan; anterior_version integer; resultado jsonb; n integer:=0;
BEGIN
 SELECT id_venta,numero_version INTO p FROM public.pag_planes_pago WHERE id_plan_pago=p_plan;
 IF NOT FOUND OR p.numero_version<=1 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Version sin origen prepago.'; END IF;
 anterior_version:=p.numero_version;
 LOOP
  SELECT a.simulacion,a.estado,x.id_pago,x.capital_despues,x.fecha_efectiva,x.ingreso,x.capital_amortizado,x.interes_devengado,
   v.id_plan_anterior,v.capital_apertura,v.interes_futuro,
   pp.numero_version version_padre,pp.es_vigente padre_vigente,ep.codigo padre_estado
  INTO h FROM sgi_finanzas_privado.pag_versiones_prepago_v1 v
  JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a ON a.id_solicitud=v.id_solicitud
  JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
  JOIN public.pag_planes_pago pp ON pp.id_plan_pago=v.id_plan_anterior AND pp.id_venta=v.id_venta
  JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
  JOIN public.pag_planes_pago pn ON pn.id_plan_pago=v.id_plan_nuevo AND pn.id_venta=v.id_venta
  JOIN public.pag_pagos pg ON pg.id_pago=x.id_pago AND pg.id_venta=v.id_venta AND pg.id_plan_pago=v.id_plan_anterior AND pg.monto=x.ingreso
  JOIN public.cfg_estados_pago st ON st.id_estado_pago=pg.id_estado_pago AND st.codigo='CONFIRMADO'
  JOIN public.fin_movimientos fm ON fm.id_movimiento=x.id_movimiento AND fm.id_pago=x.id_pago AND fm.monto=x.ingreso
  JOIN public.cfg_estados_movimiento_financiero em ON em.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero AND em.codigo='CONFIRMADO'
  JOIN public.pag_vouchers pv ON pv.id_voucher=x.id_voucher AND pv.id_pago=x.id_pago AND pv.activo
  JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=pv.id_estado_voucher AND ev.codigo='APROBADO'
  WHERE v.id_plan_nuevo=actual AND v.id_venta=p.id_venta AND a.id_venta=v.id_venta AND a.id_plan_origen=v.id_plan_anterior
    AND a.id_pago=x.id_pago AND x.id_plan_nuevo=v.id_plan_nuevo AND x.id_plan_anterior=v.id_plan_anterior
    AND x.capital_despues=v.capital_apertura AND x.fecha_efectiva=v.fecha_efectiva
    AND pn.capital_apertura_prepago=v.capital_apertura AND pn.monto_interes_total=v.interes_futuro
    AND pn.fecha_inicio=v.fecha_efectiva AND pn.politica_financiera_snapshot IS NOT DISTINCT FROM pp.politica_financiera_snapshot
    AND x.capital_amortizado=(SELECT coalesce(sum(ap.monto_aplicado),0) FROM public.pag_aplicaciones_pago ap JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago) WHERE ap.id_pago=x.id_pago AND ap.activo AND t.codigo='AMORTIZACION_CAPITAL')
    AND x.interes_devengado=(SELECT coalesce(sum(ap.monto_aplicado),0) FROM public.pag_aplicaciones_pago ap JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago) WHERE ap.id_pago=x.id_pago AND ap.activo AND t.codigo='INTERES_DEVENGADO')
    AND x.ingreso=(SELECT coalesce(sum(ap.monto_aplicado),0) FROM public.pag_aplicaciones_pago ap WHERE ap.id_pago=x.id_pago AND ap.activo);
  IF NOT FOUND OR h.estado<>'APLICADA' OR h.padre_vigente OR h.padre_estado<>'SUSTITUIDO'
    OR h.version_padre>=anterior_version OR h.simulacion->>'metodo' IS DISTINCT FROM 'PRORRATA_DIAS_PERIODO_V2'
  THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cadena de versiones no conciliada.'; END IF;
  PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(h.simulacion);
  IF (h.simulacion->>'capitalDespues')::numeric IS DISTINCT FROM h.capital_apertura
   OR (h.simulacion->>'interesFuturoNuevo')::numeric IS DISTINCT FROM h.interes_futuro
   OR (h.simulacion->>'fechaCorte')::date IS DISTINCT FROM h.fecha_efectiva
   OR (h.simulacion->>'montoReferencialDeposito')::numeric IS DISTINCT FROM h.ingreso
  THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Eslabon con liquidacion inconsistente.'; END IF;
  IF n=0 THEN resultado:=h.simulacion; END IF;
  n:=n+1;
  IF h.version_padre=1 THEN RETURN resultado; END IF;
  IF n>=100 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cadena excede alcance validado.'; END IF;
  actual:=h.id_plan_anterior; anterior_version:=h.version_padre;
 END LOOP;
END $$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_base_v2(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_resumen jsonb;
    v_operacion jsonb;
    v_plan record;
    q record;
    v_tasa numeric;
    v_saldo numeric;
    v_capital numeric := 0;
    v_interes numeric := 0;
    v_referencia numeric;
    v_fechas jsonb := '[]'::jsonb;
    v_corte date;
    v_hoy date := (now() AT TIME ZONE 'America/Lima')::date;
    v_fecha_anterior date;
    v_numero integer := 0;
    v_origen date;
    v_previo jsonb;
    v_cuotas jsonb;
    v_esperado numeric;
BEGIN
    -- El actor es el subject del JWT verificado por Core Service.
    -- Reutiliza el control de cuenta activa, rol y titularidad existente.
    v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);
    SELECT x.value INTO v_operacion FROM jsonb_array_elements(v_resumen->'operaciones') x(value)
    WHERE (x.value->>'id_venta')::bigint=p_venta LIMIT 1;
    IF v_operacion IS NULL THEN
        RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible para la cuenta.';
    END IF;
    SELECT pp.id_plan_pago,pp.numero_version,pp.capital_financiado,pp.capital_apertura_prepago,pp.fecha_inicio,
        pp.monto_interes_total,
        pp.numero_cuotas,pp.tasa_interes_pct,pp.politica_financiera_snapshot,
        pp.monto_reserva_aplicada,pp.id_moneda, v.id_reserva
    INTO v_plan FROM public.pag_planes_pago pp
    JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
    JOIN public.ven_ventas v USING(id_venta)
    WHERE pp.id_plan_pago=(v_operacion->'financiamiento'->>'idPlanPago')::bigint
      AND pp.id_venta=p_venta AND pp.es_vigente AND ep.codigo='ACTIVO';
    IF NOT FOUND OR v_operacion->>'modalidad'='CONTADO'
      OR v_operacion->>'estado_venta' NOT IN ('CONTRATADA','CONFIRMADA')
    THEN RAISE EXCEPTION 'PREPAGO_NO_ELEGIBLE|Financiamiento activo requerido.'; END IF;
    IF v_plan.numero_version=1 THEN
      v_resumen:=sgi_finanzas_privado.sp_portal_prepago_base_v1(p_actor,p_venta);
      RETURN v_resumen||jsonb_build_object('inicioPeriodoOriginal',v_resumen->'fechaCorteHipotetica');
    END IF;
    IF v_plan.capital_apertura_prepago IS NULL OR (v_operacion->'financiamiento'->>'saldoInicial')::numeric IS DISTINCT FROM 0::numeric
      OR (v_plan.monto_reserva_aplicada>0 AND
        (v_plan.id_reserva IS NULL OR coalesce(public.fn_sep_credito_venta_confirmado_v1(p_venta,v_plan.id_reserva),0)<v_plan.monto_reserva_aplicada))
    THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Inicial, reserva o historial requiere conciliacion.'; END IF;
    IF v_plan.politica_financiera_snapshot IS NULL
      OR v_plan.politica_financiera_snapshot->>'sistemaAmortizacion' IS DISTINCT FROM 'FRANCES'
      OR v_plan.politica_financiera_snapshot->>'moneda' IS DISTINCT FROM 'PEN'
      OR jsonb_typeof(v_plan.politica_financiera_snapshot->'tasaNominalAnualPct') IS DISTINCT FROM 'number'
    THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|No existe una tasa contractual verificable.'; END IF;
    v_tasa := (v_plan.politica_financiera_snapshot->>'tasaNominalAnualPct')::numeric;
    IF v_tasa<0 OR round(v_tasa/12,6) IS DISTINCT FROM v_plan.tasa_interes_pct THEN
        RAISE EXCEPTION 'PREPAGO_CONCILIACION|Tasa contractual inconsistente.';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
      WHERE p.id_venta=p_venta AND p.id_plan_pago IS NOT NULL AND (e.codigo='REGISTRADO'
        OR (e.codigo='CONFIRMADO' AND p.monto IS DISTINCT FROM
            (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a
              WHERE a.id_pago=p.id_pago AND a.activo)))
    ) THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Existen pagos pendientes de revision o imputacion.'; END IF;
    -- El origen no se infiere de la fecha de alta de la nueva version.
    v_previo:=sgi_finanzas_privado.fn_prepago_origen_persistido_v1(v_plan.id_plan_pago);
    SELECT coalesce(jsonb_agg(jsonb_build_object('numero',c.numero_cuota,'vencimiento',c.fecha_vencimiento,
      'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota) ORDER BY c.numero_cuota),'[]'::jsonb)
      INTO v_cuotas FROM public.pag_cuotas c WHERE c.id_plan_pago=v_plan.id_plan_pago;
    v_origen:=sgi_finanzas_privado.fn_prepago_validar_origen_v1(v_previo,v_plan.capital_apertura_prepago,
      v_plan.fecha_inicio,v_tasa,v_plan.monto_interes_total,v_cuotas);
    v_corte:=v_plan.fecha_inicio;
    v_fecha_anterior:=v_corte;
    v_saldo:=v_plan.capital_apertura_prepago;
    FOR q IN SELECT c.numero_cuota,c.fecha_vencimiento,c.monto_capital,c.monto_interes,
        c.monto_cuota,ec.codigo estado,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo,
        (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a
         JOIN public.cfg_tipos_aplicacion_pago ta USING(id_tipo_aplicacion_pago)
         JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=c.id_plan_pago
         JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
         WHERE a.id_cuota=c.id_cuota AND a.id_plan_pago=c.id_plan_pago AND a.activo
           AND ta.codigo='CUOTA' AND ep.codigo='CONFIRMADO') aplicado
      FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
      WHERE c.id_plan_pago=v_plan.id_plan_pago ORDER BY c.numero_cuota
    LOOP
      v_numero:=v_numero+1;
      v_esperado:=CASE WHEN v_numero=1 THEN round(v_saldo*v_tasa*(q.fecha_vencimiento-v_plan.fecha_inicio)
        /(1200::numeric*nullif(q.fecha_vencimiento-v_origen,0)),2) ELSE round(v_saldo*v_tasa/1200,2) END;
      IF q.numero_cuota<>v_numero OR q.fecha_vencimiento<=v_fecha_anterior
        OR q.estado IN ('ANULADA','SUSTITUIDA') OR q.monto_capital<=0 OR q.monto_interes IS DISTINCT FROM v_esperado
        OR q.aplicado>q.monto_cuota OR q.saldo IS NULL
        OR q.saldo NOT IN (0,q.monto_cuota)
      THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cronograma parcial, anulado o inconsistente.'; END IF;
      v_saldo:=v_saldo-q.monto_capital;
      v_fecha_anterior:=q.fecha_vencimiento;
      IF v_saldo<0 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Capital inconsistente.'; END IF;
      IF q.saldo=0 THEN
        IF jsonb_array_length(v_fechas)>0 OR q.fecha_vencimiento>v_hoy
        THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Hay cuotas adelantadas o fuera de orden.'; END IF;
        v_corte:=q.fecha_vencimiento;
      ELSE
        IF q.fecha_vencimiento<=v_hoy THEN
          RAISE EXCEPTION 'PREPAGO_CONCILIACION|Existen cuotas exigibles pendientes.'; END IF;
        v_referencia:=coalesce(v_referencia,q.monto_cuota);
        v_capital:=v_capital+q.monto_capital;
        v_interes:=v_interes+q.monto_interes;
        v_fechas:=v_fechas||jsonb_build_array(to_char(q.fecha_vencimiento,'YYYY-MM-DD'));
      END IF;
    END LOOP;
    IF v_numero<>v_plan.numero_cuotas OR v_saldo<>0 OR v_capital<=0 OR v_corte>v_hoy
      OR jsonb_array_length(v_fechas) NOT BETWEEN 1 AND 36 THEN
        RAISE EXCEPTION 'PREPAGO_CONCILIACION|Plan no apto para simulacion de periodo completo.';
    END IF;
    RETURN jsonb_build_object('idVenta',p_venta,'idPlan',v_plan.id_plan_pago,
      'version',v_plan.numero_version,'moneda','PEN','capitalPendiente',v_capital,
      'interesFuturoOriginal',v_interes,'cuotaReferencia',v_referencia,
      'tasaNominalAnualPct',v_tasa,'vencimientos',v_fechas,
      'fechaCorteHipotetica',v_corte,'inicioPeriodoOriginal',CASE WHEN v_corte=v_plan.fecha_inicio THEN v_origen ELSE v_corte END,
      'fechaConsulta',v_hoy,'vinculante',false);
END;
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(p_actor bigint, p_venta bigint, p_modalidad text, p_abono numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE b jsonb; r jsonb; fechas date[]; v_abono numeric;
BEGIN
 b:=sgi_finanzas_privado.sp_portal_prepago_base_v2(p_actor,p_venta);
 SELECT array_agg(x.value::date ORDER BY x.ord) INTO fechas
 FROM jsonb_array_elements_text(b->'vencimientos') WITH ORDINALITY x(value,ord);
 IF p_modalidad='LIQUIDACION_TOTAL' AND p_abono IS NOT NULL
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|La liquidacion total no recibe monto.'; END IF;
 v_abono:=CASE WHEN p_modalidad='LIQUIDACION_TOTAL' THEN (b->>'capitalPendiente')::numeric ELSE p_abono END;
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    (now() AT TIME ZONE 'America/Lima')::date,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad);
 RETURN r||jsonb_build_object('idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
    'moneda',b->'moneda','modalidad',p_modalidad,'politica','BORRADOR',
    'advertencia','Estimacion con metodo de devengo por validar; no es orden de deposito ni liquidacion vinculante.');
END;
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_politica_habilitada_v1()
 RETURNS sgi_finanzas_privado.pag_politicas_prepago_v1
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'sgi_finanzas_privado'
AS $function$
DECLARE p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
BEGIN
 SELECT codigo,estado,reglas,referencia_aprobacion,aprobado_por,aprobado_en,creado_en
 INTO p FROM sgi_finanzas_privado.pag_politicas_prepago_v1
 WHERE estado='APROBADA' AND reglas->>'devengo'='PRORRATA_DIAS_PERIODO_V2'
 AND reglas->>'fechaEfectiva'='FECHA_ABONO_BANCARIO_VERIFICADA'
 AND reglas->>'redondeo'='HALF_UP_2_AJUSTE_ULTIMA_CUOTA'
 AND reglas->>'alcanceCotizacion'='PLAN_CONCILIADO_SIN_MORA_V1'
 AND reglas->>'activacion'='COTIZACION_CONFORMIDAD_V1'
 AND reglas->'penalidadPrepago'='0'::jsonb
 ORDER BY codigo LIMIT 1;
 IF NOT FOUND OR (SELECT count(*) FROM sgi_finanzas_privado.pag_politicas_prepago_v1 WHERE estado='APROBADA')<>1
 THEN RAISE EXCEPTION 'PREPAGO_POLITICA_NO_APROBADA|Solicite atencion financiera; no existe una politica habilitada.'; END IF;
 RETURN p;
END;
$function$;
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
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_validar_origen_v1(jsonb,numeric,date,numeric,numeric,jsonb),
 sgi_finanzas_privado.fn_prepago_origen_persistido_v1(bigint),sgi_finanzas_privado.sp_portal_prepago_base_v2(bigint,bigint)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
