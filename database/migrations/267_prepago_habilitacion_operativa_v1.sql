-- 267: habilitación operativa controlada y validaciones de la venta.
-- No genera pagos; exige cotización, conformidad, evidencia y aprobación de Finanzas.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_base_original_fecha_v1(p_actor bigint, p_venta bigint, p_fecha date)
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
    v_hoy date := p_fecha;
    v_fecha_anterior date;
    v_numero integer := 0;
BEGIN
    -- El actor es el subject del JWT verificado por Core Service.
    -- Reutiliza el control de cuenta activa, rol y titularidad existente.
    IF p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Fecha efectiva inválida.'; END IF;
    v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);
    SELECT x.value INTO v_operacion FROM jsonb_array_elements(v_resumen->'operaciones') x(value)
    WHERE (x.value->>'id_venta')::bigint=p_venta LIMIT 1;
    IF v_operacion IS NULL THEN
        RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible para la cuenta.';
    END IF;
    SELECT pp.id_plan_pago,pp.numero_version,pp.capital_financiado,pp.fecha_inicio,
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
    IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(p_venta,NULL::bigint) THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Venta en proceso de anulacion.'; END IF;
    IF v_hoy<v_plan.fecha_inicio THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Fecha anterior al plan.'; END IF;
    -- Solo primera version hasta adaptar la contabilidad historica.
    IF v_plan.numero_version<>1 OR (v_operacion->'financiamiento'->>'saldoInicial')::numeric IS DISTINCT FROM 0::numeric
      OR (v_plan.monto_reserva_aplicada>0 AND
        (v_plan.id_reserva IS NULL OR coalesce(public.fn_sep_credito_venta_confirmado_v1(p_venta,v_plan.id_reserva),0)<v_plan.monto_reserva_aplicada))
    THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Inicial, reserva o historial requiere conciliacion.'; END IF;
    v_plan.politica_financiera_snapshot:=coalesce(v_plan.politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(v_plan.id_plan_pago));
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
      WHERE p.id_plan_pago=v_plan.id_plan_pago AND (e.codigo='REGISTRADO'
        OR (e.codigo='CONFIRMADO' AND (p.fecha_operacion AT TIME ZONE 'America/Lima')::date>v_hoy)
        OR (e.codigo='CONFIRMADO' AND p.monto IS DISTINCT FROM
            (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a
              WHERE a.id_pago=p.id_pago AND a.activo)))
    ) THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Existen pagos pendientes de revision o imputacion.'; END IF;
    v_corte:=v_plan.fecha_inicio;
    v_fecha_anterior:=v_corte;
    v_saldo:=v_plan.capital_financiado;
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
      IF q.numero_cuota<>v_numero OR q.fecha_vencimiento<=v_fecha_anterior
        OR q.estado='ANULADA' OR q.monto_capital<=0 OR q.monto_interes<>round(v_saldo*v_tasa/1200,2)
        OR q.aplicado>q.monto_cuota OR q.saldo IS NULL
        OR q.saldo NOT IN (0,q.monto_cuota)
        OR q.aplicado IS DISTINCT FROM q.monto_cuota-q.saldo
      THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cronograma parcial, anulado o inconsistente.'; END IF;
      v_saldo:=v_saldo-q.monto_capital;
      v_fecha_anterior:=q.fecha_vencimiento;
      IF v_saldo<0 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Capital inconsistente.'; END IF;
      IF q.saldo=0 THEN
        IF jsonb_array_length(v_fechas)>0
        THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Hay cuotas confirmadas fuera de orden.'; END IF;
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
    IF v_numero<>v_plan.numero_cuotas OR v_saldo<>0 OR v_capital<=0
      OR jsonb_array_length(v_fechas) NOT BETWEEN 1 AND 36 THEN
        RAISE EXCEPTION 'PREPAGO_CONCILIACION|Plan no apto para simulacion de periodo completo.';
    END IF;
    RETURN jsonb_build_object('idVenta',p_venta,'idPlan',v_plan.id_plan_pago,
      'version',v_plan.numero_version,'moneda','PEN','capitalPendiente',v_capital,
      'interesFuturoOriginal',v_interes,'cuotaReferencia',v_referencia,
      'tasaNominalAnualPct',v_tasa,'vencimientos',v_fechas,
      'fechaCorteHipotetica',v_corte,'fechaConsulta',v_hoy,'vinculante',false);
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_base_version_fecha_v1(p_actor bigint, p_venta bigint, p_fecha date)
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
    v_hoy date := p_fecha;
    v_fecha_anterior date;
    v_numero integer := 0;
    v_origen date;
    v_previo jsonb;
    v_cuotas jsonb;
    v_esperado numeric;
