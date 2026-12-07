-- 263: liquidación a capital y numeración contractual de lectores.
-- Conserva IDs y números locales para el motor. No activa ejecución monetaria global.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(b jsonb,p_modalidad text)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog,sgi_finanzas_privado AS $$
DECLARE dev numeric; ahorro numeric;
BEGIN
 IF p_modalidad IS DISTINCT FROM 'LIQUIDACION_TOTAL' THEN RETURN b; END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 IF (b->>'capitalDespues')::numeric<>0 OR jsonb_array_length(b->'cuotas')<>0 THEN RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Liquidacion parcial.'; END IF;
 IF b ? 'interesDevengadoCondonado' THEN
  IF (b->>'interesDevengado')::numeric<>0 OR (b->>'interesDevengadoCondonado')::numeric<0
    OR (b->>'ahorroTotalIntereses')::numeric IS DISTINCT FROM (b->>'ahorroEstimado')::numeric+(b->>'interesDevengadoCondonado')::numeric THEN
   RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Condonacion inconsistente.'; END IF;
  RETURN b;
 END IF;
 dev:=(b->>'interesDevengado')::numeric; ahorro:=(b->>'ahorroEstimado')::numeric;
 b:=b||jsonb_build_object('interesDevengado',0,'montoReferencialDeposito',(b->>'capitalExtraordinario')::numeric,
 'interesDevengadoCondonado',dev,'ahorroTotalIntereses',ahorro+dev,'politicaLiquidacion','SOLO_CAPITAL_V1');
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 RETURN b;
END $$;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_numero_contractual_v1(p_cuota bigint)
RETURNS integer LANGUAGE sql STABLE STRICT SET search_path=pg_catalog,public,pg_temp AS $$
 WITH RECURSIVE cadena AS (
  SELECT c.id_plan_pago,c.fecha_vencimiento,c.numero_cuota,0 nivel,ARRAY[c.id_plan_pago] visitados FROM public.pag_cuotas c WHERE c.id_cuota=p_cuota
  UNION ALL
  SELECT v.id_plan_anterior,c.fecha_vencimiento,c.numero_cuota,c.nivel+1,c.visitados||v.id_plan_anterior
  FROM cadena c JOIN sgi_finanzas_privado.pag_versiones_prepago_v1 v ON v.id_plan_nuevo=c.id_plan_pago
  WHERE NOT v.id_plan_anterior=ANY(c.visitados)
 )
 SELECT coalesce((SELECT q.numero_cuota FROM cadena c JOIN public.pag_cuotas q ON q.id_plan_pago=c.id_plan_pago AND q.fecha_vencimiento=c.fecha_vencimiento ORDER BY c.nivel DESC,q.id_cuota LIMIT 1),
 (SELECT numero_cuota FROM public.pag_cuotas WHERE id_cuota=p_cuota))
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(jsonb,text),sgi_finanzas_privado.fn_prepago_numero_contractual_v1(bigint) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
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
 SELECT jsonb_typeof(coalesce(politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(id_plan_pago))->'tasaEfectivaAnualPct')='number' INTO es_tea FROM public.pag_planes_pago WHERE id_plan_pago=(b->>'idPlan')::bigint AND id_venta=p_venta;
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
 RETURN sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,p_modalidad)||jsonb_build_object('idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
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
 plan.politica_financiera_snapshot:=coalesce(plan.politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(plan.id_plan_pago));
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
 RETURN sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(resultado,p_modalidad)||jsonb_build_object('idVenta',p_venta,'idPlan',plan.id_plan_pago,'version',plan.numero_version,'moneda','PEN','modalidad',p_modalidad,
 'politica','ESCENARIO','soloEstimacion',true,'cuotasSupuestas',to_jsonb(supuestas),'cuotasAnticipadas',to_jsonb(anticipadas),
 'advertencia','Proyección condicional según la tasa y cronograma registrados; no es un importe autorizado para depósito. Si hay comprobantes en revisión, supone su aprobación. Si la fecha proyectada es futura, el cálculo corresponde a ese período.');
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_backoffice_prepago_proyectar_v1(p_actor bigint, p_venta bigint, p_modalidad text, p_abono numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE b jsonb; r jsonb; original jsonb; fechas date[]; v_abono numeric;
BEGIN
 b:=sgi_finanzas_privado.fn_backoffice_prepago_base_v1(p_actor,p_venta);
 SELECT array_agg(x.value::date ORDER BY x.ord) INTO fechas
 FROM jsonb_array_elements_text(b->'vencimientos') WITH ORDINALITY x(value,ord);
 IF p_modalidad='LIQUIDACION_TOTAL' AND p_abono IS NOT NULL
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|La liquidacion total no recibe monto.'; END IF;
 v_abono:=CASE WHEN p_modalidad='LIQUIDACION_TOTAL' THEN (b->>'capitalPendiente')::numeric ELSE p_abono END;
 IF EXISTS(SELECT 1 FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=(b->>'idPlan')::bigint AND jsonb_typeof(coalesce(pp.politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(pp.id_plan_pago))->'tasaEfectivaAnualPct')='number') THEN
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    (now() AT TIME ZONE 'America/Lima')::date,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad);
 ELSE
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    (now() AT TIME ZONE 'America/Lima')::date,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad);
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),'vencimiento',c.fecha_vencimiento,
  'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota) ORDER BY c.numero_cuota),'[]'::jsonb)
 INTO original FROM public.pag_cuotas c WHERE c.id_plan_pago=(b->>'idPlan')::bigint AND c.fecha_vencimiento=ANY(fechas);
 RETURN sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,p_modalidad)||jsonb_build_object('cuotasOriginales',original,'cantidadCuotasOriginales',cardinality(fechas),
    'cuotaOriginalReferencia',b->'cuotaReferencia','idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
    'moneda',b->'moneda','modalidad',p_modalidad,'politica','BORRADOR',
    'advertencia','Estimacion con metodo de devengo por validar; no es orden de deposito ni liquidacion vinculante.');
