-- 260: método efectivo por fracción de período para TEA, TCEA de flujos y diagnóstico de anticipos.
-- No modifica contratos históricos ni habilita el interruptor monetario.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(p_capital numeric, p_abono numeric, p_tasa_anual numeric, p_cuota numeric, p_inicio date, p_inicio_periodo_original date, p_corte date, p_fechas date[], p_interes_original numeric, p_modalidad text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'sgi_finanzas_privado'
AS $function$
DECLARE
 n integer:=coalesce(cardinality(p_fechas),0); i integer;
 tasa numeric; fraccion numeric; factor numeric; descuento numeric:=1; suma numeric:=0;
 devengo numeric; nuevo numeric; saldo numeric; base numeric; interes numeric;
 capital numeric; total_interes numeric:=0; items jsonb:='[]'::jsonb;
BEGIN
 IF p_capital IS NULL OR p_abono IS NULL OR p_tasa_anual IS NULL OR p_cuota IS NULL
 OR p_interes_original IS NULL OR p_inicio IS NULL OR p_inicio_periodo_original IS NULL OR p_corte IS NULL OR p_modalidad IS NULL
 OR p_capital::text IN ('NaN','Infinity','-Infinity') OR p_abono::text IN ('NaN','Infinity','-Infinity')
 OR p_tasa_anual::text IN ('NaN','Infinity','-Infinity') OR p_cuota::text IN ('NaN','Infinity','-Infinity')
 OR p_interes_original::text IN ('NaN','Infinity','-Infinity')
 OR p_capital<=0 OR p_capital>=1000000000000 OR p_capital<>round(p_capital,2)
 OR p_abono<=0 OR p_abono>p_capital OR p_abono<>round(p_abono,2)
 OR p_tasa_anual<0 OR p_tasa_anual>1000 OR p_cuota<=0 OR p_cuota<>round(p_cuota,2)
 OR p_interes_original<0 OR p_interes_original<>round(p_interes_original,2)
 OR n NOT BETWEEN 1 AND 36 OR array_ndims(p_fechas)<>1 OR array_lower(p_fechas,1)<>1
 OR p_modalidad NOT IN ('REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL')
 OR (p_modalidad='LIQUIDACION_TOTAL')<>(p_abono=p_capital)
 OR NOT isfinite(p_inicio) OR NOT isfinite(p_inicio_periodo_original) OR p_inicio_periodo_original>p_inicio OR NOT isfinite(p_corte)
 OR p_corte<p_inicio OR p_fechas[1] IS NULL OR p_corte>=p_fechas[1]
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Base o fecha de proyeccion invalida.'; END IF;
 FOR i IN 1..n LOOP
   IF p_fechas[i] IS NULL OR NOT isfinite(p_fechas[i])
      OR (i>1 AND p_fechas[i]<=p_fechas[i-1])
   THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Vencimientos invalidos.'; END IF;
 END LOOP;
 tasa:=p_tasa_anual/1200;
 fraccion:=(p_fechas[1]-p_corte)::numeric/(p_fechas[1]-p_inicio_periodo_original);
 devengo:=round(p_capital*(power(1+tasa,(p_corte-p_inicio)::numeric/(p_fechas[1]-p_inicio_periodo_original))-1),2);
 nuevo:=p_capital-p_abono; saldo:=nuevo;
 IF nuevo=0 THEN base:=0;
 ELSIF p_modalidad='REDUCIR_CUOTA' THEN
   -- Anualidad con primer periodo fraccionario y siguientes periodos completos.
   FOR i IN 1..n LOOP
     factor:=power(1+tasa,CASE WHEN i=1 THEN fraccion ELSE 1 END);
     descuento:=descuento/factor; suma:=suma+descuento;
   END LOOP;
   base:=round(nuevo/suma,2);
 ELSE base:=p_cuota;
 END IF;
 IF nuevo>0 THEN
   FOR i IN 1..n LOOP
     -- Redondear una sola vez; no aproximar la tasa nominal a seis decimales.
     interes:=CASE WHEN i=1 THEN round(saldo*(power(1+tasa,fraccion)-1),2)
                 ELSE round(saldo*p_tasa_anual/1200,2) END;
     IF i=n THEN
       IF p_modalidad='REDUCIR_PLAZO' AND saldo+interes>base+0.01*n
       THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cuota insuficiente.'; END IF;
       capital:=saldo;
     ELSIF p_modalidad='REDUCIR_PLAZO' THEN capital:=least(saldo,base-interes);
     ELSE capital:=least(base-interes,saldo-0.01*(n-i));
     END IF;
     IF capital<=0 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|No se puede amortizar con cuotas positivas.'; END IF;
     saldo:=saldo-capital; total_interes:=total_interes+interes;
     items:=items||jsonb_build_array(jsonb_build_object('numero',i,'vencimiento',p_fechas[i],
       'capital',capital,'interes',interes,'importe',capital+interes,'saldo',saldo));
     EXIT WHEN saldo=0;
   END LOOP;
 END IF;
 IF saldo<>0 OR devengo+total_interes>p_interes_original
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Proyeccion no comparable con el cronograma original.'; END IF;
 RETURN jsonb_build_object('fechaCorte',p_corte,'capitalAntes',p_capital,
    'capitalExtraordinario',p_abono,'capitalDespues',nuevo,'interesDevengado',devengo,
    'montoReferencialDeposito',p_abono+devengo,'cuotaReferencia',base,
    'interesFuturoOriginal',p_interes_original-devengo,'interesFuturoNuevo',total_interes,
    'ahorroEstimado',p_interes_original-devengo-total_interes,'cuotas',items,
    'cantidadCuotas',jsonb_array_length(items),'totalFuturo',nuevo+total_interes,
    'vinculante',false,'metodo','TASA_EFECTIVA_PERIODO_V3',
    'inicioPeriodoOriginal',p_inicio_periodo_original,'inicioSaldo',p_inicio,'primerVencimientoOriginal',p_fechas[1],
    'tasaNominalAnualPct',p_tasa_anual);
END;
$function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(numeric,numeric,numeric,numeric,date,date,date,date[],numeric,text) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_tcea_flujos_v1(p_neto numeric,p_inicio date,p_fechas date[],p_importes numeric[])
RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE n integer:=coalesce(cardinality(p_fechas),0); j integer; k integer; lo numeric:=0; hi numeric:=1; mitad numeric; vp numeric;
BEGIN
 IF p_neto IS NULL OR p_neto::text IN ('NaN','Infinity','-Infinity') OR p_neto<=0 OR p_inicio IS NULL OR NOT isfinite(p_inicio)
 OR n NOT BETWEEN 1 AND 120 OR cardinality(p_importes) IS DISTINCT FROM n OR array_lower(p_fechas,1)<>1 OR array_lower(p_importes,1)<>1
 THEN RETURN NULL; END IF;
 FOR j IN 1..n LOOP
  IF p_importes[j] IS NULL OR p_importes[j]::text IN ('NaN','Infinity','-Infinity') OR p_importes[j]<=0 OR p_fechas[j] IS NULL OR NOT isfinite(p_fechas[j])
  OR p_fechas[j]<=p_inicio OR (j>1 AND p_fechas[j]<=p_fechas[j-1]) THEN RETURN NULL; END IF;
 END LOOP;
 SELECT sum(x) INTO vp FROM unnest(p_importes) x;
 IF vp<p_neto THEN RETURN NULL; ELSIF vp=p_neto THEN RETURN 0; END IF;
 FOR k IN 1..20 LOOP
  SELECT sum(p_importes[i]/power(1+hi,(p_fechas[i]-p_inicio)::numeric/360)) INTO vp FROM generate_subscripts(p_fechas,1) i;
  EXIT WHEN vp<=p_neto;
  hi:=hi*2;
 END LOOP;
 IF vp>p_neto THEN RETURN NULL; END IF;
 FOR k IN 1..80 LOOP
  mitad:=(lo+hi)/2;
  SELECT sum(p_importes[i]/power(1+mitad,(p_fechas[i]-p_inicio)::numeric/360)) INTO vp FROM generate_subscripts(p_fechas,1) i;
  IF vp>p_neto THEN lo:=mitad; ELSE hi:=mitad; END IF;
 END LOOP;
 RETURN round((lo+hi)*50,8);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_tcea_flujos_v1(numeric,date,date[],numeric[]) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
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
    IF v_plan.numero_version=1 THEN
      v_resumen:=sgi_finanzas_privado.fn_prepago_base_original_fecha_v1(p_actor,p_venta,p_fecha);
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
      v_esperado:=CASE WHEN v_numero=1 AND v_previo->>'metodo'='TASA_EFECTIVA_PERIODO_V3' THEN round(v_saldo*(power(1+v_tasa/1200,(q.fecha_vencimiento-v_plan.fecha_inicio)::numeric/nullif(q.fecha_vencimiento-v_origen,0))-1),2)
        WHEN v_numero=1 THEN round(v_saldo*v_tasa*(q.fecha_vencimiento-v_plan.fecha_inicio)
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
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_validar_origen_v1(p_anterior jsonb, p_apertura numeric, p_inicio date, p_tasa numeric, p_interes numeric, p_cuotas jsonb)
 RETURNS date
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'sgi_finanzas_privado'
AS $function$
DECLARE origen date; esperado jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(p_anterior);
 IF p_anterior->>'metodo' IS NULL OR p_anterior->>'metodo' NOT IN ('PRORRATA_DIAS_PERIODO_V2','TASA_EFECTIVA_PERIODO_V3')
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
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_origen_persistido_v1(p_plan bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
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
    OR h.version_padre>=anterior_version OR (h.simulacion->>'metodo' IS NULL OR h.simulacion->>'metodo' NOT IN ('PRORRATA_DIAS_PERIODO_V2','TASA_EFECTIVA_PERIODO_V3'))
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
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(p_anterior jsonb, p_cuotas_pagadas integer, p_abono numeric, p_corte date, p_modalidad text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'sgi_finanzas_privado'
AS $function$
DECLARE n integer; inicio date; origen date; fechas date[]; capital numeric; interes numeric;
 referencia numeric; tasa numeric; b jsonb; ahorro_anterior numeric;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(p_anterior);
 n:=jsonb_array_length(p_anterior->'cuotas');
 IF (p_anterior->>'metodo' IS NULL OR p_anterior->>'metodo' NOT IN ('PRORRATA_DIAS_PERIODO_V2','TASA_EFECTIVA_PERIODO_V3'))
 OR p_cuotas_pagadas IS NULL OR p_cuotas_pagadas<0 OR p_cuotas_pagadas>=n
 OR p_corte IS NULL OR NOT isfinite(p_corte)
 OR NOT (p_anterior ?& ARRAY['inicioPeriodoOriginal','inicioSaldo','primerVencimientoOriginal','tasaNominalAnualPct','cuotaReferencia'])
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Escenario previo o cuotas pagadas invalidos.'; END IF;
 tasa:=(p_anterior->>'tasaNominalAnualPct')::numeric;
 IF tasa IS NULL OR tasa<0 OR tasa>1000 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Tasa invalida.'; END IF;
 inicio:=CASE WHEN p_cuotas_pagadas=0 THEN (p_anterior->>'fechaCorte')::date
 ELSE (p_anterior->'cuotas'->(p_cuotas_pagadas-1)->>'vencimiento')::date END;
 origen:=CASE WHEN p_cuotas_pagadas=0 THEN (p_anterior->>'inicioPeriodoOriginal')::date ELSE inicio END;
 SELECT array_agg((q->>'vencimiento')::date ORDER BY ord),sum((q->>'capital')::numeric),
 sum((q->>'interes')::numeric) INTO fechas,capital,interes
 FROM jsonb_array_elements(p_anterior->'cuotas') WITH ORDINALITY x(q,ord) WHERE ord>p_cuotas_pagadas;
 referencia:=(p_anterior->'cuotas'->p_cuotas_pagadas->>'importe')::numeric;
 IF p_cuotas_pagadas=0 AND fechas[1] IS DISTINCT FROM (p_anterior->>'primerVencimientoOriginal')::date
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Periodo de origen inconsistente.'; END IF;
 IF p_anterior->>'metodo'='TASA_EFECTIVA_PERIODO_V3' THEN
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(capital,p_abono,tasa,referencia,inicio,origen,p_corte,fechas,interes,p_modalidad);
 ELSE
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(capital,p_abono,tasa,referencia,inicio,origen,p_corte,fechas,interes,p_modalidad);
 END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 ahorro_anterior:=coalesce((p_anterior->>'ahorroAcumuladoEscenario')::numeric,(p_anterior->>'ahorroEstimado')::numeric);
 RETURN b||jsonb_build_object('ahorroAcumuladoEscenario',ahorro_anterior+(b->>'ahorroEstimado')::numeric,
 'cuotasPagadasEntreEscenarios',p_cuotas_pagadas,'escenarioHipotetico',true);
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_proyeccion_efectiva_v1(p_actor bigint, p_venta bigint, p_modalidad text, p_abono numeric, p_fecha date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE b jsonb; r jsonb; fechas date[]; v_abono numeric; es_tea boolean;
BEGIN
 b:=sgi_finanzas_privado.fn_prepago_base_version_fecha_v1(p_actor,p_venta,p_fecha);
 SELECT array_agg(x.value::date ORDER BY x.ord) INTO fechas
 FROM jsonb_array_elements_text(b->'vencimientos') WITH ORDINALITY x(value,ord);
 IF p_modalidad='LIQUIDACION_TOTAL' AND p_abono IS NOT NULL
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|La liquidacion total no recibe monto.'; END IF;
 v_abono:=CASE WHEN p_modalidad='LIQUIDACION_TOTAL' THEN (b->>'capitalPendiente')::numeric ELSE p_abono END;
 SELECT jsonb_typeof(politica_financiera_snapshot->'tasaEfectivaAnualPct')='number' INTO es_tea FROM public.pag_planes_pago WHERE id_plan_pago=(b->>'idPlan')::bigint AND id_venta=p_venta;
 IF coalesce(es_tea,false) THEN
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    p_fecha,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad);
 ELSE
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    p_fecha,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad);
 END IF;
 RETURN r||jsonb_build_object('idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
    'moneda',b->'moneda','modalidad',p_modalidad,'politica','BORRADOR',
    'advertencia','Estimacion con metodo de devengo por validar; no es orden de deposito ni liquidacion vinculante.');
END;
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_portal_prepago_escenario_v1(p_actor bigint, p_venta bigint, p_modalidad text, p_abono numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  resumen jsonb; op jsonb; plan record; q record;
  hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
  corte date; inicio date; ultima date; saldo_original numeric; tasa numeric;
  capital numeric:=0; interes numeric:=0; interes_original numeric:=0; cuota numeric;
  fechas date[]:=ARRAY[]::date[]; supuestas integer[]:=ARRAY[]::integer[];
  anticipadas integer[]:=ARRAY[]::integer[]; n integer:=0; abono numeric; resultado jsonb;
BEGIN
 resumen:=public.sp_portal_cliente_resumen_v1(p_actor);
 SELECT x.value INTO op FROM jsonb_array_elements(resumen->'operaciones') x(value) WHERE (x.value->>'id_venta')::bigint=p_venta LIMIT 1;
 IF op IS NULL THEN RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible para la cuenta.'; END IF;
 SELECT pp.*,v.id_reserva,mon.codigo moneda INTO plan FROM public.pag_planes_pago pp
 JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago) JOIN public.cfg_monedas mon ON mon.id_moneda=pp.id_moneda
 WHERE pp.id_plan_pago=(op->'financiamiento'->>'idPlanPago')::bigint AND pp.id_venta=p_venta AND pp.es_vigente AND ep.codigo='ACTIVO';
 IF NOT FOUND OR op->>'modalidad'<>'FINANCIADA' OR op->>'estado_venta' NOT IN ('CONTRATADA','CONFIRMADA') THEN RAISE EXCEPTION 'PREPAGO_NO_ELEGIBLE|Financiamiento activo requerido.'; END IF;
 IF plan.numero_version<>1 OR plan.moneda<>'PEN' THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|La version del cronograma requiere conciliacion.'; END IF;
 IF (op->'financiamiento'->>'saldoInicial')::numeric IS DISTINCT FROM 0::numeric OR (plan.monto_reserva_aplicada>0 AND (plan.id_reserva IS NULL OR coalesce(public.fn_sep_credito_venta_confirmado_v1(p_venta,plan.id_reserva),0)<plan.monto_reserva_aplicada))
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Inicial, reserva o historial requiere conciliacion.'; END IF;
 IF plan.politica_financiera_snapshot IS NOT NULL THEN
  IF plan.politica_financiera_snapshot->>'sistemaAmortizacion' IS DISTINCT FROM 'FRANCES' OR plan.politica_financiera_snapshot->>'moneda' IS DISTINCT FROM 'PEN' OR jsonb_typeof(plan.politica_financiera_snapshot->'tasaNominalAnualPct') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Tasa contractual inconsistente.'; END IF;
  tasa:=(plan.politica_financiera_snapshot->>'tasaNominalAnualPct')::numeric;
  IF round(tasa/12,6) IS DISTINCT FROM plan.tasa_interes_pct THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Tasa contractual inconsistente.'; END IF;
 ELSE
  -- Solo estimación: utilizar la tasa mensual persistida, jamás inventar un snapshot.
  tasa:=plan.tasa_interes_pct*12;
 END IF;
 IF tasa IS NULL OR tasa<0 OR tasa>1000 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Tasa contractual inconsistente.'; END IF;
 -- No simular sobre dinero confirmado sin imputar ni pagos pendientes no identificados.
 IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE p.id_plan_pago=plan.id_plan_pago AND p.id_reserva IS NULL AND ((e.codigo='CONFIRMADO' AND p.monto IS DISTINCT FROM (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo)) OR (e.codigo='REGISTRADO' AND NOT EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago))))
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Existen pagos pendientes de revision o imputacion.'; END IF;
 saldo_original:=plan.capital_financiado; inicio:=plan.fecha_inicio; ultima:=inicio;
 FOR q IN SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,c.monto_capital,c.monto_interes,c.monto_cuota,ec.codigo estado,
   public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo,
   (SELECT max(d.monto) FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(plan.id_plan_pago) d WHERE d.id_cuota=c.id_cuota) pendiente
   FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=plan.id_plan_pago ORDER BY c.numero_cuota
 LOOP
  n:=n+1;
  IF q.numero_cuota<>n OR q.fecha_vencimiento<=ultima OR q.estado IN('ANULADA','SUSTITUIDA') OR q.monto_capital<=0
    OR q.monto_interes IS DISTINCT FROM round(saldo_original*tasa/1200,2)
    OR q.monto_cuota IS DISTINCT FROM q.monto_capital+q.monto_interes
    OR q.saldo IS NULL OR q.saldo NOT IN(0,q.monto_cuota) OR saldo_original<q.monto_capital
  THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cronograma parcial, anulado o inconsistente.'; END IF;
  saldo_original:=saldo_original-q.monto_capital;
  interes_original:=interes_original+q.monto_interes; ultima:=q.fecha_vencimiento;
  IF q.saldo=0 OR coalesce(q.pendiente,0)>=q.saldo THEN
   IF cardinality(fechas)>0 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Hay cuotas adelantadas o fuera de orden.'; END IF;
   inicio:=q.fecha_vencimiento;
   IF q.saldo>0 THEN supuestas:=array_append(supuestas,q.numero_cuota);
   ELSIF q.fecha_vencimiento>hoy THEN anticipadas:=array_append(anticipadas,q.numero_cuota); END IF;
  ELSE
   IF coalesce(q.pendiente,0)>0 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Existen pagos pendientes de revision o imputacion.'; END IF;
   IF q.fecha_vencimiento<=hoy THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Existen cuotas exigibles pendientes.'; END IF;
   capital:=capital+q.monto_capital; interes:=interes+q.monto_interes;
   cuota:=coalesce(cuota,q.monto_cuota); fechas:=array_append(fechas,q.fecha_vencimiento);
  END IF;
 END LOOP;
 IF n<>plan.numero_cuotas OR saldo_original<>0 OR interes_original<>plan.monto_interes_total OR plan.monto_total_financiado<>plan.capital_financiado+interes_original OR capital<=0 OR cardinality(fechas) NOT BETWEEN 1 AND 36
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cronograma parcial, anulado o inconsistente.'; END IF;
 -- Para anticipos ya pagados o en revisión, se muestra el escenario al inicio del siguiente período no cubierto.
 -- No es una liquidación a la fecha de hoy si dicho inicio es futuro.
 corte:=greatest(hoy,inicio);
 IF p_modalidad='LIQUIDACION_TOTAL' AND p_abono IS NOT NULL THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|La liquidacion total no recibe monto.'; END IF;
 abono:=CASE WHEN p_modalidad='LIQUIDACION_TOTAL' THEN capital ELSE p_abono END;
 IF jsonb_typeof(plan.politica_financiera_snapshot->'tasaEfectivaAnualPct')='number' THEN
 resultado:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(capital,abono,tasa,cuota,inicio,inicio,corte,fechas,interes,p_modalidad);
 ELSE
 resultado:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(capital,abono,tasa,cuota,inicio,inicio,corte,fechas,interes,p_modalidad);
 END IF;
 RETURN resultado||jsonb_build_object('idVenta',p_venta,'idPlan',plan.id_plan_pago,'version',plan.numero_version,'moneda','PEN','modalidad',p_modalidad,
 'politica','ESCENARIO','soloEstimacion',true,'cuotasSupuestas',to_jsonb(supuestas),'cuotasAnticipadas',to_jsonb(anticipadas),
 'advertencia','Proyección condicional según la tasa y cronograma registrados; no es un importe autorizado para depósito. Si hay comprobantes en revisión, supone su aprobación. Si la fecha proyectada es futura, el cálculo corresponde a ese período.');
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(p_actor bigint, p_venta bigint, p_modalidad text, p_abono numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 BEGIN
  RETURN sgi_finanzas_privado.fn_prepago_proyeccion_efectiva_v1(p_actor,p_venta,p_modalidad,p_abono,(now() AT TIME ZONE 'America/Lima')::date);
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'PREPAGO_CONCILIACION|%' THEN RAISE; END IF;
  RETURN sgi_finanzas_privado.fn_portal_prepago_escenario_v1(p_actor,p_venta,p_modalidad,p_abono);
 END;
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
 VALUES(gen_random_uuid(),a.id_solicitud,p_actor,'APLICACION',to_jsonb(ejec));
 -- Encolar después de vincular solicitud, pago y aplicaciones; la clave única evita duplicados.
 PERFORM sgi_finanzas_privado.fn_encolar_aviso_pago_v1(pago);
 RETURN to_jsonb(ejec)||jsonb_build_object('reutilizado',false);
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE p record; q record; items jsonb; r jsonb; dif_cap numeric; dif_int numeric; dif_total numeric;
 corte date:=(now() AT TIME ZONE 'America/Lima')::date; motivos jsonb:='[]'::jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 SELECT pp.id_plan_pago,pp.id_venta,pp.numero_version,pp.capital_financiado,pp.capital_apertura_prepago,
 pp.monto_interes_total,pp.monto_total_financiado,pp.numero_cuotas,pp.politica_financiera_snapshot,ep.codigo estado
 INTO p FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
 WHERE pp.id_venta=p_venta AND pp.es_vigente;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Venta sin plan vigente.'; END IF;
 WITH base AS (
 SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,c.monto_capital,c.monto_interes,c.monto_cuota,
 ec.codigo estado,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=p.id_plan_pago
 )
 SELECT count(*) cantidad,coalesce(sum(monto_capital),0) capital,coalesce(sum(monto_interes),0) interes,
 coalesce(sum(monto_cuota),0) importe,
 count(*) FILTER(WHERE saldo>0 AND saldo<monto_cuota AND estado NOT IN ('ANULADA','SUSTITUIDA')) parciales,
 count(*) FILTER(WHERE saldo>0 AND fecha_vencimiento<=corte AND estado NOT IN ('ANULADA','SUSTITUIDA')) exigibles,
 count(*) FILTER(WHERE saldo=0 AND fecha_vencimiento>corte AND estado NOT IN ('ANULADA','SUSTITUIDA')) adelantadas,
 coalesce(sum(monto_capital) FILTER(WHERE saldo=0 AND fecha_vencimiento>corte AND estado NOT IN ('ANULADA','SUSTITUIDA')),0) capital_adelantado,
 coalesce(sum(monto_interes) FILTER(WHERE saldo=0 AND fecha_vencimiento>corte AND estado NOT IN ('ANULADA','SUSTITUIDA')),0) interes_adelantado,
 coalesce(jsonb_agg(jsonb_build_object('idCuota',id_cuota,'numero',numero_cuota,'vencimiento',fecha_vencimiento,
 'estadoRegistrado',estado,'capital',monto_capital,'interes',monto_interes,'importe',monto_cuota,
 'abonoConfirmado',monto_cuota-saldo,'saldo',saldo,
 'desglosePropuesto',CASE WHEN saldo>0 AND saldo<monto_cuota AND estado NOT IN ('ANULADA','SUSTITUIDA') THEN
 sgi_finanzas_privado.fn_prepago_desglosar_parcial_v1(monto_capital,monto_interes,monto_cuota-saldo,'INTERES_PRIMERO_PROPUESTA_V1') END)
 ORDER BY numero_cuota),'[]'::jsonb) detalle
 INTO q FROM base;
 r:=sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta);
 IF q.cantidad>0 THEN
  dif_cap:=coalesce(p.capital_apertura_prepago,p.capital_financiado)-q.capital;
  dif_int:=p.monto_interes_total-q.interes;
  dif_total:=p.monto_total_financiado-q.importe;
  IF dif_cap IS DISTINCT FROM 0::numeric OR dif_int IS DISTINCT FROM 0::numeric OR dif_total IS DISTINCT FROM 0::numeric
   OR q.cantidad<>p.numero_cuotas THEN motivos:=motivos||jsonb_build_array('DIFERENCIA_CRONOGRAMA'); END IF;
 ELSIF p.estado='ACTIVO' THEN motivos:=motivos||jsonb_build_array('SIN_CUOTAS'); END IF;
 IF p.politica_financiera_snapshot IS NULL THEN motivos:=motivos||jsonb_build_array('CONTRATO_SIN_SNAPSHOT'); END IF;
 IF q.parciales>0 THEN motivos:=motivos||jsonb_build_array('CUOTAS_PARCIALES'); END IF;
 IF q.exigibles>0 THEN motivos:=motivos||jsonb_build_array('CUOTAS_EXIGIBLES'); END IF;
 IF q.adelantadas>0 THEN motivos:=motivos||jsonb_build_array('CUOTAS_ADELANTADAS'); END IF;
 IF (r->>'pagosConfirmadosSinAplicar')::numeric>0 THEN motivos:=motivos||jsonb_build_array('PAGOS_SIN_IMPUTAR'); END IF;
 IF (r->>'inicialPorConciliar')::numeric>0 THEN motivos:=motivos||jsonb_build_array('INICIAL_POR_CONCILIAR'); END IF;
 IF p.numero_version>1 THEN motivos:=motivos||jsonb_build_array('RECONSTRUCCION_MULTIVERSION_PENDIENTE'); END IF;
 RETURN jsonb_build_object('idVenta',p_venta,'idPlan',p.id_plan_pago,'version',p.numero_version,'estadoPlan',p.estado,
 'fechaCorte',corte,'diferenciaCapital',dif_cap,'diferenciaInteres',dif_int,'diferenciaTotal',dif_total,
 'cantidadCuotasRegistradas',q.cantidad,'cantidadCuotasPactadas',p.numero_cuotas,
 'cuotasParciales',q.parciales,'cuotasExigiblesAlCorte',q.exigibles,'cuotasAdelantadas',q.adelantadas,
 'capitalCuotasAdelantadas',q.capital_adelantado,'interesCuotasAdelantadas',q.interes_adelantado,
 'motivos',motivos,'cuotas',q.detalle,'vinculante',false,'permiteRegularizarAutomaticamente',false);
END $function$;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_cronograma_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_operacion jsonb;
  v_items jsonb := '[]'::jsonb;
  v_cuotas jsonb;
  v_movimientos jsonb;
  v_estados jsonb;
  v_plan bigint;
  v_fin jsonb;
  v_reserva_confirmada numeric;
  v_plan_estado text;
  v_venta bigint;
  v_fecha_corte date := (now() AT TIME ZONE 'America/Lima')::date;
BEGIN
  -- Valida identidad, rol CLIENTE activo, cuenta habilitada y titularidad.
  -- Reutiliza la selección del plan activo y contrato vigente firmado.
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);

  FOR v_operacion IN
    SELECT DISTINCT ON ((x.value->>'id_venta')::bigint) x.value
    FROM jsonb_array_elements(v_resumen->'operaciones') AS x(value)
    ORDER BY (x.value->>'id_venta')::bigint
  LOOP
    v_venta := (v_operacion->>'id_venta')::bigint;
    v_fin := v_operacion->'financiamiento';
    v_plan := (v_fin->>'idPlanPago')::bigint;
    v_plan_estado := NULL;
    v_reserva_confirmada := NULL;

    -- Mantener historial de un plan completado sin hacerlo elegible para nuevos cobros.
    -- Solo la última versión, de una venta propia formalizada con contrato firmado.
    IF v_plan IS NULL AND v_operacion->>'modalidad'<>'CONTADO'
      AND v_operacion->>'estado_venta' IN ('CONTRATADA','COMPLETADA','CONFIRMADA') THEN
      SELECT pp.id_plan_pago,jsonb_build_object(
        'idPlanPago',pp.id_plan_pago,'codigoPlan',pp.codigo,'numeroCuotas',pp.numero_cuotas,
        'cuotasPagadas',coalesce(cu.pagadas,0),'montoVenta',pp.monto_venta,
        'inicialAdicionalPactada',pp.monto_inicial,'reservaAcreditada',pp.monto_reserva_aplicada,
        'capitalFinanciado',pp.capital_financiado,'interesTotalPactado',pp.monto_interes_total,
        'tasaInteresMensualPct',pp.tasa_interes_pct,'totalCuotasPactado',pp.monto_total_financiado,
        'saldoInicial',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0)),
        'saldoCuotas',coalesce(cu.saldo,0),'totalAplicadoCuotas',coalesce(cu.aplicado,0),
        'saldoTotal',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0))+coalesce(cu.saldo,0),
        'proximaCuota',NULL)
      INTO v_plan,v_fin
      FROM public.pag_planes_pago pp
      JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
      LEFT JOIN LATERAL (
        SELECT count(*) FILTER(WHERE z.saldo=0)::integer pagadas,coalesce(sum(z.saldo),0) saldo,
          coalesce(sum(z.monto_cuota-z.saldo),0) aplicado
        FROM (SELECT q.monto_cuota,public.fn_fin_saldo_cuota_confirmado_v1(q.id_cuota) saldo
          FROM public.pag_cuotas q JOIN public.cfg_estados_cuota eq USING(id_estado_cuota)
          WHERE q.id_plan_pago=pp.id_plan_pago AND eq.codigo<>'SUSTITUIDA') z
      ) cu ON true
      LEFT JOIN LATERAL (
        SELECT sum(a.monto_aplicado) aplicado FROM public.pag_aplicaciones_pago a
        JOIN public.cfg_tipos_aplicacion_pago ta ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND ta.codigo='INICIAL'
        JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
        JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago AND e.codigo='CONFIRMADO'
        WHERE (a.id_plan_pago=pp.id_plan_pago OR (pp.capital_apertura_prepago IS NOT NULL AND p.id_venta=v_venta
          AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v_venta)))
          AND a.id_cuota IS NULL AND a.activo
      ) ini ON true
      WHERE pp.id_venta=v_venta AND ep.codigo='COMPLETADO'
        AND (pp.es_vigente OR (NOT EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_venta=v_venta AND h.es_vigente)
          AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x
          WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)))
        AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
          WHERE ct.id_venta=v_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE');
    END IF;
    v_cuotas := '[]'::jsonb;
    v_movimientos := '[]'::jsonb;
    v_estados := jsonb_build_object(
      'cantidad',0,'pendientes',0,'parciales',0,'vencidas',0,
      'pagadas',0,'anuladas',0,'atrasadas',0,'proximas7Dias',0,
      'montoAtrasado',0,'montoProximo',0,'discrepanciasRegistro',0
    );

    IF v_plan IS NOT NULL THEN
      -- Defensa adicional: jamás utilizar un plan desvinculado de la venta
      -- previamente autorizada por el procedimiento privado del Portal.
      IF NOT EXISTS (
        SELECT 1 FROM public.pag_planes_pago pp
        JOIN public.cfg_estados_plan_pago ep
          ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
          AND ep.codigo IN ('ACTIVO','COMPLETADO')
        WHERE pp.id_plan_pago=v_plan AND pp.id_venta=v_venta
          AND ( (ep.codigo='ACTIVO' AND pp.es_vigente) OR (ep.codigo='COMPLETADO' AND (pp.es_vigente OR (NOT EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_venta=v_venta AND h.es_vigente) AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)))) )
          AND EXISTS (
            SELECT 1 FROM public.ven_contratos ct
            JOIN public.cfg_estados_contrato ec
              ON ec.id_estado_contrato=ct.id_estado_contrato
              AND ec.codigo='VIGENTE'
            WHERE ct.id_venta=v_venta AND ct.fecha_firma IS NOT NULL
          )
      ) THEN
        RAISE EXCEPTION 'PORTAL_PLAN_NO_AUTORIZADO|Plan inconsistente.';
      END IF;

      SELECT ep.codigo,least(pp.monto_reserva_aplicada,greatest(0,
        CASE WHEN v.id_reserva IS NULL THEN 0 ELSE public.fn_sep_credito_venta_confirmado_v1(v.id_venta,v.id_reserva) END))
      INTO v_plan_estado,v_reserva_confirmada
      FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
      JOIN public.ven_ventas v USING(id_venta) WHERE pp.id_plan_pago=v_plan AND v.id_venta=v_venta;

      WITH cuotas_base AS (
        SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,
          c.monto_capital,c.monto_interes,c.monto_cuota,
          ec.codigo AS estado_registrado,
          public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) AS saldo
        FROM public.pag_cuotas c
        JOIN public.cfg_estados_cuota ec
          ON ec.id_estado_cuota=c.id_estado_cuota
        WHERE c.id_plan_pago=v_plan
      ),
      clasificadas AS (
        SELECT b.*,
          public.fn_crm_clasificar_cuota_v1(
            b.estado_registrado,b.monto_cuota,
            b.monto_cuota-b.saldo,b.fecha_vencimiento,v_fecha_corte
          ) AS estado
        FROM cuotas_base b
      ), revision AS (
        SELECT c.*,coalesce(rv.monto,0) monto_revision,coalesce(rv.a_tiempo,0)>=c.saldo AND c.saldo>0 AS protegido
        FROM clasificadas c LEFT JOIN LATERAL (SELECT max(d.monto) monto,max(d.monto) FILTER(WHERE d.fecha_recepcion<=c.fecha_vencimiento AND d.fecha_operacion<=c.fecha_vencimiento) a_tiempo FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(v_plan) d WHERE d.id_cuota=c.id_cuota) rv ON true
      )
      SELECT
        coalesce(jsonb_agg(jsonb_build_object(
          'idCuota',c.id_cuota,'numero',c.numero_cuota,
          'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
          'capital',c.monto_capital,'interes',c.monto_interes,
          'montoCuota',c.monto_cuota,
          'abonadoConfirmado',c.monto_cuota-c.saldo,
          'saldoCuota',(c.estado->>'saldoCuota')::numeric,
          'estadoCalculado',c.estado->>'estadoCalculado',
          'enRevision',c.saldo>0 AND c.monto_revision>0 AND c.estado->>'estadoCalculado' NOT IN ('ANULADA','SUSTITUIDA'),
          'montoEnRevision',least(greatest(c.saldo,0),c.monto_revision),
          'revisionATiempo',c.protegido,
          'estadoRegistrado',c.estado->>'estadoRegistrado',
          'estadoDifiereRegistro',(c.estado->>'estadoDifiereRegistro')::boolean,
          'cuotaAtrasada',((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido),
          'diasMora',CASE WHEN c.protegido THEN 0 ELSE (c.estado->>'diasMora')::integer END,
          'proxima7Dias',((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido)
        ) ORDER BY c.numero_cuota,c.id_cuota),'[]'::jsonb),
        jsonb_build_object(
          'cantidad',count(*)::integer,
          'enRevision',count(*) FILTER(WHERE c.saldo>0 AND c.monto_revision>0 AND c.estado->>'estadoCalculado' NOT IN ('ANULADA','SUSTITUIDA'))::integer,
          'pendientes',count(*) FILTER (WHERE c.estado->>'estado'='PENDIENTE')::integer,
          'parciales',count(*) FILTER (WHERE c.estado->>'estado'='PARCIAL')::integer,
          'vencidas',count(*) FILTER (WHERE c.estado->>'estado'='VENCIDA')::integer,
          'pagadas',count(*) FILTER (WHERE c.estado->>'estado'='PAGADA')::integer,
          'anuladas',count(*) FILTER (WHERE c.estado->>'estado'='ANULADA')::integer,
          'atrasadas',count(*) FILTER (WHERE ((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido))::integer,
          'proximas7Dias',count(*) FILTER (WHERE ((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido))::integer,
          'montoAtrasado',coalesce(sum(c.saldo) FILTER (
            WHERE ((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido)),0),
          'montoProximo',coalesce(sum(c.saldo) FILTER (
            WHERE ((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido)),0),
          'discrepanciasRegistro',count(*) FILTER (
            WHERE (c.estado->>'estadoDifiereRegistro')::boolean)::integer
        )
      INTO v_cuotas,v_estados
      FROM revision c;

      -- Movimientos: únicamente la porción de pagos CONFIRMADOS que fue
      -- efectivamente aplicada; no el importe completo del voucher.
      -- No se devuelven rutas de Storage, hash ni archivos internos.
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'idAplicacion',a.id_aplicacion_pago,
        'codigoPago',sgi_finanzas_privado.fn_codigo_fin_v1('PAG',CASE ta.codigo WHEN 'INICIAL' THEN 'INI' WHEN 'CUOTA' THEN 'CUO' ELSE 'OTR' END,p.id_pago,p.fecha_creacion),
        'tipo',ta.codigo,
        'numeroCuota',c.numero_cuota,
        'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
        'fechaAplicacion',to_char(a.fecha_aplicacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
        'montoAplicado',a.monto_aplicado
      ) ORDER BY a.fecha_aplicacion DESC,a.id_aplicacion_pago DESC),'[]'::jsonb)
      INTO v_movimientos
      FROM public.pag_aplicaciones_pago a
      JOIN public.pag_pagos p
        ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
        AND (p.id_venta=v_venta OR p.id_venta IS NULL)
      JOIN public.cfg_estados_pago ep
        ON ep.id_estado_pago=p.id_estado_pago AND ep.codigo='CONFIRMADO'
      JOIN public.cfg_tipos_aplicacion_pago ta
        ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
        AND ta.codigo IN ('CUOTA','INICIAL','AMORTIZACION_CAPITAL','INTERES_DEVENGADO')
      LEFT JOIN public.pag_cuotas c
        ON c.id_cuota=a.id_cuota AND c.id_plan_pago=a.id_plan_pago
      WHERE (a.id_plan_pago=v_plan OR (p.id_venta=v_venta
          AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v_venta)
          AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex
             WHERE ex.id_plan_nuevo=v_plan OR ex.id_plan_anterior=v_plan)))
        AND a.activo
        AND ((ta.codigo IN ('INICIAL','AMORTIZACION_CAPITAL','INTERES_DEVENGADO') AND a.id_cuota IS NULL)
          OR (ta.codigo='CUOTA' AND c.id_cuota IS NOT NULL));
      IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex
          WHERE ex.id_plan_nuevo=v_plan OR ex.id_plan_anterior=v_plan) THEN
        v_fin:=v_fin||jsonb_build_object('prepago',sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(v_venta)-'cuotas');
      END IF;
    END IF;

    IF v_plan IS NOT NULL AND v_fin IS NOT NULL THEN
      SELECT v_fin||jsonb_build_object(
        'tipoTasaContractual',CASE WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaEfectivaAnualPct')='number' THEN 'TEA'
          WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaNominalAnualPct')='number' THEN 'TNA' ELSE 'NO_VERIFICADA' END,
        'tasaEfectivaAnualPct',CASE WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaEfectivaAnualPct')='number' THEN (pp.politica_financiera_snapshot->>'tasaEfectivaAnualPct')::numeric
          WHEN jsonb_typeof(pp.politica_financiera_snapshot->'tasaNominalAnualPct')='number' THEN round((power(1+(pp.politica_financiera_snapshot->>'tasaNominalAnualPct')::numeric/1200,12)-1)*100,12)
          ELSE round((power(1+pp.tasa_interes_pct/100,12)-1)*100,12) END)
      INTO v_fin FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=v_plan AND pp.id_venta=v_venta;
    END IF;

    -- TCEA referencial del financiamiento original, no de la política hoy vigente.
    IF v_plan IS NOT NULL AND v_fin IS NOT NULL THEN
      v_fin:=v_fin||coalesce((SELECT jsonb_build_object('tceaReferencialPct',
       sgi_finanzas_privado.fn_fin_tcea_flujos_v1(h.capital_financiado,h.fecha_inicio,
         array_agg(c.fecha_vencimiento ORDER BY c.numero_cuota),array_agg(c.monto_cuota ORDER BY c.numero_cuota)),
       'tceaIncluyeOtrosCargos',false)
      FROM public.pag_planes_pago h JOIN public.pag_cuotas c USING(id_plan_pago)
      WHERE h.id_venta=v_venta AND h.numero_version=1 GROUP BY h.id_plan_pago),'{}'::jsonb);
    END IF;
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'idVenta',v_venta,
      'codigoVenta',v_operacion->>'codigo_venta',
      'proyecto',v_operacion->>'proyecto',
      'manzana',v_operacion->>'manzana',
      'numeroLote',v_operacion->>'numero_lote',
      'modalidad',v_operacion->>'modalidad',
      'estadoVenta',v_operacion->>'estado_venta',
      'precioVenta',v_operacion->'precio_venta',
      'montoContadoAcreditado',v_operacion->'monto_contado_acreditado',
      'pagoContadoCompleto',v_operacion->'pago_contado_completo',
      'estadoPlan',v_plan_estado,
      'reservaConfirmada',v_reserva_confirmada,
      'financiamiento',v_fin,
      'cuotas',v_cuotas,
      'resumenEstados',v_estados,
      'movimientosConfirmados',v_movimientos
    ));
  END LOOP;

  RETURN jsonb_build_object(
    'items',v_items,'total',jsonb_array_length(v_items),
    'moneda','PEN','fechaCorte',to_char(v_fecha_corte,'YYYY-MM-DD'),
    'fuente','APLICACIONES_CONFIRMADAS',
    'advertenciaInicial','El saldo de inicial adicional sin aplicación confirmada es un importe por conciliar, no una mora automática.',
    'advertenciaPagos','Los vouchers pendientes, rechazados o pagos no aplicados no reducen los saldos.'
  );
END;
$function$;
COMMIT;