BEGIN
    -- El actor es el subject del JWT verificado por Core Service.
    -- Reutiliza el control de cuenta activa, rol y titularidad existente.
    IF p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Fecha efectiva inválida.'; END IF;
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
    IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(p_venta,NULL::bigint) THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Venta en proceso de anulacion.'; END IF;
    IF v_hoy<v_plan.fecha_inicio THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Fecha anterior al plan.'; END IF;
    IF v_plan.numero_version=1 THEN
      v_resumen:=sgi_finanzas_privado.fn_prepago_base_original_fecha_v1(p_actor,p_venta,p_fecha);
      RETURN v_resumen||jsonb_build_object('inicioPeriodoOriginal',v_resumen->'fechaCorteHipotetica');
    END IF;
    IF v_plan.capital_apertura_prepago IS NULL OR (v_operacion->'financiamiento'->>'saldoInicial')::numeric IS DISTINCT FROM 0::numeric
      OR (v_plan.monto_reserva_aplicada>0 AND
        (v_plan.id_reserva IS NULL OR coalesce(public.fn_sep_credito_venta_confirmado_v1(p_venta,v_plan.id_reserva),0)<v_plan.monto_reserva_aplicada))
    THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Inicial, reserva o historial requiere conciliacion.'; END IF;
    v_plan.politica_financiera_snapshot:=coalesce(v_plan.politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(v_plan.id_plan_pago));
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
        OR (e.codigo='CONFIRMADO' AND (p.fecha_operacion AT TIME ZONE 'America/Lima')::date>v_hoy)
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
    v_corte:=greatest(v_plan.fecha_inicio,v_origen);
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
      v_esperado:=CASE WHEN v_numero=1 AND v_previo->>'metodo'='TASA_EFECTIVA_PERIODO_V3' THEN round(v_saldo*(power(1+v_tasa/1200,(q.fecha_vencimiento-greatest(v_plan.fecha_inicio,v_origen))::numeric/nullif(q.fecha_vencimiento-v_origen,0))-1),2)
        WHEN v_numero=1 THEN round(v_saldo*v_tasa*(q.fecha_vencimiento-greatest(v_plan.fecha_inicio,v_origen))
        /(1200::numeric*nullif(q.fecha_vencimiento-v_origen,0)),2) ELSE round(v_saldo*v_tasa/1200,2) END;
      IF q.numero_cuota<>v_numero OR q.fecha_vencimiento<=v_fecha_anterior
        OR q.estado IN ('ANULADA','SUSTITUIDA') OR q.monto_capital<=0 OR q.monto_interes IS DISTINCT FROM v_esperado
        OR q.aplicado>q.monto_cuota OR q.saldo IS NULL
        OR q.saldo NOT IN (0,q.monto_cuota)
        OR q.aplicado IS DISTINCT FROM q.monto_cuota-q.saldo
      THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cronograma parcial, anulado o inconsistente.'; END IF;
      v_saldo:=v_saldo-q.monto_capital;
      v_fecha_anterior:=q.fecha_vencimiento;
      IF v_saldo<0 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Capital inconsistente.'; END IF;
      IF q.saldo=0 THEN
        IF jsonb_array_length(v_fechas)>0
        THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Hay cuotas confirmadas fuera de orden.'; END IF;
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
    IF v_numero<>v_plan.numero_cuotas OR v_saldo<>0 OR v_capital<=0
      OR jsonb_array_length(v_fechas) NOT BETWEEN 1 AND 36 THEN
        RAISE EXCEPTION 'PREPAGO_CONCILIACION|Plan no apto para simulacion de periodo completo.';
    END IF;
    RETURN jsonb_build_object('idVenta',p_venta,'idPlan',v_plan.id_plan_pago,
      'version',v_plan.numero_version,'moneda','PEN','capitalPendiente',v_capital,
      'interesFuturoOriginal',v_interes,'cuotaReferencia',v_referencia,
      'tasaNominalAnualPct',v_tasa,'vencimientos',v_fechas,
      'fechaCorteHipotetica',v_corte,'inicioPeriodoOriginal',CASE WHEN v_corte=greatest(v_plan.fecha_inicio,v_origen) THEN v_origen ELSE v_corte END,
      'fechaConsulta',v_hoy,'vinculante',false);
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_proyeccion_efectiva_v1(p_actor bigint, p_venta bigint, p_modalidad text, p_abono numeric, p_fecha date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE b jsonb; r jsonb; fechas date[]; v_abono numeric; es_tea boolean; condiciones jsonb;
BEGIN
 b:=sgi_finanzas_privado.fn_prepago_base_version_fecha_v1(p_actor,p_venta,p_fecha);
 SELECT array_agg(x.value::date ORDER BY x.ord) INTO fechas
 FROM jsonb_array_elements_text(b->'vencimientos') WITH ORDINALITY x(value,ord);
 IF p_modalidad='LIQUIDACION_TOTAL' AND p_abono IS NOT NULL
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|La liquidacion total no recibe monto.'; END IF;
 v_abono:=CASE WHEN p_modalidad='LIQUIDACION_TOTAL' THEN (b->>'capitalPendiente')::numeric ELSE p_abono END;
 SELECT sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(id_plan_pago) INTO condiciones FROM public.pag_planes_pago WHERE id_plan_pago=(b->>'idPlan')::bigint AND id_venta=p_venta;
 es_tea:=jsonb_typeof(condiciones->'tasaEfectivaAnualPct')='number';
 r:=sgi_finanzas_privado.fn_prepago_proyectar_periodo_cubierto_v1(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    p_fecha,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad,coalesce(es_tea,false));
 RETURN sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,p_modalidad)||jsonb_build_object('idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
    'moneda',b->'moneda','modalidad',p_modalidad,'politica','OPERATIVA_V1',
    'origenCondiciones',coalesce(condiciones->>'origen','SNAPSHOT_ORIGINAL'),'referenciaCondiciones',condiciones,
    'advertencia','Simulación sobre el cronograma vigente; confirma la cotización antes de depositar.');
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
 SELECT * INTO p FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE NOWAIT;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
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
 IF (b->>'metodo' IS NULL OR b->>'metodo' NOT IN ('PRORRATA_DIAS_PERIODO_V2','TASA_EFECTIVA_PERIODO_V3')) THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cotizacion anterior requiere recotizacion.'; END IF;
 IF p.numero_version>1 THEN PERFORM sgi_finanzas_privado.fn_prepago_origen_persistido_v1(p.id_plan_pago); END IF;
 saldo:=(b->>'capitalDespues')::numeric; interes:=(b->>'interesFuturoNuevo')::numeric; ahorro:=coalesce((b->>'ahorroTotalIntereses')::numeric,(b->>'ahorroEstimado')::numeric);
 IF a.modalidad='LIQUIDACION_TOTAL' AND (b->>'politicaLiquidacion' IS DISTINCT FROM 'SOLO_CAPITAL_V1' OR b IS DISTINCT FROM sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(b,a.modalidad)) THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Liquidacion requiere recotizacion a capital.'; END IF;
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
 UPDATE public.pag_pagos SET codigo=sgi_finanzas_privado.fn_codigo_fin_v1('PAG','PRE',id_pago,fecha_creacion) WHERE id_pago=pago;
 INSERT INTO public.pag_vouchers(id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,clave_archivo,
 tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,fecha_validacion,id_usuario_validacion,activo)
 VALUES(pago,estado_voucher,'PRE-'||replace(e.id_carga::text,'-',''),1,e.nombre_archivo,e.clave_archivo,
 e.tipo_mime,e.tamanio_bytes,e.recibido_en,e.id_actor,now(),p_actor,true) RETURNING id_voucher INTO voucher;
 UPDATE public.pag_vouchers SET codigo=sgi_finanzas_privado.fn_codigo_fin_v1('VOU','PRE',id_voucher,fecha_creacion) WHERE id_voucher=voucher;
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
 VALUES(gen_random_uuid(),a.id_solicitud,p_actor,'APLICACION',to_jsonb(ejec)||jsonb_build_object('interesDevengadoCondonado',coalesce((b->>'interesDevengadoCondonado')::numeric,0),'politicaLiquidacion',b->>'politicaLiquidacion'));
 -- Encolar después de vincular solicitud, pago y aplicaciones; la clave única evita duplicados.
 PERFORM sgi_finanzas_privado.fn_encolar_aviso_pago_v1(pago);
 RETURN to_jsonb(ejec)||jsonb_build_object('reutilizado',false);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_flujo_revisar_v1(p_actor bigint, p_carga uuid, p_decision text, p_mensaje text, p_cuenta bigint, p_fecha date, p_numero text, p_monto numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r jsonb; a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE; e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 IF p_decision IS NULL OR p_decision NOT IN ('APROBAR','OBSERVAR','RECHAZAR')
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Decision invalida.'; END IF;
 SELECT z.* INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_carga=p_carga;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Evidencia no disponible.'; END IF;
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_solicitud=e.id_solicitud;
 -- El orden del aplicador se conserva; probar concurrencia con los cobros legados antes de activar.
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE NOWAIT;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_solicitud=e.id_solicitud FOR UPDATE;
 SELECT z.* INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_carga=p_carga FOR UPDATE;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud AND z.numero_version>e.numero_version AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')) THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Existe una evidencia posterior.'; END IF;
 IF p_decision='APROBAR' THEN
  IF a.estado='REVERTIDA' THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion rectificada.'; END IF;
  IF a.estado='APLICADA' THEN
   IF e.id_revisor IS DISTINCT FROM p_actor OR e.id_cuenta_verificada IS DISTINCT FROM p_cuenta OR e.fecha_verificada IS DISTINCT FROM p_fecha
   OR e.numero_verificado IS DISTINCT FROM lower(btrim(p_numero)) OR e.monto_verificado IS DISTINCT FROM p_monto
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|La aprobacion ya fue registrada.'; END IF;
   RETURN sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(p_actor,p_carga);
  END IF;
  PERFORM sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(p_actor,p_carga,'VERIFICADA',p_mensaje,p_cuenta,p_fecha,p_numero,p_monto);
  RETURN sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(p_actor,p_carga);
 END IF;
 r:=sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(p_actor,p_carga,
 CASE WHEN p_decision='OBSERVAR' THEN 'OBSERVADA' ELSE 'RECHAZADA' END,p_mensaje,NULL,NULL,NULL,NULL);
 IF a.estado IN ('CONFORME','EN_REVISION','OBSERVADA') AND a.estado IS DISTINCT FROM r->>'estado' THEN
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado=r->>'estado',actualizado_en=now() WHERE id_solicitud=a.id_solicitud;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),a.id_solicitud,p_actor,CASE WHEN p_decision='OBSERVAR' THEN 'OBSERVACION' ELSE 'RECHAZO' END,jsonb_build_object('idCarga',p_carga,'mensaje',p_mensaje));
 END IF;
 RETURN r;
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(p_actor bigint, p_carga uuid, p_estado text, p_mensaje text, p_cuenta bigint, p_fecha date, p_numero text, p_monto numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 v_mensaje text:=nullif(btrim(p_mensaje),''); v_numero text:=lower(btrim(p_numero));
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 IF p_estado IS NULL OR p_estado NOT IN ('OBSERVADA','RECHAZADA','VERIFICADA')
   OR length(coalesce(v_mensaje,''))>500 OR (p_estado<>'VERIFICADA' AND
   (v_mensaje IS NULL OR p_cuenta IS NOT NULL OR p_fecha IS NOT NULL OR p_numero IS NOT NULL OR p_monto IS NOT NULL))
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Revision invalida.'; END IF;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Evidencia no disponible.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE NOWAIT;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud FOR UPDATE;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga FOR UPDATE;
 IF e.estado=p_estado AND e.id_revisor=p_actor AND e.mensaje IS NOT DISTINCT FROM v_mensaje
   AND e.id_cuenta_verificada IS NOT DISTINCT FROM p_cuenta AND e.fecha_verificada IS NOT DISTINCT FROM p_fecha
   AND e.numero_verificado IS NOT DISTINCT FROM v_numero AND e.monto_verificado IS NOT DISTINCT FROM p_monto
 THEN RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e); END IF;
 IF e.estado<>'RECIBIDA' OR a.id_pago IS NOT NULL OR a.estado NOT IN ('CONFORME','EN_REVISION','OBSERVADA')
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Evidencia ya revisada o solicitud cerrada.'; END IF;
 IF p_estado='VERIFICADA' THEN
   IF p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date
      OR v_numero IS NULL OR length(v_numero) NOT BETWEEN 1 AND 100 OR p_monto IS NULL
      OR p_monto<=0 OR p_monto>=1000000000000 OR p_monto<>round(p_monto,2)
      OR p_monto::text IN ('NaN','Infinity','-Infinity')
      OR NOT EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c WHERE c.id_cuenta_financiera=p_cuenta
         AND c.activo AND c.permite_ingresos AND c.id_moneda=a.id_moneda)
   THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Datos bancarios verificados invalidos.'; END IF;
   IF NOT sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e)
   THEN RAISE EXCEPTION 'PREPAGO_ARCHIVO_NO_EXISTE|Evidencia privada no disponible.'; END IF;
   -- Los flujos anteriores todavia no comparten este bloqueo; repetir al aplicar.
   PERFORM pg_advisory_xact_lock(hashtextextended('PREPAGO-BANCO:'||p_cuenta||':'||p_fecha||':'||v_numero,0));
   IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago st USING(id_estado_pago)
     WHERE st.codigo<>'ANULADO' AND lower(btrim(p.numero_operacion))=v_numero
       AND (p.id_venta=a.id_venta OR (p.fecha_operacion AT TIME ZONE 'America/Lima')::date=p_fecha
         AND (p.id_cuenta_declarada=p_cuenta OR EXISTS(SELECT 1 FROM public.fin_movimientos fm
           WHERE fm.id_pago=p.id_pago AND fm.id_cuenta_financiera=p_cuenta))))
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion bancaria ya registrada; conciliar manualmente.'; END IF;
 END IF;
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET estado=p_estado,revisado_en=now(),id_revisor=p_actor,
    mensaje=v_mensaje,id_cuenta_verificada=p_cuenta,fecha_verificada=p_fecha,numero_verificado=v_numero,monto_verificado=p_monto
 WHERE id_carga=p_carga RETURNING * INTO e;
 RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e)||
   jsonb_build_object('requiereRecotizacion',p_estado='VERIFICADA' AND
     (e.fecha_verificada IS DISTINCT FROM a.fecha_corte OR e.monto_verificado IS DISTINCT FROM a.monto_declarado));
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion bancaria duplicada.';
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_conformar_v1(p_actor bigint, p_solicitud uuid, p_monto numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE; b jsonb; v_plan bigint;
BEGIN
 PERFORM public.sp_portal_cliente_resumen_v1(p_actor);
 IF p_solicitud IS NULL OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Conformidad invalida.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1
 WHERE id_solicitud=p_solicitud AND id_actor=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Cotizacion no disponible.'; END IF;
 -- Siempre venta, plan y solicitud en el mismo orden.
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
 SELECT pp.id_plan_pago INTO v_plan FROM public.pag_planes_pago pp WHERE pp.id_venta=a.id_venta AND pp.es_vigente FOR UPDATE NOWAIT;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud AND id_actor=p_actor FOR UPDATE;
 IF NOT FOUND OR a.fecha_corte<>(now() AT TIME ZONE 'America/Lima')::date
 OR a.estado NOT IN ('SIMULADA','CONFORME') OR a.monto_declarado<>p_monto OR v_plan IS DISTINCT FROM a.id_plan_origen
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Cotizacion vencida o condiciones distintas.'; END IF;
 b:=sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(p_actor,a.id_venta,a.modalidad,
 CASE WHEN a.modalidad='LIQUIDACION_TOTAL' THEN NULL ELSE a.capital_extraordinario END);
 p:=sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 b:=(b-'advertencia'-'politica')||jsonb_build_object('codigoPolitica',p.codigo,'pagoHabilitado',false);
 IF b IS DISTINCT FROM a.simulacion OR p.codigo<>a.codigo_politica OR p.reglas IS DISTINCT FROM a.politica_snapshot
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Solicite una nueva cotizacion.'; END IF;
 IF a.estado='CONFORME' THEN RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a); END IF;
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='CONFORME',conformidad_en=now(),actualizado_en=now()
 WHERE id_solicitud=p_solicitud RETURNING * INTO a;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),p_solicitud,p_actor,'CONFORMIDAD',jsonb_build_object('fechaCorte',a.fecha_corte,'monto',p_monto));
 RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_cotizar_v1(p_actor bigint, p_solicitud uuid, p_venta bigint, p_modalidad text, p_abono numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 b jsonb; v_plan bigint; v_moneda integer; v_abono numeric;
BEGIN
 IF p_solicitud IS NULL OR p_venta IS NULL OR p_venta<=0
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Solicitud invalida.'; END IF;
 -- Autorizacion inicial antes de bloquear filas de una venta.
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_efectiva_v1(p_actor,p_venta,p_modalidad,p_abono,(now() AT TIME ZONE 'America/Lima')::date);
 p:=sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=p_venta FOR UPDATE NOWAIT;
 SELECT pp.id_plan_pago,pp.id_moneda INTO v_plan,v_moneda FROM public.pag_planes_pago pp
 WHERE pp.id_venta=p_venta AND pp.es_vigente FOR UPDATE NOWAIT;
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_efectiva_v1(p_actor,p_venta,p_modalidad,p_abono,(now() AT TIME ZONE 'America/Lima')::date);
 IF v_plan IS DISTINCT FROM (b->>'idPlan')::bigint THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|El plan cambio.'; END IF;
 p:=sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 v_abono:=(b->>'capitalExtraordinario')::numeric;
 b:=(b-'advertencia'-'politica')||jsonb_build_object('codigoPolitica',p.codigo,'pagoHabilitado',false);
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud;
 IF FOUND THEN
   IF a.id_actor<>p_actor OR a.id_venta<>p_venta OR a.modalidad<>p_modalidad
      OR a.capital_extraordinario<>v_abono OR a.simulacion IS DISTINCT FROM b
      OR a.politica_snapshot IS DISTINCT FROM p.reglas
      OR a.estado NOT IN ('SIMULADA','CONFORME')
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Cotizacion desactualizada o identificador no disponible.'; END IF;
   RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a);
 END IF;
 INSERT INTO sgi_finanzas_privado.pag_solicitudes_prepago_v1
 (id_solicitud,id_venta,id_plan_origen,id_moneda,id_actor,codigo_politica,politica_snapshot,
 modalidad,fecha_corte,monto_declarado,capital_antes,capital_extraordinario,monto_obligaciones_previas,interes_devengado,simulacion)
 VALUES(p_solicitud,p_venta,v_plan,v_moneda,p_actor,p.codigo,p.reglas,p_modalidad,(b->>'fechaCorte')::date,
 (b->>'montoReferencialDeposito')::numeric,(b->>'capitalAntes')::numeric,v_abono,0,
 (b->>'interesDevengado')::numeric,b) RETURNING * INTO a;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),p_solicitud,p_actor,'SIMULACION',jsonb_build_object('fechaCorte',a.fecha_corte,'monto',a.monto_declarado));
 RETURN sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Identificador no disponible.';
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_cotizar_v1(p_actor bigint, p_solicitud uuid, p_venta bigint, p_plan bigint, p_modalidad text, p_cantidad integer, p_monto numeric, p_corte date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_plan bigint; abono numeric; n bigint; r jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p_venta);
 IF p_solicitud IS NULL OR p_plan IS NULL OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
 OR p_corte IS DISTINCT FROM (now() AT TIME ZONE 'America/Lima')::date
 OR p_modalidad IS NULL OR p_modalidad NOT IN ('REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL')
 OR (p_modalidad='LIQUIDACION_TOTAL' AND p_cantidad IS NOT NULL)
 OR (p_modalidad<>'LIQUIDACION_TOTAL' AND (p_cantidad IS NULL OR p_cantidad NOT BETWEEN 1 AND 36))
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Actualice y revise la propuesta.'; END IF;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=p_venta FOR UPDATE NOWAIT;
 SELECT id_plan_pago INTO v_plan FROM public.pag_planes_pago WHERE id_venta=p_venta AND es_vigente FOR UPDATE NOWAIT;
 IF v_plan IS DISTINCT FROM p_plan THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|El plan cambio.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a WHERE a.id_venta=p_venta
 AND a.id_solicitud<>p_solicitud AND (a.estado IN ('CONFORME','EN_REVISION','OBSERVADA') OR
 (a.estado='SIMULADA' AND a.fecha_corte=p_corte)))
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Existe una amortizacion abierta; consulte su estado.'; END IF;
 IF p_modalidad<>'LIQUIDACION_TOTAL' THEN
 SELECT count(*),sum(q.monto_cuota) INTO n,abono FROM (
 SELECT c.monto_cuota FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
 WHERE c.id_plan_pago=p_plan AND ec.codigo='PENDIENTE' AND c.fecha_vencimiento>p_corte
 AND c.monto_capital>0 AND c.monto_cuota=public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)
 ORDER BY c.fecha_vencimiento,c.numero_cuota LIMIT p_cantidad) q;
 IF n<>p_cantidad THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Las cuotas seleccionadas cambiaron.'; END IF;
 END IF;
 r:=sgi_finanzas_privado.sp_portal_prepago_cotizar_v1(p_actor,p_solicitud,p_venta,p_modalidad,abono);
 IF (r->>'montoCotizado')::numeric IS DISTINCT FROM p_monto OR (r->>'fechaCorte')::date IS DISTINCT FROM p_corte
 OR (r->>'idPlan')::bigint IS DISTINCT FROM p_plan
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|La proyeccion cambio; vuelva a simular.'; END IF;
 RETURN r;
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_estado_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE items jsonb; metodos jsonb; motivos jsonb:='[]'::jsonb; plan record; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p_venta);
 SELECT coalesce(jsonb_agg(t.item ORDER BY t.creado_en DESC,t.id_solicitud),'[]'::jsonb) INTO items FROM (
 SELECT a.id_solicitud,a.creado_en,sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a)||
 jsonb_build_object('evidencia',CASE WHEN e.id_carga IS NULL THEN NULL ELSE
 sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e)||jsonb_build_object('idMetodoPago',e.id_metodo_pago,'nombreArchivo',e.nombre_archivo,'numeroOperacion',e.numero_declarado,'expiraEn',e.expira_en) END,
 'aplicada',x.id_solicitud IS NOT NULL AND r.id_solicitud IS NULL,'rectificada',r.id_solicitud IS NOT NULL) item
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a
 LEFT JOIN LATERAL (SELECT z.id_carga FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud ORDER BY z.numero_version DESC LIMIT 1) ult ON true
 LEFT JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e ON e.id_carga=ult.id_carga
 LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
 LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 r ON r.id_solicitud=a.id_solicitud
 WHERE a.id_actor=p_actor AND a.id_venta=p_venta ORDER BY a.creado_en DESC,a.id_solicitud LIMIT 20
 ) t;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idMetodoPago',m.id_metodo_pago,'nombre',m.nombre,'codigo',m.codigo) ORDER BY m.orden,m.id_metodo_pago),'[]'::jsonb)
 INTO metodos FROM public.cfg_metodos_pago m WHERE m.activo AND m.requiere_voucher AND m.requiere_numero_operacion
 AND m.codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN');
 SELECT pp.id_plan_pago,pp.politica_financiera_snapshot INTO plan FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago) WHERE pp.id_venta=p_venta AND pp.es_vigente AND ep.codigo='ACTIVO';
 IF NOT FOUND THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','SIN_PLAN_ACTIVO','mensaje','No hay un financiamiento activo para esta operación.'));
 ELSE
  IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE p.id_venta=p_venta AND p.id_plan_pago IS NOT NULL AND e.codigo='REGISTRADO') THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','PAGOS_EN_REVISION','mensaje','Hay pagos pendientes de revisión. Espera su validación antes de continuar.'));
  END IF;
  IF plan.politica_financiera_snapshot IS NULL AND sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(plan.id_plan_pago) IS NULL THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','CONTRATO_NO_VERIFICADO','mensaje','El cronograma o las condiciones registradas requieren conciliación interna.'));
  END IF;
  IF EXISTS(SELECT 1 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=plan.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA') AND c.fecha_vencimiento>hoy AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)=0
    AND EXISTS(SELECT 1 FROM public.pag_cuotas anterior JOIN public.cfg_estados_cuota ea USING(id_estado_cuota)
      WHERE anterior.id_plan_pago=c.id_plan_pago AND anterior.numero_cuota<c.numero_cuota AND ea.codigo NOT IN ('ANULADA','SUSTITUIDA') AND public.fn_fin_saldo_cuota_confirmado_v1(anterior.id_cuota)>0)) THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','ANTICIPOS_POR_CONCILIAR','mensaje','Existen cuotas confirmadas fuera de orden. Deben conciliarse antes de continuar.'));
  END IF;
  IF EXISTS(SELECT 1 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=plan.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA') AND c.fecha_vencimiento<=hoy AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0) THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','CUOTAS_EXIGIBLES','mensaje','Existen cuotas exigibles pendientes que deben conciliarse antes de continuar.'));
  END IF;
 END IF;
 IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(p_venta,NULL::bigint) THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','VENTA_EN_ANULACION','mensaje','La venta se encuentra en proceso de anulación.'));
 END IF;
 IF NOT sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','POLITICA_NO_ACTIVA','mensaje','La ejecución de pagos extraordinarios no está habilitada.'));
 END IF;
 RETURN jsonb_build_object('habilitado',sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() AND jsonb_array_length(motivos)=0,'motivoBloqueo',motivos->0->>'mensaje','motivosBloqueo',motivos,'items',items,'metodos',metodos);
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(p_actor bigint, p_solicitud uuid, p_carga uuid, p_metodo integer, p_fecha date, p_numero text, p_monto numeric, p_nombre text, p_mime text, p_bytes bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 ext text; lote bigint; v_version integer; v_numero text:=lower(btrim(p_numero));
BEGIN
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,p_solicitud);
 ext:=sgi_finanzas_privado.fn_prepago_extension_v1(p_nombre,p_mime,p_bytes);
 IF p_carga IS NULL OR p_fecha IS NULL OR NOT isfinite(p_fecha)
  OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date OR p_fecha<(now() AT TIME ZONE 'America/Lima')::date-365
  OR p_monto IS NULL OR p_monto<=0 OR p_monto>=1000000000000 OR p_monto<>round(p_monto,2)
  OR p_monto::text IN ('NaN','Infinity','-Infinity') OR v_numero IS NULL OR length(v_numero) NOT BETWEEN 1 AND 100
  OR NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE id_metodo_pago=p_metodo
    AND activo AND requiere_voucher AND requiere_numero_operacion)
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Datos bancarios invalidos.'; END IF;
 SELECT id_lote INTO lote FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE NOWAIT;
 PERFORM 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud FOR UPDATE;
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,p_solicitud);
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET estado='EXPIRADA'
 WHERE id_solicitud=p_solicitud AND estado='PREPARADA' AND expira_en<=now();
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF FOUND THEN
   IF e.id_actor<>p_actor OR e.id_solicitud<>p_solicitud OR e.estado<>'PREPARADA'
      OR e.id_metodo_pago<>p_metodo OR e.fecha_declarada<>p_fecha OR e.numero_declarado<>v_numero
      OR e.monto_declarado<>p_monto OR e.nombre_archivo<>btrim(p_nombre)
      OR e.tipo_mime<>p_mime OR e.tamanio_bytes<>p_bytes
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga no disponible.'; END IF;
 ELSE
   IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1
      WHERE id_solicitud=p_solicitud AND estado IN ('PREPARADA','RECIBIDA','VERIFICADA'))
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Existe una evidencia activa.'; END IF;
   SELECT coalesce(max(numero_version),0)+1 INTO v_version FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_solicitud=p_solicitud;
   INSERT INTO sgi_finanzas_privado.pag_evidencias_prepago_v1
   (id_carga,id_solicitud,id_actor,numero_version,id_metodo_pago,fecha_declarada,numero_declarado,monto_declarado,
    nombre_archivo,tipo_mime,tamanio_bytes,clave_archivo,expira_en)
   VALUES(p_carga,p_solicitud,p_actor,v_version,p_metodo,p_fecha,v_numero,p_monto,btrim(p_nombre),p_mime,p_bytes,
    'ventas/p-'||a.id_venta||'/l-'||lote||'/'||p_carga::text||'.'||ext,now()+interval '30 minutes')
   RETURNING * INTO e;
 END IF;
 RETURN jsonb_build_object('idCarga',e.id_carga,'bucket','vouchers-ventas-private','claveArchivo',e.clave_archivo,
   'tipoMime',e.tipo_mime,'maxBytes',5242880,'expiresInSeconds',greatest(0,floor(extract(epoch FROM e.expira_en-now()))::integer),
   'destino','PREPAGO','pagoRegistrado',false);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga duplicada.';
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_registrar_evidencia_v1(p_actor bigint, p_carga uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
BEGIN
 PERFORM public.sp_portal_cliente_resumen_v1(p_actor);
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga AND id_actor=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Carga no disponible.'; END IF;
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,e.id_solicitud);
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE NOWAIT;
 PERFORM 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=a.id_solicitud FOR UPDATE;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga AND id_actor=p_actor FOR UPDATE;
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,e.id_solicitud);
 IF e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA') THEN RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e); END IF;
 IF e.estado<>'PREPARADA' OR e.expira_en<=now() THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga vencida.'; END IF;
 IF NOT sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e)
 THEN RAISE EXCEPTION 'PREPAGO_ARCHIVO_NO_EXISTE|Archivo no coincide con la autorizacion.'; END IF;
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET estado='RECIBIDA',recibido_en=now() WHERE id_carga=p_carga RETURNING * INTO e;
 RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1()
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_politicas_prepago_v1 WHERE codigo='OPERATIVA_V1' AND estado='OPERATIVA')
 AND (SELECT count(*) FROM public.cfg_tipos_aplicacion_pago WHERE activo AND codigo IN ('AMORTIZACION_CAPITAL','INTERES_DEVENGADO'))=2
 AND EXISTS(SELECT 1 FROM public.cfg_estados_plan_pago WHERE activo AND codigo='SUSTITUIDO')
 AND EXISTS(SELECT 1 FROM public.cfg_estados_cuota WHERE activo AND codigo='SUSTITUIDA')
 AND EXISTS(SELECT 1 FROM public.fin_categorias WHERE activo AND codigo='INGRESO_PREPAGO_VENTA')
$$;
COMMIT;
