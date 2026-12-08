-- 266: política operativa y compatibilidad de cronogramas históricos.
-- No modifica pagos, contratos, snapshots originales ni saldos.
BEGIN;
-- Política operativa única. Retirar borrador, sin atribuir aprobación a un usuario ficticio.
ALTER TABLE sgi_finanzas_privado.pag_politicas_prepago_v1 DROP CONSTRAINT pag_politicas_prepago_v1_estado_check;
ALTER TABLE sgi_finanzas_privado.pag_politicas_prepago_v1 ADD CONSTRAINT pag_politicas_prepago_v1_estado_check CHECK(estado IN ('BORRADOR','APROBADA','OPERATIVA','RETIRADA'));
ALTER TABLE sgi_finanzas_privado.pag_politicas_prepago_v1 ADD CONSTRAINT pag_politicas_prepago_v1_operativa_check CHECK(estado<>'OPERATIVA' OR (referencia_aprobacion IS NOT NULL AND length(btrim(referencia_aprobacion))>0));
UPDATE sgi_finanzas_privado.pag_politicas_prepago_v1 SET estado='RETIRADA' WHERE codigo='PROPUESTA_V1' AND estado='BORRADOR';
INSERT INTO sgi_finanzas_privado.pag_politicas_prepago_v1(codigo,estado,reglas,referencia_aprobacion)
VALUES('OPERATIVA_V1','OPERATIVA',jsonb_build_object(
 'tasa','SNAPSHOT_O_CRONOGRAMA_HISTORICO_CONCILIADO','devengo','TNA_PRORRATA_O_TEA_PERIODO',
 'fechaEfectiva','FECHA_ABONO_BANCARIO_VERIFICADA','redondeo','HALF_UP_2_AJUSTE_ULTIMA_CUOTA',
 'alcanceCotizacion','PLAN_CONCILIADO_SIN_MORA_V1','activacion','COTIZACION_CONFORMIDAD_V1',
 'imputacion','INTERES_DEVENGADO_Y_CAPITAL','anticiposPrevios','PERIODO_CUBIERTO_SIN_DEVENGO_DUPLICADO',
 'liquidacion','SOLO_CAPITAL_V1','penalidadPrepago',0),'Migración 266: política operativa del sistema; no certifica texto contractual.');
CREATE UNIQUE INDEX ux_prepago_politica_operativa_v1 ON sgi_finanzas_privado.pag_politicas_prepago_v1((1)) WHERE estado IN ('APROBADA','OPERATIVA');
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_politica_habilitada_v1()
RETURNS sgi_finanzas_privado.pag_politicas_prepago_v1 LANGUAGE plpgsql STABLE SET search_path=pg_catalog,sgi_finanzas_privado AS $$
DECLARE p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
BEGIN
 SELECT * INTO p FROM sgi_finanzas_privado.pag_politicas_prepago_v1 WHERE estado='OPERATIVA' AND codigo='OPERATIVA_V1'
 AND reglas->>'devengo'='TNA_PRORRATA_O_TEA_PERIODO'
 AND reglas->>'fechaEfectiva'='FECHA_ABONO_BANCARIO_VERIFICADA'
 AND reglas->>'redondeo'='HALF_UP_2_AJUSTE_ULTIMA_CUOTA'
 AND reglas->>'alcanceCotizacion'='PLAN_CONCILIADO_SIN_MORA_V1'
 AND reglas->>'activacion'='COTIZACION_CONFORMIDAD_V1'
 AND reglas->>'anticiposPrevios'='PERIODO_CUBIERTO_SIN_DEVENGO_DUPLICADO'
 AND reglas->>'liquidacion'='SOLO_CAPITAL_V1' AND reglas->'penalidadPrepago'='0'::jsonb;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_POLITICA_NO_APROBADA|No existe una política operativa habilitada.'; END IF;
 RETURN p;
