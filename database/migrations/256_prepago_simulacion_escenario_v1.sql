-- 256: simulación condicional de planes históricos matemáticamente consistentes.
-- No fabrica snapshots contractuales, no cambia fechas ni registra dinero.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_portal_prepago_escenario_v1(p_actor bigint,p_venta bigint,p_modalidad text,p_abono numeric)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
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
 resultado:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(capital,abono,tasa,cuota,inicio,inicio,corte,fechas,interes,p_modalidad);
 RETURN resultado||jsonb_build_object('idVenta',p_venta,'idPlan',plan.id_plan_pago,'version',plan.numero_version,'moneda','PEN','modalidad',p_modalidad,
 'politica','ESCENARIO','soloEstimacion',true,'cuotasSupuestas',to_jsonb(supuestas),'cuotasAnticipadas',to_jsonb(anticipadas),
 'advertencia','Proyección condicional según la tasa y cronograma registrados; no es un importe autorizado para depósito. Si hay comprobantes en revisión, supone su aprobación. Si la fecha proyectada es futura, el cálculo corresponde a ese período.');
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_portal_prepago_escenario_v1(bigint,bigint,text,numeric) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(p_actor bigint, p_venta bigint, p_modalidad text, p_abono numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE b jsonb; r jsonb; fechas date[]; v_abono numeric;
BEGIN
 BEGIN
  b:=sgi_finanzas_privado.sp_portal_prepago_base_v2(p_actor,p_venta);
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'PREPAGO_CONCILIACION|%' THEN RAISE; END IF;
  RETURN sgi_finanzas_privado.fn_portal_prepago_escenario_v1(p_actor,p_venta,p_modalidad,p_abono);
 END;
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
COMMIT;
