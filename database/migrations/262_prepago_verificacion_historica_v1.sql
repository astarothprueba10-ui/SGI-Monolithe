-- 262: regularización histórica auditada, separada del snapshot original.
BEGIN;
CREATE TABLE sgi_finanzas_privado.pag_condiciones_historicas_verificadas_v1(
 id_verificacion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_plan_origen bigint NOT NULL REFERENCES public.pag_planes_pago(id_plan_pago),
 id_contrato_archivo bigint NOT NULL REFERENCES public.ven_contratos_archivos(id_contrato_archivo),
 id_objeto uuid NOT NULL, version_objeto text NOT NULL, actualizado_objeto timestamptz NOT NULL,
 tipo_tasa text NOT NULL CHECK(tipo_tasa IN ('TNA','TEA')),
 tasa_anual_pct numeric(16,12) NOT NULL CHECK(tasa_anual_pct BETWEEN 0 AND 100),
 tasa_nominal_equivalente_pct numeric(16,12) NOT NULL,
 id_verificador bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 12 AND 500),
 verificado_en timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_finanzas_privado.pag_condiciones_historicas_verificadas_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_finanzas_privado.pag_condiciones_historicas_verificadas_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(p_plan bigint)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT jsonb_build_object('sistemaAmortizacion','FRANCES','moneda','PEN','tasaNominalAnualPct',h.tasa_nominal_equivalente_pct,
   'origen','VERIFICACION_CONTRACTUAL','idVerificacion',h.id_verificacion,'tipoTasaContractual',h.tipo_tasa)
   || CASE WHEN h.tipo_tasa='TEA' THEN jsonb_build_object('tasaEfectivaAnualPct',h.tasa_anual_pct) ELSE '{}'::jsonb END
 FROM public.pag_planes_pago actual
 JOIN public.pag_planes_pago origen ON origen.id_venta=actual.id_venta AND origen.numero_version=1
 JOIN LATERAL (SELECT * FROM sgi_finanzas_privado.pag_condiciones_historicas_verificadas_v1 v WHERE v.id_plan_origen=origen.id_plan_pago ORDER BY v.id_verificacion DESC LIMIT 1) h ON true
 JOIN public.ven_contratos_archivos ar ON ar.id_contrato_archivo=h.id_contrato_archivo AND ar.vigente
 JOIN public.ven_contratos ct ON ct.id_contrato=ar.id_contrato AND ct.id_venta=actual.id_venta
 JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato AND ec.codigo='VIGENTE'
 JOIN storage.objects o ON o.id=h.id_objeto AND o.name=ar.clave_archivo AND o.bucket_id='contratos-firmados-private'
   AND o.version=h.version_objeto AND o.updated_at=h.actualizado_objeto
 WHERE actual.id_plan_pago=p_plan AND ct.fecha_firma=origen.fecha_inicio
 AND actual.tasa_interes_pct=round(h.tasa_nominal_equivalente_pct/12,6)
 AND EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones a WHERE a.id_contrato=ct.id_contrato AND a.id_contrato_archivo=ar.id_contrato_archivo AND a.firma_revisada)