END;
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_backoffice_prepago_base_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_resumen jsonb;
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
    PERFORM sgi_finanzas_privado.fn_backoffice_prepago_permiso_v1(p_actor,p_venta);
    SELECT pp.id_plan_pago,pp.numero_version,pp.capital_financiado,pp.capital_apertura_prepago,pp.fecha_inicio,
        pp.monto_interes_total,
        pp.numero_cuotas,pp.tasa_interes_pct,pp.politica_financiera_snapshot,
        pp.monto_reserva_aplicada,pp.id_moneda, v.id_reserva
    INTO v_plan FROM public.pag_planes_pago pp
    JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
    JOIN public.ven_ventas v USING(id_venta)
    JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
    JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
    WHERE pp.id_venta=p_venta AND pp.es_vigente AND ep.codigo='ACTIVO'
      AND mv.requiere_plan_pago AND ev.codigo IN ('CONTRATADA','CONFIRMADA')
      AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
        JOIN public.ven_contratos_aprobaciones ca USING(id_contrato)
        JOIN public.ven_contratos_archivos ar ON ar.id_contrato_archivo=ca.id_contrato_archivo AND ar.id_contrato=ct.id_contrato
        WHERE ct.id_venta=p_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE' AND ca.firma_revisada AND ar.vigente);
    IF NOT FOUND
    THEN RAISE EXCEPTION 'PREPAGO_NO_ELEGIBLE|Financiamiento activo requerido.'; END IF;
    v_resumen:=sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta);
    IF (v_plan.numero_version>1 AND v_plan.capital_apertura_prepago IS NULL)
      OR (v_resumen->>'inicialPorConciliar')::numeric IS DISTINCT FROM 0::numeric
      OR sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(p_venta,NULL::bigint)
      OR (v_plan.monto_reserva_aplicada>0 AND
        (v_plan.id_reserva IS NULL OR coalesce(public.fn_sep_credito_venta_confirmado_v1(p_venta,v_plan.id_reserva),0)<v_plan.monto_reserva_aplicada))
    THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Inicial, reserva o historial requiere conciliacion.'; END IF;
    v_plan.politica_financiera_snapshot:=coalesce(v_plan.politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(v_plan.id_plan_pago));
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
    IF v_plan.numero_version>1 THEN
    v_previo:=sgi_finanzas_privado.fn_prepago_origen_persistido_v1(v_plan.id_plan_pago);
    SELECT coalesce(jsonb_agg(jsonb_build_object('numero',c.numero_cuota,'vencimiento',c.fecha_vencimiento,
      'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota) ORDER BY c.numero_cuota),'[]'::jsonb)
      INTO v_cuotas FROM public.pag_cuotas c WHERE c.id_plan_pago=v_plan.id_plan_pago;
    v_origen:=sgi_finanzas_privado.fn_prepago_validar_origen_v1(v_previo,v_plan.capital_apertura_prepago,
      v_plan.fecha_inicio,v_tasa,v_plan.monto_interes_total,v_cuotas);
    ELSE v_origen:=v_plan.fecha_inicio; END IF;
    v_corte:=v_plan.fecha_inicio;
    v_fecha_anterior:=v_corte;
    v_saldo:=coalesce(v_plan.capital_apertura_prepago,v_plan.capital_financiado);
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
      v_esperado:=CASE WHEN v_numero=1 AND v_previo->>'metodo'='TASA_EFECTIVA_PERIODO_V3' THEN round(v_saldo*(power(1+v_tasa/1200,(q.fecha_vencimiento-v_plan.fecha_inicio)::numeric/nullif(q.fecha_vencimiento-v_origen,0))-1),2) WHEN v_numero=1 THEN round(v_saldo*v_tasa*(q.fecha_vencimiento-v_plan.fecha_inicio)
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

      WITH RECURSIVE cadena AS (
        SELECT v_plan AS id_plan_pago,ARRAY[v_plan] visitados
        UNION ALL SELECT v.id_plan_anterior,c.visitados||v.id_plan_anterior FROM cadena c JOIN sgi_finanzas_privado.pag_versiones_prepago_v1 v ON v.id_plan_nuevo=c.id_plan_pago WHERE NOT v.id_plan_anterior=ANY(c.visitados)
      ), cuotas_base AS (
        SELECT c.id_cuota,sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota) numero_cuota,c.fecha_vencimiento,
          c.monto_capital,c.monto_interes,c.monto_cuota,
          ec.codigo AS estado_registrado,
          public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) AS saldo
        FROM public.pag_cuotas c
        JOIN public.cfg_estados_cuota ec
          ON ec.id_estado_cuota=c.id_estado_cuota
        WHERE c.id_plan_pago=v_plan OR (c.id_plan_pago IN (SELECT id_plan_pago FROM cadena) AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA') AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)=0)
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
        'codigoPago',sgi_finanzas_privado.fn_codigo_fin_v1('PAG',CASE ta.codigo WHEN 'INICIAL' THEN 'INI' WHEN 'CUOTA' THEN 'CUO' WHEN 'AMORTIZACION_CAPITAL' THEN 'PRE' WHEN 'INTERES_DEVENGADO' THEN 'PRE' ELSE 'OTR' END,p.id_pago,p.fecha_creacion),
        'tipo',ta.codigo,
        'numeroCuota',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),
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
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_vouchers_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_operaciones jsonb;
  v_metodos jsonb;
  v_comprobantes jsonb;
BEGIN
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVenta',(op.value->>'id_venta')::bigint,
    'codigoVenta',op.value->>'codigo_venta',
    'proyecto',op.value->>'proyecto',
    'manzana',op.value->>'manzana',
    'numeroLote',op.value->>'numero_lote',
    'planActivo',(op.value->'financiamiento'->>'idPlanPago') IS NOT NULL,
    'idPlan',(op.value->'financiamiento'->>'idPlanPago')::bigint,
    'saldoInicial',coalesce((op.value->'financiamiento'->>'saldoInicial')::numeric,0),
    'cuotas',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idCuota',c.id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),
        'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
        'saldo',public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota),
        'enRevision',sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(c.id_plan_pago,c.id_cuota,NULL::uuid) IS NULL
      ) ORDER BY c.numero_cuota)
      FROM public.pag_cuotas c
      JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
      WHERE c.id_plan_pago=(op.value->'financiamiento'->>'idPlanPago')::bigint
        AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA')
        AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
    ),'[]'::jsonb)
  ) ORDER BY (op.value->>'id_venta')::bigint),'[]'::jsonb)
  INTO v_operaciones
  FROM jsonb_array_elements(v_resumen->'operaciones') op(value);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idMetodoPago',m.id_metodo_pago,'nombre',m.nombre,'codigo',m.codigo)
    ORDER BY m.id_metodo_pago),'[]'::jsonb)
  INTO v_metodos
  FROM public.cfg_metodos_pago m WHERE m.activo;

  WITH autorizadas AS (
    SELECT DISTINCT (o.value->>'id_venta')::bigint AS id_venta
    FROM jsonb_array_elements(v_resumen->'operaciones') o(value)
  ), cargas AS (
    SELECT c.id_venta,c.id_cuota,c.id_pago,c.id_voucher,
      'CUOTA'::text AS destino
    FROM public.pag_cargas_voucher_cuota c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT c.id_venta,NULL::bigint,c.id_pago,c.id_voucher,
      'INICIAL'::text
    FROM public.pag_cargas_voucher_inicial_v1 c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT a.id_venta,NULL::bigint,x.id_pago,x.id_voucher,'PREPAGO'::text
    FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
    WHERE a.estado IN ('APLICADA','REVERTIDA')
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVoucher',v.id_voucher,'codigoVoucher',sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUO' WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INI' WHEN c.destino='PREPAGO' THEN 'PRE' WHEN p.id_reserva IS NOT NULL THEN 'SEP' ELSE 'OTR' END,v.id_voucher,v.fecha_creacion),
    'idVenta',p.id_venta,'codigoVenta',venta.codigo,
    'destino',c.destino,'numeroCuota',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(q.id_cuota),'idCuota',q.id_cuota,'idPlan',p.id_plan_pago,
    'estadoPrepago',CASE WHEN c.destino='PREPAGO' THEN (SELECT a.estado FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x USING(id_solicitud) WHERE x.id_pago=p.id_pago) END,
    'monto',p.monto,'metodoPago',mp.nombre,'cuentaDeclarada',(SELECT c.nombre FROM public.fin_cuentas_financieras c WHERE c.id_cuenta_financiera=p.id_cuenta_declarada),
    'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRegistro',to_char(v.fecha_carga AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRevision',CASE WHEN v.fecha_validacion IS NULL THEN NULL
      ELSE to_char(v.fecha_validacion AT TIME ZONE 'America/Lima','YYYY-MM-DD') END,
    'estadoVoucher',ev.codigo,'estadoPago',ep.codigo,
    'montoAplicado',coalesce((
      SELECT sum(a.monto_aplicado)
      FROM public.pag_aplicaciones_pago a
      WHERE a.id_pago=p.id_pago AND a.id_plan_pago=p.id_plan_pago
        AND a.activo AND ep.codigo='CONFIRMADO'
    ),0),
    'numeroOperacion',p.numero_operacion,
    'nombreArchivo',v.nombre_archivo_original,
    'motivoRechazo',CASE WHEN ev.codigo='RECHAZADO' THEN v.motivo_rechazo ELSE NULL END
  ) ORDER BY v.fecha_carga DESC,v.id_voucher DESC),'[]'::jsonb)
  INTO v_comprobantes
  FROM cargas c
  JOIN autorizadas propia ON propia.id_venta=c.id_venta
  JOIN public.pag_vouchers v ON v.id_voucher=c.id_voucher
    AND v.id_pago=c.id_pago AND v.activo
  JOIN public.pag_pagos p ON p.id_pago=c.id_pago
    AND p.id_venta=c.id_venta AND p.id_reserva IS NULL
  JOIN public.ven_ventas venta ON venta.id_venta=p.id_venta
  JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
  JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
  LEFT JOIN public.pag_cuotas q ON q.id_cuota=c.id_cuota
    AND q.id_plan_pago=p.id_plan_pago;

  RETURN jsonb_build_object(
    'operaciones',v_operaciones,'metodos',v_metodos,
    'cuentas',CASE WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'planActivo')::boolean) THEN sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1() ELSE '[]'::jsonb END,
    'comprobantes',v_comprobantes,'total',jsonb_array_length(v_comprobantes),
    'moneda','PEN',
    'advertencia','Registrar un voucher no acredita ni descuenta una cuota. Finanzas revisa el archivo y solo las aplicaciones confirmadas reducen el saldo.'
  );