END $$;
-- Preparar catálogos requeridos; la habilitación monetaria se verifica por separado.
UPDATE public.cfg_tipos_aplicacion_pago SET activo=true WHERE codigo IN ('AMORTIZACION_CAPITAL','INTERES_DEVENGADO');
UPDATE public.cfg_estados_plan_pago SET activo=true WHERE codigo='SUSTITUIDO';
UPDATE public.cfg_estados_cuota SET activo=true WHERE codigo='SUSTITUIDA';
UPDATE public.fin_categorias SET activo=true WHERE codigo='INGRESO_PREPAGO_VENTA';
-- Compatibilidad operativa: no constituye verificación del texto de un contrato.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(p_plan bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE actual record; original record; doc record; q record; verificado jsonb; tasa numeric; saldo numeric; intereses numeric:=0; total numeric:=0; n integer:=0; anterior date;
BEGIN
 SELECT p.*,m.codigo moneda INTO actual FROM public.pag_planes_pago p JOIN public.cfg_monedas m USING(id_moneda) WHERE p.id_plan_pago=p_plan;
 IF NOT FOUND OR actual.moneda<>'PEN' THEN RETURN NULL; END IF;
 IF actual.politica_financiera_snapshot IS NOT NULL THEN RETURN actual.politica_financiera_snapshot; END IF;
 verificado:=sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(p_plan);
 IF verificado IS NOT NULL THEN RETURN verificado; END IF;
 SELECT * INTO original FROM public.pag_planes_pago WHERE id_venta=actual.id_venta AND numero_version=1;
 IF NOT FOUND OR original.politica_financiera_snapshot IS NOT NULL OR original.tasa_interes_pct IS DISTINCT FROM actual.tasa_interes_pct OR original.fecha_inicio IS NULL
 OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_condiciones_historicas_verificadas_v1 h WHERE h.id_plan_origen=original.id_plan_pago)
 THEN RETURN NULL; END IF;
 -- Solo tasas del generador historico comprobadas: cero o 10/12 nominal mensual.
 IF original.tasa_interes_pct=0 THEN tasa:=0;
 ELSIF original.tasa_interes_pct=round(10::numeric/12,6) THEN tasa:=10;
 ELSE RETURN NULL; END IF;
 SELECT ar.id_contrato_archivo,o.version version_objeto,o.updated_at actualizado_objeto INTO doc
 FROM public.ven_contratos_archivos ar JOIN public.ven_contratos ct USING(id_contrato)
 JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
 JOIN storage.objects o ON o.name=ar.clave_archivo AND o.bucket_id='contratos-firmados-private'
 WHERE ar.vigente AND ct.id_venta=actual.id_venta AND ct.fecha_firma=original.fecha_inicio AND ec.codigo='VIGENTE'
 AND o.version IS NOT NULL AND o.updated_at IS NOT NULL AND o.metadata->>'size'=ar.tamano_bytes::text AND o.metadata->>'mimetype'='application/pdf'
 AND EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones a WHERE a.id_contrato=ct.id_contrato AND a.id_contrato_archivo=ar.id_contrato_archivo AND a.firma_revisada)
 ORDER BY ar.id_contrato_archivo DESC LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 saldo:=original.capital_financiado; anterior:=original.fecha_inicio;
 FOR q IN SELECT * FROM public.pag_cuotas WHERE id_plan_pago=original.id_plan_pago ORDER BY numero_cuota LOOP
  n:=n+1;
  IF q.numero_cuota<>n OR q.fecha_vencimiento<=anterior OR q.monto_capital<=0 OR q.monto_capital>saldo
  OR q.monto_interes IS DISTINCT FROM round(saldo*tasa/1200,2)
  OR q.monto_cuota IS DISTINCT FROM q.monto_capital+q.monto_interes THEN RETURN NULL; END IF;
  saldo:=saldo-q.monto_capital; intereses:=intereses+q.monto_interes; total:=total+q.monto_cuota; anterior:=q.fecha_vencimiento;
 END LOOP;
 IF saldo<>0 OR n<>original.numero_cuotas OR intereses<>original.monto_interes_total OR total<>original.monto_total_financiado THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('sistemaAmortizacion','FRANCES','moneda','PEN','tasaNominalAnualPct',tasa,
 'origen','CRONOGRAMA_HISTORICO_CONCILIADO','tipoTasaContractual','NO_VERIFICADA','idContratoArchivo',doc.id_contrato_archivo,
 'versionObjeto',doc.version_objeto,'actualizadoObjeto',doc.actualizado_objeto);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(bigint) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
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
    IF v_hoy<v_plan.fecha_inicio THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Fecha anterior al plan.'; END IF;
    v_resumen:=sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta);
    IF (v_plan.numero_version>1 AND v_plan.capital_apertura_prepago IS NULL)
      OR (v_resumen->>'inicialPorConciliar')::numeric IS DISTINCT FROM 0::numeric
      OR sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(p_venta,NULL::bigint)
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
    IF v_plan.numero_version>1 THEN
    v_previo:=sgi_finanzas_privado.fn_prepago_origen_persistido_v1(v_plan.id_plan_pago);
    SELECT coalesce(jsonb_agg(jsonb_build_object('numero',c.numero_cuota,'vencimiento',c.fecha_vencimiento,
      'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota) ORDER BY c.numero_cuota),'[]'::jsonb)
      INTO v_cuotas FROM public.pag_cuotas c WHERE c.id_plan_pago=v_plan.id_plan_pago;
    v_origen:=sgi_finanzas_privado.fn_prepago_validar_origen_v1(v_previo,v_plan.capital_apertura_prepago,
      v_plan.fecha_inicio,v_tasa,v_plan.monto_interes_total,v_cuotas);
    ELSE v_origen:=v_plan.fecha_inicio; END IF;
    v_corte:=greatest(v_plan.fecha_inicio,v_origen);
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
      v_esperado:=CASE WHEN v_numero=1 AND v_previo->>'metodo'='TASA_EFECTIVA_PERIODO_V3' THEN round(v_saldo*(power(1+v_tasa/1200,(q.fecha_vencimiento-greatest(v_plan.fecha_inicio,v_origen))::numeric/nullif(q.fecha_vencimiento-v_origen,0))-1),2) WHEN v_numero=1 THEN round(v_saldo*v_tasa*(q.fecha_vencimiento-greatest(v_plan.fecha_inicio,v_origen))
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
DECLARE b jsonb; r jsonb; fechas date[]; v_abono numeric; es_tea boolean;
BEGIN
 b:=sgi_finanzas_privado.fn_prepago_base_version_fecha_v1(p_actor,p_venta,p_fecha);
 SELECT array_agg(x.value::date ORDER BY x.ord) INTO fechas
 FROM jsonb_array_elements_text(b->'vencimientos') WITH ORDINALITY x(value,ord);
 IF p_modalidad='LIQUIDACION_TOTAL' AND p_abono IS NOT NULL
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|La liquidacion total no recibe monto.'; END IF;
 v_abono:=CASE WHEN p_modalidad='LIQUIDACION_TOTAL' THEN (b->>'capitalPendiente')::numeric ELSE p_abono END;
 SELECT jsonb_typeof(coalesce(politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(id_plan_pago))->'tasaEfectivaAnualPct')='number' INTO es_tea FROM public.pag_planes_pago WHERE id_plan_pago=(b->>'idPlan')::bigint AND id_venta=p_venta;
 r:=sgi_finanzas_privado.fn_prepago_proyectar_periodo_cubierto_v1(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    p_fecha,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad,coalesce(es_tea,false));
 RETURN sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,p_modalidad)||jsonb_build_object('idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
    'moneda',b->'moneda','modalidad',p_modalidad,'politica','OPERATIVA_V1',
    'advertencia','Simulación sobre el cronograma vigente; confirma la cotización antes de depositar.');
END;
$function$;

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
 r:=sgi_finanzas_privado.fn_prepago_proyectar_periodo_cubierto_v1(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    (now() AT TIME ZONE 'America/Lima')::date,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad,
    EXISTS(SELECT 1 FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=(b->>'idPlan')::bigint AND jsonb_typeof(coalesce(pp.politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(pp.id_plan_pago))->'tasaEfectivaAnualPct')='number'));
 SELECT coalesce(jsonb_agg(jsonb_build_object('numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),'vencimiento',c.fecha_vencimiento,
  'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota) ORDER BY c.numero_cuota),'[]'::jsonb)
 INTO original FROM public.pag_cuotas c WHERE c.id_plan_pago=(b->>'idPlan')::bigint AND c.fecha_vencimiento=ANY(fechas);
 RETURN sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,p_modalidad)||jsonb_build_object('cuotasOriginales',original,'cantidadCuotasOriginales',cardinality(fechas),
    'cuotaOriginalReferencia',b->'cuotaReferencia','idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
    'moneda',b->'moneda','modalidad',p_modalidad,'politica','OPERATIVA_V1',
    'advertencia','Simulación sobre el cronograma vigente; confirma la cotización antes de depositar.');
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
 plan.politica_financiera_snapshot:=coalesce(plan.politica_financiera_snapshot,sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(plan.id_plan_pago));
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
 -- Solo los pagos supuestos mantienen una fecha hipotética. Los confirmados cubren su periodo sin mover la fecha de consulta.
 corte:=CASE WHEN cardinality(supuestas)>0 OR (cardinality(anticipadas)=0 AND inicio>hoy) THEN greatest(hoy,inicio) ELSE hoy END;
 IF p_modalidad='LIQUIDACION_TOTAL' AND p_abono IS NOT NULL THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|La liquidacion total no recibe monto.'; END IF;
 abono:=CASE WHEN p_modalidad='LIQUIDACION_TOTAL' THEN capital ELSE p_abono END;
 resultado:=sgi_finanzas_privado.fn_prepago_proyectar_periodo_cubierto_v1(capital,abono,tasa,cuota,inicio,inicio,corte,fechas,interes,p_modalidad,
 coalesce(jsonb_typeof(plan.politica_financiera_snapshot->'tasaEfectivaAnualPct')='number',false));
 RETURN sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(resultado,p_modalidad)||jsonb_build_object('idVenta',p_venta,'idPlan',plan.id_plan_pago,'version',plan.numero_version,'moneda','PEN','modalidad',p_modalidad,
 'politica','ESCENARIO','soloEstimacion',true,'cuotasSupuestas',to_jsonb(supuestas),'cuotasAnticipadas',to_jsonb(anticipadas),
 'advertencia','Proyección condicional según la tasa y cronograma registrados; no es un importe autorizado para depósito. Si hay comprobantes en revisión, supone su aprobación. Las cuotas confirmadas conservan su cobertura; solo los pagos supuestos pueden desplazar la fecha hipotética.');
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
 IF NOT sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','POLITICA_NO_ACTIVA','mensaje','La política de pagos extraordinarios aún no está activa.'));
 END IF;
 RETURN jsonb_build_object('habilitado',sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1(),'motivoBloqueo',motivos->0->>'mensaje','motivosBloqueo',motivos,'items',items,'metodos',metodos);
END $function$;
COMMIT;
