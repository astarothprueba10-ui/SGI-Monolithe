-- 243: proyeccion Backoffice exclusivamente de lectura, sin suplantar cliente.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_backoffice_prepago_permiso_v1(p_actor bigint,p_venta bigint)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF p_actor IS NULL OR p_venta IS NULL OR p_venta<=0 OR NOT EXISTS(
 SELECT 1 FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE u.id_usuario=p_actor AND e.activo AND e.permite_acceso AND NOT u.requiere_cambio_password
 AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now()))
 OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR coalesce(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false))
 THEN RAISE EXCEPTION 'PREPAGO_DENEGADO|Venta no disponible para la cuenta.'; END IF;
END $$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_backoffice_prepago_base_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY INVOKER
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
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(
    (b->>'capitalPendiente')::numeric,v_abono,(b->>'tasaNominalAnualPct')::numeric,
    (b->>'cuotaReferencia')::numeric,(b->>'fechaCorteHipotetica')::date,(b->>'inicioPeriodoOriginal')::date,
    (now() AT TIME ZONE 'America/Lima')::date,fechas,(b->>'interesFuturoOriginal')::numeric,p_modalidad);
 SELECT coalesce(jsonb_agg(jsonb_build_object('numero',c.numero_cuota,'vencimiento',c.fecha_vencimiento,
  'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota) ORDER BY c.numero_cuota),'[]'::jsonb)
 INTO original FROM public.pag_cuotas c WHERE c.id_plan_pago=(b->>'idPlan')::bigint AND c.fecha_vencimiento=ANY(fechas);
 RETURN r||jsonb_build_object('cuotasOriginales',original,'cantidadCuotasOriginales',cardinality(fechas),
    'cuotaOriginalReferencia',b->'cuotaReferencia','idVenta',p_venta,'idPlan',b->'idPlan','version',b->'version',
    'moneda',b->'moneda','modalidad',p_modalidad,'politica','BORRADOR',
    'advertencia','Estimacion con metodo de devengo por validar; no es orden de deposito ni liquidacion vinculante.');
END;
$function$;
-- Historial cerrado con paginacion y filtro por venta/UUID. No devuelve documentos ni datos bancarios.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_historial_atenciones_v1(p_actor bigint,p_pagina integer,p_tamano integer,p_busqueda text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE n bigint; items jsonb; q text:=lower(btrim(coalesce(p_busqueda,'')));
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 IF p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000 OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100 OR length(q)>120
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Filtro o pagina invalida.'; END IF;
 WITH base AS (
 SELECT a.id_solicitud,a.actualizado_en,sgi_finanzas_privado.fn_prepago_atencion_json_v1(a)||
 jsonb_build_object('codigoVenta',v.codigo,'planVigente',pp.es_vigente,'requiereVerificacionContractual',pp.politica_financiera_snapshot IS NULL) item
 FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_origen
 WHERE a.estado IN ('ATENDIDA','CANCELADA') AND (q='' OR strpos(lower(v.codigo),q)>0 OR strpos(a.id_solicitud::text,q)>0)
 ), pagina AS (SELECT id_solicitud,actualizado_en,item FROM base ORDER BY actualizado_en DESC,id_solicitud LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano)
 SELECT (SELECT count(*) FROM base),coalesce(jsonb_agg(item ORDER BY actualizado_en DESC,id_solicitud),'[]'::jsonb) INTO n,items FROM pagina;
 RETURN jsonb_build_object('items',items,'total',n,'pagina',p_pagina,'tamano',p_tamano);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_backoffice_prepago_permiso_v1(bigint,bigint),
 sgi_finanzas_privado.fn_backoffice_prepago_base_v1(bigint,bigint),
 sgi_finanzas_privado.sp_backoffice_prepago_proyectar_v1(bigint,bigint,text,numeric),
 sgi_finanzas_privado.sp_fin_prepago_historial_atenciones_v1(bigint,integer,integer,text)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_backoffice_prepago_proyectar_v1(bigint,bigint,text,numeric),
 sgi_finanzas_privado.sp_fin_prepago_historial_atenciones_v1(bigint,integer,integer,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