END;
$function$;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_resumen_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_persona bigint; v_nombre text; v_items jsonb;
BEGIN
 SELECT u.id_persona, concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)
 INTO v_persona,v_nombre
 FROM public.seg_usuarios u
 JOIN public.core_personas per ON per.id_persona=u.id_persona AND per.activo
 JOIN public.cfg_estados_usuario eu ON eu.id_estado_usuario=u.id_estado_usuario
  AND eu.activo AND eu.permite_acceso
 WHERE u.id_usuario=p_actor AND p_actor>0
   AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
   AND EXISTS(
     SELECT 1 FROM public.seg_usuarios_roles ur
     JOIN public.seg_roles rr ON rr.id_rol=ur.id_rol AND rr.codigo='CLIENTE'
       AND rr.activo
     WHERE ur.id_usuario=u.id_usuario AND ur.activo
   );
 IF v_persona IS NULL THEN
   RAISE EXCEPTION 'PORTAL_ACCESO_DENEGADO|Identidad cliente no autorizada.';
 END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(t)||CASE WHEN t.financiamiento IS NULL AND t.modalidad<>'CONTADO'
 AND t.estado_venta IN ('CONTRATADA','CONFIRMADA','COMPLETADA')
 AND EXISTS(SELECT 1 FROM public.pag_planes_pago p JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
  WHERE p.id_venta=t.id_venta AND p.es_vigente AND ep.codigo='COMPLETADO'
  AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex WHERE ex.id_plan_anterior=p.id_plan_pago OR ex.id_plan_nuevo=p.id_plan_pago)
  AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
    WHERE ct.id_venta=t.id_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE'))
 THEN jsonb_build_object('prepago',sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(t.id_venta)-'cuotas') ELSE '{}'::jsonb END ORDER BY t.id_venta),'[]'::jsonb)
 INTO v_items
 FROM (
  SELECT v.id_venta,v.codigo AS codigo_venta,
   ev.codigo AS estado_venta,
   pro.nombre AS proyecto,pro.distrito,pro.provincia,pro.departamento,
   l.numero AS numero_lote,l.codigo AS codigo_lote,l.area_m2,
   m.codigo AS manzana,e.nombre AS etapa,
   v.precio_venta,
   mv.codigo AS modalidad,
   CASE WHEN mv.codigo='CONTADO' THEN coalesce(co.acreditado,0) ELSE NULL END AS monto_contado_acreditado,
   CASE WHEN mv.codigo='CONTADO' AND ev.codigo IN ('CONFIRMADA','CONTRATADA','COMPLETADA')
     AND v.precio_venta>0 AND coalesce(co.acreditado,0)>=v.precio_venta
     AND NOT EXISTS (SELECT 1 FROM public.ven_ventas_medios_pago mp
       WHERE mp.id_venta=v.id_venta AND mp.estado_revision='PENDIENTE')
   THEN true ELSE false END AS pago_contado_completo,
   CASE WHEN pp.id_plan_pago IS NULL THEN NULL
     ELSE jsonb_build_object(
       'idPlanPago',pp.id_plan_pago,
       'codigoPlan',pp.codigo,
       'numeroCuotas',pp.numero_cuotas,
       'cuotasPagadas',coalesce(cu.cuotas_pagadas,0),
       'montoVenta',pp.monto_venta,
       'inicialAdicionalPactada',pp.monto_inicial,
       'reservaAcreditada',pp.monto_reserva_aplicada,
       'capitalFinanciado',pp.capital_financiado,
       'interesTotalPactado',pp.monto_interes_total,
       'tasaInteresMensualPct',pp.tasa_interes_pct,
       'totalCuotasPactado',pp.monto_total_financiado,
       'saldoInicial',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0)),
       'saldoCuotas',coalesce(cu.saldo_cuotas,0),
       'totalAplicadoCuotas',coalesce(cu.aplicado_cuotas,0),
       'saldoTotal',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0))
          + coalesce(cu.saldo_cuotas,0),
       'proximaCuota',CASE WHEN prox.id_cuota IS NULL THEN NULL
           ELSE jsonb_build_object(
            'idCuota',prox.id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(prox.id_cuota),
            'fechaVencimiento',to_char(prox.fecha_vencimiento,'YYYY-MM-DD'),
            'monto',prox.monto_cuota,'saldo',prox.saldo,
            'estado',CASE WHEN prox.fecha_vencimiento<
                       (now() AT TIME ZONE 'America/Lima')::date THEN 'VENCIDA'
                         WHEN prox.saldo<prox.monto_cuota THEN 'PARCIAL'
                         ELSE 'PENDIENTE' END)
         END
     )||CASE WHEN pp.capital_apertura_prepago IS NOT NULL OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex WHERE ex.id_plan_anterior=pp.id_plan_pago OR ex.id_plan_nuevo=pp.id_plan_pago) THEN jsonb_build_object('prepago',
       sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(v.id_venta)-'cuotas') ELSE '{}'::jsonb END END AS financiamiento
  FROM public.crm_clientes cl
  JOIN public.ven_ventas_clientes vc ON vc.id_cliente=cl.id_cliente
  JOIN public.ven_ventas v ON v.id_venta=vc.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.inm_proyectos pro ON pro.id_proyecto=l.id_proyecto
  LEFT JOIN public.inm_manzanas m ON m.id_manzana=l.id_manzana
  LEFT JOIN public.inm_etapas e ON e.id_etapa=m.id_etapa
  LEFT JOIN LATERAL (
    SELECT coalesce(sum(pg.monto),0)
      + CASE WHEN v.id_reserva IS NOT NULL
         THEN coalesce(public.fn_sep_credito_venta_confirmado_v1(v.id_venta,v.id_reserva),0)
         ELSE 0 END AS acreditado
    FROM public.pag_pagos pg
    JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago AND ep.codigo='CONFIRMADO'
    WHERE pg.id_venta=v.id_venta AND pg.id_reserva IS NULL AND pg.id_moneda=v.id_moneda
      AND EXISTS (SELECT 1 FROM public.fin_movimientos fm
        JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
        JOIN public.fin_categorias fc ON fc.id_categoria=fm.id_categoria
        WHERE fm.id_pago=pg.id_pago AND em.codigo='CONFIRMADO'
          AND fc.codigo='INGRESO_VENTA_LOTE' AND fm.monto=pg.monto)
  ) co ON mv.codigo='CONTADO'
  LEFT JOIN LATERAL (
    SELECT p.* FROM public.pag_planes_pago p
    JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=p.id_estado_plan_pago
      AND ep.codigo='ACTIVO'
    WHERE p.id_venta=v.id_venta AND p.es_vigente
      AND EXISTS (
       SELECT 1 FROM public.ven_contratos ct
       JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
         AND ec.codigo='VIGENTE'
       WHERE ct.id_venta=v.id_venta AND ct.fecha_firma IS NOT NULL
      )
    ORDER BY p.numero_version DESC,p.id_plan_pago DESC LIMIT 1
  ) pp ON true
  LEFT JOIN LATERAL (
    SELECT count(*) FILTER(WHERE z.saldo=0)::integer AS cuotas_pagadas,
       coalesce(sum(z.saldo),0) AS saldo_cuotas,
       coalesce(sum(greatest(0,z.monto_cuota-z.saldo)),0) AS aplicado_cuotas
    FROM (
      SELECT c.monto_cuota,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo
      FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
      WHERE c.id_plan_pago=pp.id_plan_pago AND ec.codigo<>'SUSTITUIDA'
    ) z
  ) cu ON pp.id_plan_pago IS NOT NULL
  LEFT JOIN LATERAL (
    SELECT coalesce(sum(a.monto_aplicado),0) aplicado
    FROM public.pag_aplicaciones_pago a
    JOIN public.cfg_tipos_aplicacion_pago tp
      ON tp.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND tp.codigo='INICIAL'
    JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
    JOIN public.cfg_estados_pago st ON st.id_estado_pago=p.id_estado_pago
      AND st.codigo='CONFIRMADO'
    WHERE (a.id_plan_pago=pp.id_plan_pago OR (pp.capital_apertura_prepago IS NOT NULL AND p.id_venta=v.id_venta
       AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v.id_venta)))
      AND a.id_cuota IS NULL AND a.activo
  ) ini ON pp.id_plan_pago IS NOT NULL
  LEFT JOIN LATERAL (
    SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,c.monto_cuota,
       public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) AS saldo
    FROM public.pag_cuotas c
    JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
    WHERE c.id_plan_pago=pp.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA')
      AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
    ORDER BY c.fecha_vencimiento,c.numero_cuota,c.id_cuota LIMIT 1
  ) prox ON pp.id_plan_pago IS NOT NULL
  WHERE cl.id_persona=v_persona AND cl.activo
 ) t;
 RETURN jsonb_build_object(
   'cliente',jsonb_build_object('nombreMostrar',v_nombre),
   'operaciones',v_items,
   'fechaConsulta',to_char(now() AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
   'moneda','PEN');
END;
$function$;
CREATE OR REPLACE FUNCTION public.sp_crm_cronograma_venta_v3(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_plan public.pag_planes_pago%ROWTYPE;
 v_codigo text;
 v_estado_plan text;
 v_cuotas jsonb;
 v_registros integer;
 v_calculo jsonb;
 v_fecha_base date;
 v_tasa numeric:=10::numeric/1200;
 v_mensual numeric;
BEGIN
 IF NOT COALESCE(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false)
 THEN
   RAISE EXCEPTION 'VENTA_NO_DISPONIBLE|Venta fuera de su cartera autorizada.';
 END IF;
 SELECT codigo INTO v_codigo FROM public.ven_ventas WHERE id_venta=p_venta;
 SELECT * INTO v_plan FROM public.pag_planes_pago
 WHERE id_venta=p_venta ORDER BY es_vigente DESC,numero_version DESC,id_plan_pago DESC
 LIMIT 1;
 IF v_plan.id_plan_pago IS NULL THEN
   RETURN jsonb_build_object('idVenta',p_venta,'codigoVenta',v_codigo,
     'tipoCronograma','SIN_PLAN','items','[]'::jsonb);
 END IF;
 SELECT codigo INTO v_estado_plan FROM public.cfg_estados_plan_pago
 WHERE id_estado_plan_pago=v_plan.id_estado_plan_pago;
 SELECT count(*) INTO v_registros FROM public.pag_cuotas
 WHERE id_plan_pago=v_plan.id_plan_pago;

 IF v_estado_plan='PENDIENTE' AND v_registros>0 THEN
   RAISE EXCEPTION 'PLAN_INCONSISTENTE|Un plan pendiente no puede contener cuotas exigibles.';
 END IF;
 IF v_registros>0 AND (v_plan.capital_apertura_prepago IS NOT NULL OR COALESCE(
      v_plan.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%',false))
 THEN
   IF v_registros<>v_plan.numero_cuotas
      OR (SELECT COALESCE(SUM(monto_capital),0) FROM public.pag_cuotas
          WHERE id_plan_pago=v_plan.id_plan_pago)<>coalesce(v_plan.capital_apertura_prepago,v_plan.capital_financiado)
      OR (SELECT COALESCE(SUM(monto_interes),0) FROM public.pag_cuotas
          WHERE id_plan_pago=v_plan.id_plan_pago)<>v_plan.monto_interes_total
      OR (SELECT COALESCE(SUM(monto_cuota),0) FROM public.pag_cuotas
          WHERE id_plan_pago=v_plan.id_plan_pago)<>v_plan.monto_total_financiado
   THEN
     RAISE EXCEPTION 'PLAN_INCONSISTENTE|El cronograma firmado V2 tiene cuotas incompletas o diferencias monetarias.';
   END IF;
 END IF;
 IF v_registros>0 THEN

   SELECT COALESCE(jsonb_agg(jsonb_build_object(
     'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),
     'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
     'capital',c.monto_capital,'interes',c.monto_interes,
     'cuota',c.monto_cuota,'estado',e.codigo,
     'fechaPagoCompleto',c.fecha_pago_completo
   ) ORDER BY c.numero_cuota),'[]'::jsonb)
   INTO v_cuotas FROM public.pag_cuotas c
   JOIN public.cfg_estados_cuota e ON e.id_estado_cuota=c.id_estado_cuota
   WHERE c.id_plan_pago=v_plan.id_plan_pago;
   RETURN jsonb_build_object(
     'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
     'tipoCronograma','REGISTRADO','numeroCuotas',v_plan.numero_cuotas,
     'capitalFinanciado',v_plan.capital_financiado,
     'interesTotal',v_plan.monto_interes_total,
     'totalCuotas',v_plan.monto_total_financiado,
     'fechaPrimeraCuota',v_plan.fecha_primera_cuota,
     'items',v_cuotas)||CASE WHEN v_plan.capital_apertura_prepago IS NOT NULL THEN
     jsonb_build_object('capitalApertura',v_plan.capital_apertura_prepago,'numeroVersion',v_plan.numero_version)
     ELSE '{}'::jsonb END;
 END IF;

 -- Nunca mostrar como exigible un plan pendiente y nunca presentar un
 -- plan activo SIN cuotas como si fuera una proyeccion valida.
 IF v_estado_plan IS DISTINCT FROM 'PENDIENTE'
    OR v_plan.fecha_primera_cuota IS NULL
    OR v_plan.capital_financiado<=0
    OR v_plan.numero_cuotas NOT BETWEEN 1 AND 36
    OR NOT COALESCE(v_plan.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_%',false)
 THEN
   RETURN jsonb_build_object(
     'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
     'tipoCronograma','SIN_CUOTAS',
     'numeroCuotas',v_plan.numero_cuotas,
     'fechaPrimeraCuota',v_plan.fecha_primera_cuota,
     'items','[]'::jsonb);
 END IF;

 v_fecha_base:=coalesce(v_plan.fecha_inicio,
        (v_plan.fecha_primera_cuota-interval '1 month')::date);
 IF v_plan.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%' THEN
   v_calculo:=public.fn_crm_generar_cronograma_frances_v2(
     v_plan.monto_venta,v_plan.monto_reserva_aplicada,v_plan.monto_inicial,
     v_plan.numero_cuotas,v_fecha_base);
   IF (v_calculo->>'capitalFinanciado')::numeric<>v_plan.capital_financiado
      OR (v_calculo->>'interesTotal')::numeric<>v_plan.monto_interes_total
      OR (v_calculo->>'totalCuotas')::numeric<>v_plan.monto_total_financiado
   THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|El cronograma proyectado no coincide con el plan pactado.';
   END IF;
   RETURN jsonb_build_object(
     'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
     'tipoCronograma','PROYECTADO','numeroCuotas',v_plan.numero_cuotas,
     'capitalFinanciado',v_plan.capital_financiado,
     'interesTotal',v_plan.monto_interes_total,
     'totalCuotas',v_plan.monto_total_financiado,
     'fechaPrimeraCuota',v_calculo->'fechaPrimeraCuota',
     'tasaAnualNominal',10,
     'advertencia','Proyeccion orientativa no exigible. La aprobacion del contrato fija la fecha base de vencimientos.',
     'items',v_calculo->'items');
 END IF;

 -- La proyeccion de V1 preserva su tasa y redondeo historicos.
 -- Solo se corrige la generacion de fechas: se anclan al primer dia base.
 v_mensual:=round(v_plan.capital_financiado*v_tasa/
     (1-power(1+v_tasa,-v_plan.numero_cuotas)),2);
 WITH RECURSIVE amort(n,saldo_inicio,interes,capital,cuota) AS (
   SELECT 1,(v_plan.capital_financiado+0::numeric),
     round(v_plan.capital_financiado*v_tasa,2),
     CASE WHEN v_plan.numero_cuotas=1 THEN v_plan.capital_financiado
        ELSE round(v_mensual-round(v_plan.capital_financiado*v_tasa,2),2) END,
     CASE WHEN v_plan.numero_cuotas=1 THEN
       v_plan.capital_financiado+round(v_plan.capital_financiado*v_tasa,2)
       ELSE v_mensual END
   UNION ALL
   SELECT a.n+1,r.saldo,round(r.saldo*v_tasa,2),
      CASE WHEN a.n+1=v_plan.numero_cuotas THEN r.saldo
      ELSE least(r.saldo,round(v_mensual-round(r.saldo*v_tasa,2),2)) END,
      CASE WHEN a.n+1=v_plan.numero_cuotas
      THEN r.saldo+round(r.saldo*v_tasa,2) ELSE v_mensual END
   FROM amort a
   CROSS JOIN LATERAL(SELECT greatest(0,a.saldo_inicio-a.capital) saldo) r
   WHERE a.n<v_plan.numero_cuotas
 )
 SELECT COALESCE(jsonb_agg(jsonb_build_object(
   'numero',n,
   'fechaVencimiento',to_char((v_fecha_base+make_interval(months=>n))::date,'YYYY-MM-DD'),
   'capital',capital,'interes',interes,'cuota',cuota,'estado','PROYECTADA'
 ) ORDER BY n),'[]'::jsonb) INTO v_cuotas
 FROM amort;
 RETURN jsonb_build_object(
   'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
   'tipoCronograma','PROYECTADO','numeroCuotas',v_plan.numero_cuotas,
   'capitalFinanciado',v_plan.capital_financiado,
   'fechaPrimeraCuota',to_char((v_fecha_base+interval '1 month')::date,'YYYY-MM-DD'),
   'tasaAnualNominal',10,
   'advertencia','Proyeccion historica no exigible. Las cuotas definitivas requieren aprobacion de firma.',
   'items',v_cuotas);
END;
$function$;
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
 coalesce(jsonb_agg(jsonb_build_object('idCuota',id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(id_cuota),'vencimiento',fecha_vencimiento,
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
 IF p.politica_financiera_snapshot IS NULL AND sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(p.id_plan_pago) IS NULL THEN motivos:=motivos||jsonb_build_array('CONTRATO_SIN_SNAPSHOT'); END IF;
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
 'verificacionHistorica',sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(p.id_plan_pago),
 'documentosFirmados',(SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('idArchivo',ar.id_contrato_archivo,'nombre',ar.nombre_archivo_original)),'[]'::jsonb) FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato) JOIN public.ven_contratos_aprobaciones a USING(id_contrato) JOIN public.ven_contratos_archivos ar ON ar.id_contrato_archivo=a.id_contrato_archivo AND ar.id_contrato=ct.id_contrato WHERE ct.id_venta=p_venta AND ec.codigo='VIGENTE' AND a.firma_revisada AND ar.vigente),
 'capitalCuotasAdelantadas',q.capital_adelantado,'interesCuotasAdelantadas',q.interes_adelantado,
 'motivos',motivos,'cuotas',q.detalle,'vinculante',false,'permiteRegularizarAutomaticamente',false);
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE p public.pag_planes_pago%ROWTYPE; estado text;
 inicial numeric; por_imputar numeric; extraordinario numeric; devengo numeric;
 cuotas jsonb; historial jsonb; saldo numeric; vencido numeric; parcial boolean;
 saldo_capital numeric; intereses numeric; ahorro numeric; corte date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 SELECT * INTO p FROM public.pag_planes_pago WHERE id_venta=p_venta AND es_vigente;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Venta sin plan vigente.'; END IF;
 SELECT codigo INTO estado FROM public.cfg_estados_plan_pago WHERE id_estado_plan_pago=p.id_estado_plan_pago;
 -- La inicial y los prepagos pertenecen a toda la venta, no exclusivamente al plan actual.
 SELECT coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='INICIAL' AND a.id_cuota IS NULL),0),
 coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='AMORTIZACION_CAPITAL'),0),
 coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='INTERES_DEVENGADO'),0)
 INTO inicial,extraordinario,devengo
 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
 JOIN public.pag_pagos pg ON pg.id_pago=a.id_pago AND pg.id_plan_pago=a.id_plan_pago
 JOIN public.cfg_estados_pago e ON e.id_estado_pago=pg.id_estado_pago AND e.codigo='CONFIRMADO'
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_pago AND pp.id_venta=pg.id_venta
 WHERE pg.id_venta=p_venta AND a.activo;
 SELECT coalesce(sum(greatest(0,pg.monto-coalesce(ap.total,0))),0) INTO por_imputar
 FROM public.pag_pagos pg JOIN public.cfg_estados_pago e USING(id_estado_pago)
 LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) total FROM public.pag_aplicaciones_pago a
 WHERE a.id_pago=pg.id_pago AND a.activo) ap ON true
 WHERE pg.id_venta=p_venta AND pg.id_plan_pago IS NOT NULL AND e.codigo='CONFIRMADO';
 -- El saldo contable bruto de una cuota sustituida NO significa pago; el saldo exigible es cero.
 WITH datos AS (
 SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,c.monto_capital,c.monto_interes,c.monto_cuota,
 ec.codigo estado_cuota,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) bruto
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
 WHERE c.id_plan_pago=p.id_plan_pago
 ), oblig AS (
 SELECT d.*,CASE WHEN estado IN ('ACTIVO','COMPLETADO') AND d.estado_cuota NOT IN ('ANULADA','SUSTITUIDA')
 THEN d.bruto ELSE 0 END exigible FROM datos d
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('idCuota',id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(id_cuota),'vencimiento',fecha_vencimiento,
 'capital',monto_capital,'interes',monto_interes,'importe',monto_cuota,'estadoRegistrado',estado_cuota,
 'abonadoConfirmado',monto_cuota-bruto,'saldoBruto',bruto,'saldoExigible',exigible) ORDER BY numero_cuota),'[]'::jsonb),
 coalesce(sum(exigible),0),coalesce(sum(exigible) FILTER(WHERE fecha_vencimiento<corte),0),
 coalesce(bool_or(exigible>0 AND exigible<monto_cuota),false),
 coalesce(sum(monto_capital) FILTER(WHERE exigible=monto_cuota AND exigible>0),0),
 coalesce(sum(monto_interes) FILTER(WHERE exigible=monto_cuota AND exigible>0),0)
 INTO cuotas,saldo,vencido,parcial,saldo_capital,intereses FROM oblig;
 -- Sin regla aprobada para descomponer pagos parciales no inventar capital/interes.
 IF parcial OR estado NOT IN ('ACTIVO','COMPLETADO') THEN saldo_capital:=NULL; intereses:=NULL; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idPlan',pp.id_plan_pago,'version',pp.numero_version,
 'vigente',pp.es_vigente,'estado',ep.codigo,'capitalContractual',pp.capital_financiado,
 'capitalApertura',coalesce(pp.capital_apertura_prepago,pp.capital_financiado),
 'interesPlan',pp.monto_interes_total,'totalPlan',pp.monto_total_financiado,'fechaCierre',pp.fecha_cierre,
 'motivoCierre',pp.motivo_cierre) ORDER BY pp.numero_version),'[]'::jsonb)
 INTO historial FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
 WHERE pp.id_venta=p_venta;
 SELECT coalesce(sum(e.ahorro_intereses),0) INTO ahorro
 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e
 JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
 JOIN public.pag_pagos pg ON pg.id_pago=e.id_pago
 JOIN public.cfg_estados_pago st ON st.id_estado_pago=pg.id_estado_pago AND st.codigo='CONFIRMADO'
 WHERE a.id_venta=p_venta AND a.estado='APLICADA';
 RETURN jsonb_build_object('idVenta',p_venta,'idPlan',p.id_plan_pago,'estadoPlan',estado,'version',p.numero_version,
 'capitalContractual',p.capital_financiado,'capitalApertura',coalesce(p.capital_apertura_prepago,p.capital_financiado),
 'capitalPendiente',saldo_capital,'interesesPendientes',intereses,'saldoExigible',saldo,'saldoVencido',vencido,
 'inicialPactada',p.monto_inicial,'inicialConfirmadaHistorica',inicial,
 'inicialPorConciliar',greatest(0,p.monto_inicial-inicial),'reservaAplicada',p.monto_reserva_aplicada,
 'pagosConfirmadosSinAplicar',por_imputar,'capitalExtraordinarioConfirmado',extraordinario,
 'interesDevengadoConfirmado',devengo,'ahorroIntereses',ahorro,'cuotasParciales',parcial,
 'cuotas',cuotas,'versiones',historial,'fechaCorte',corte);
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_encolar_aviso_pago_v1(p_pago bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 INSERT INTO sgi_finanzas_privado.avisos_correo_pago_v1(id_pago,evento,id_persona,id_venta,id_reserva,referencia,codigo_pago,proyecto,lote,concepto,monto,moneda,fecha_operacion,motivo)
 SELECT p.id_pago,CASE ep.codigo WHEN 'REGISTRADO' THEN 'RECIBIDO' WHEN 'CONFIRMADO' THEN 'CONFIRMADO' ELSE 'RECHAZADO' END,
   coalesce(re.id_persona,tit.id_persona),ve.id_venta,re.id_reserva,
   coalesce(re.codigo,ve.codigo),p.codigo,pr.nombre,l.codigo,
   CASE WHEN re.id_reserva IS NOT NULL THEN 'Separación de lote'
     WHEN cuotas.numeros IS NOT NULL THEN CASE WHEN cuotas.cantidad>1 THEN 'Cuotas N.º ' ELSE 'Cuota N.º ' END||cuotas.numeros
     WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_pago=p.id_pago) THEN 'Inicial de financiamiento'
     WHEN pre.modalidad='LIQUIDACION_TOTAL' THEN 'Liquidación anticipada'
     WHEN pre.modalidad='REDUCIR_PLAZO' THEN 'Amortización · reducir plazo'
     WHEN pre.modalidad='REDUCIR_CUOTA' THEN 'Amortización · reducir cuota'
     WHEN mv.codigo='CONTADO' THEN 'Venta al contado'
     WHEN p.id_plan_pago IS NOT NULL THEN 'Pago de financiamiento'
     ELSE 'Pago de venta' END,
   p.monto,mon.codigo,(p.fecha_operacion AT TIME ZONE 'America/Lima')::date,
   CASE WHEN ep.codigo='ANULADO' THEN coalesce(nullif(btrim(vr.motivo_rechazo),''),'Consulta con la inmobiliaria para revisar tu comprobante.') END
 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago)
 JOIN public.cfg_monedas mon USING(id_moneda)
 LEFT JOIN public.pag_planes_pago pp ON pp.id_plan_pago=p.id_plan_pago
 LEFT JOIN public.ven_reservas re ON re.id_reserva=p.id_reserva
 LEFT JOIN public.ven_ventas ve ON ve.id_venta=coalesce(p.id_venta,pp.id_venta)
 LEFT JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=ve.id_modalidad_venta
 JOIN public.inm_lotes l ON l.id_lote=coalesce(re.id_lote,ve.id_lote)
 JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 LEFT JOIN LATERAL (
   SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
   JOIN public.core_personas pe ON pe.id_persona=cl.id_persona AND pe.activo
   WHERE vc.id_venta=ve.id_venta AND cl.activo
   AND (vc.titular OR EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=p.id_usuario_registro AND u.id_persona=cl.id_persona))
   ORDER BY EXISTS(SELECT 1 FROM public.seg_usuarios u WHERE u.id_usuario=p.id_usuario_registro AND u.id_persona=cl.id_persona) DESC,vc.titular DESC,vc.id_venta_cliente LIMIT 1
 ) tit ON true
 LEFT JOIN LATERAL (
   SELECT string_agg(sgi_finanzas_privado.fn_prepago_numero_contractual_v1(q.id_cuota)::text,', ' ORDER BY q.numero_cuota) numeros,count(*) cantidad
   FROM (SELECT DISTINCT coalesce(d.id_cuota,c.id_cuota) id_cuota FROM public.pag_cargas_voucher_cuota c
   LEFT JOIN sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d USING(id_carga) WHERE c.id_pago=p.id_pago) ds
   JOIN public.pag_cuotas q USING(id_cuota)
 ) cuotas ON true
 LEFT JOIN LATERAL (SELECT s.modalidad FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_pago=p.id_pago LIMIT 1) pre ON true
 LEFT JOIN LATERAL (
   SELECT v.motivo_rechazo FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
   WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='RECHAZADO' ORDER BY v.id_voucher DESC LIMIT 1
 ) vr ON true
 WHERE p.id_pago=p_pago AND p.monto>0 AND coalesce(re.id_persona,tit.id_persona) IS NOT NULL
 AND (
  (ep.codigo='REGISTRADO' AND EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='PENDIENTE'))
  OR (ep.codigo='CONFIRMADO'
    AND (NOT EXISTS(SELECT 1 FROM public.pag_vouchers v WHERE v.id_pago=p.id_pago AND v.activo)
      OR EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='APROBADO'))
    AND (p.id_reserva IS NOT NULL OR p.id_plan_pago IS NULL OR coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0)>=p.monto))
  -- La cola de rechazo 220 conserva los rechazos de financiación; no duplicar.
  OR (ep.codigo='ANULADO' AND (p.id_plan_pago IS NULL OR p.id_reserva IS NOT NULL) AND p.fecha_confirmacion IS NULL AND EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) WHERE v.id_pago=p.id_pago AND v.activo AND ev.codigo='RECHAZADO'))
 )
 ON CONFLICT(id_pago,evento) DO NOTHING;
END $function$;
COMMIT;