$$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_verificar_historico_v1(p_actor bigint,p_venta bigint,p_archivo bigint,p_tipo text,p_tasa numeric,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE p public.pag_planes_pago%ROWTYPE; doc record; q record; tna numeric; saldo numeric; intereses numeric:=0; total numeric:=0; n integer:=0; anterior date; ver bigint; audit bigint;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 IF NOT public.fn_fin_gerencia_autorizada_v1(p_actor) THEN RAISE EXCEPTION 'PREPAGO_DENEGADO|Solo Gerencia puede verificar condiciones contractuales.'; END IF;
 IF p_tipo IS NULL OR p_tipo NOT IN ('TNA','TEA') OR p_tasa IS NULL OR p_tasa::text IN ('NaN','Infinity','-Infinity') OR p_tasa NOT BETWEEN 0 AND 100 OR p_tasa<>round(p_tasa,12)
 OR p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 12 AND 500 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Ingrese la tasa contractual y el sustento de la verificación.'; END IF;
 SELECT * INTO p FROM public.pag_planes_pago WHERE id_venta=p_venta AND es_vigente AND numero_version=1 FOR UPDATE;
 IF NOT FOUND OR p.politica_financiera_snapshot IS NOT NULL THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|No es un plan histórico original pendiente de verificación.'; END IF;
 IF sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(p.id_plan_pago) IS NOT NULL THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Las condiciones ya fueron verificadas.'; END IF;
 SELECT ar.id_contrato_archivo,o.id objeto,o.version version_objeto,o.updated_at actualizado_objeto INTO doc
 FROM public.ven_contratos_archivos ar JOIN public.ven_contratos ct USING(id_contrato)
 JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
 JOIN storage.objects o ON o.name=ar.clave_archivo AND o.bucket_id='contratos-firmados-private'
 WHERE ar.id_contrato_archivo=p_archivo AND ar.vigente AND ct.id_venta=p_venta AND ct.fecha_firma=p.fecha_inicio AND ec.codigo='VIGENTE'
 AND o.version IS NOT NULL AND o.updated_at IS NOT NULL AND o.metadata->>'size'=ar.tamano_bytes::text
 AND o.metadata->>'mimetype'='application/pdf'
 AND EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones a WHERE a.id_contrato=ct.id_contrato AND a.id_contrato_archivo=ar.id_contrato_archivo AND a.firma_revisada);
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Falta un PDF firmado vigente y revisado.'; END IF;
 tna:=CASE WHEN p_tipo='TEA' THEN round((power(1+p_tasa/100,1::numeric/12)-1)*1200,12) ELSE p_tasa END;
 IF p.tasa_interes_pct IS DISTINCT FROM round(tna/12,6) THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|La tasa declarada no coincide con la tasa mensual registrada.'; END IF;
 saldo:=p.capital_financiado; anterior:=p.fecha_inicio;
 FOR q IN SELECT * FROM public.pag_cuotas WHERE id_plan_pago=p.id_plan_pago ORDER BY numero_cuota LOOP
  n:=n+1;
  IF q.numero_cuota<>n OR q.fecha_vencimiento<=anterior OR q.monto_capital<=0 OR q.monto_capital>saldo
   OR q.monto_interes IS DISTINCT FROM round(saldo*tna/1200,2) OR q.monto_cuota IS DISTINCT FROM q.monto_capital+q.monto_interes
  THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|La tasa o distribución contractual no coincide con el cronograma.'; END IF;
  saldo:=saldo-q.monto_capital; intereses:=intereses+q.monto_interes; total:=total+q.monto_cuota; anterior:=q.fecha_vencimiento;
 END LOOP;
 IF saldo<>0 OR n<>p.numero_cuotas OR intereses<>p.monto_interes_total OR total<>p.monto_total_financiado THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Existen diferencias de capital o intereses; requieren una conciliación separada.'; END IF;
 INSERT INTO sgi_finanzas_privado.pag_condiciones_historicas_verificadas_v1(id_plan_origen,id_contrato_archivo,id_objeto,version_objeto,actualizado_objeto,tipo_tasa,tasa_anual_pct,tasa_nominal_equivalente_pct,id_verificador,motivo)
 VALUES(p.id_plan_pago,p_archivo,doc.objeto,doc.version_objeto,doc.actualizado_objeto,p_tipo,p_tasa,tna,p_actor,btrim(p_motivo)) RETURNING id_verificacion INTO ver;
 SELECT public.sp_registrar_auditoria(p_actor,'FINANCIAMIENTO'::varchar,'CONDICIONES_HISTORICAS_VERIFICADAS'::varchar,'PLAN_PAGO'::varchar,p.id_plan_pago::varchar,'EXITOSO'::varchar,'Verificación contractual sin modificación de saldos'::varchar,jsonb_build_object('idVerificacion',ver,'idArchivo',p_archivo,'tipoTasa',p_tipo,'tasaAnualPct',p_tasa,'motivo',btrim(p_motivo))) INTO audit;
 IF audit IS NULL THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|No se pudo registrar la auditoría.'; END IF;
 RETURN jsonb_build_object('idVerificacion',ver,'verificado',true,'modificoSaldos',false);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(bigint),sgi_finanzas_privado.sp_fin_prepago_verificar_historico_v1(bigint,bigint,bigint,text,numeric,text) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_verificar_historico_v1(bigint,bigint,bigint,text,numeric,text) TO sigi_app_user,sgi_backend_user;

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
    -- Solo primera version hasta adaptar la contabilidad historica.
    IF v_plan.numero_version<>1 OR (v_operacion->'financiamiento'->>'saldoInicial')::numeric IS DISTINCT FROM 0::numeric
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
      WHERE p.id_plan_pago=v_plan.id_plan_pago AND (e.codigo='REGISTRADO'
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
    IF v_plan.numero_version=1 THEN
      v_resumen:=sgi_finanzas_privado.fn_prepago_base_original_fecha_v1(p_actor,p_venta,p_fecha);
      RETURN v_resumen||jsonb_build_object('inicioPeriodoOriginal',v_resumen->'fechaCorteHipotetica');
    END IF;
    IF v_plan.capital_apertura_prepago IS NULL OR (v_operacion->'financiamiento'->>'saldoInicial')::numeric IS DISTINCT FROM 0::numeric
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
 RETURN resultado||jsonb_build_object('idVenta',p_venta,'idPlan',plan.id_plan_pago,'version',plan.numero_version,'moneda','PEN','modalidad',p_modalidad,
 'politica','ESCENARIO','soloEstimacion',true,'cuotasSupuestas',to_jsonb(supuestas),'cuotasAnticipadas',to_jsonb(anticipadas),
 'advertencia','Proyección condicional según la tasa y cronograma registrados; no es un importe autorizado para depósito. Si hay comprobantes en revisión, supone su aprobación. Si la fecha proyectada es futura, el cálculo corresponde a ese período.');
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
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE items jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 WITH base AS (
 SELECT pp.id_plan_pago,pp.id_venta,v.codigo codigo_venta,pp.numero_version,
 pp.tasa_interes_pct,(pp.politica_financiera_snapshot IS NOT NULL OR sgi_finanzas_privado.fn_prepago_snapshot_historico_v1(pp.id_plan_pago) IS NOT NULL) AS tiene_snapshot,
 EXISTS(SELECT 1 FROM public.ven_contratos c JOIN public.cfg_estados_contrato e USING(id_estado_contrato)
 WHERE c.id_venta=pp.id_venta AND c.fecha_firma IS NOT NULL AND e.codigo='VIGENTE') AS contrato_firmado,
 EXISTS(SELECT 1 FROM public.ven_contratos c JOIN public.cfg_estados_contrato e USING(id_estado_contrato)
 JOIN public.ven_contratos_aprobaciones a USING(id_contrato)
 JOIN public.ven_contratos_archivos ar ON ar.id_contrato_archivo=a.id_contrato_archivo AND ar.id_contrato=c.id_contrato
 WHERE c.id_venta=pp.id_venta AND c.fecha_firma IS NOT NULL AND e.codigo='VIGENTE' AND a.firma_revisada AND ar.vigente) AS evidencia_firma,
 coalesce(q.parciales,0) parciales,coalesce(q.exigibles,0) exigibles,coalesce(q.adelantadas,0) adelantadas,
 ((sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(pp.id_venta)->>'inicialPorConciliar')::numeric IS DISTINCT FROM 0::numeric
 OR (pp.monto_reserva_aplicada>0 AND (v.id_reserva IS NULL OR coalesce(public.fn_sep_credito_venta_confirmado_v1(pp.id_venta,v.id_reserva),0)<pp.monto_reserva_aplicada))
 OR EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
 WHERE p.id_venta=pp.id_venta AND p.id_plan_pago IS NOT NULL AND (e.codigo='REGISTRADO' OR (e.codigo='CONFIRMADO' AND p.monto IS DISTINCT FROM
 (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo))))) pagos_por_conciliar
 FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
 JOIN public.ven_ventas v USING(id_venta)
 LEFT JOIN LATERAL (
 SELECT count(*) FILTER(WHERE z.saldo>0 AND z.saldo<z.monto_cuota) parciales,
 count(*) FILTER(WHERE z.saldo>0 AND z.fecha_vencimiento<=(now() AT TIME ZONE 'America/Lima')::date) exigibles,
 count(*) FILTER(WHERE z.saldo=0 AND z.fecha_vencimiento>(now() AT TIME ZONE 'America/Lima')::date) adelantadas
 FROM (SELECT c.monto_cuota,c.fecha_vencimiento,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
 WHERE c.id_plan_pago=pp.id_plan_pago AND ec.codigo<>'ANULADA') z
 ) q ON true
 WHERE pp.es_vigente AND ep.codigo='ACTIVO'
 )
 SELECT coalesce(jsonb_agg(to_jsonb(b)||jsonb_build_object('requiereRevisionContractual',NOT b.tiene_snapshot OR NOT b.evidencia_firma)
 ORDER BY b.id_venta),'[]'::jsonb) INTO items FROM base b;
 RETURN jsonb_build_object('items',items,'total',jsonb_array_length(items),'diagnostico',true,
 'advertencia','Indicadores de revision; no prueban por si solos la elegibilidad ni la tasa contractual.');
END $function$;
COMMIT;
