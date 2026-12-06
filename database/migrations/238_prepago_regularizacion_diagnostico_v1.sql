-- 238: diagnostico de regularizacion y simulacion de imputacion parcial.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_desglosar_parcial_v1(
 p_capital numeric,p_interes numeric,p_abonado numeric,p_regla text)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE interes_pagado numeric; capital_pagado numeric;
BEGIN
 IF p_capital IS NULL OR p_interes IS NULL OR p_abonado IS NULL
 OR p_capital::text IN ('NaN','Infinity','-Infinity') OR p_interes::text IN ('NaN','Infinity','-Infinity')
 OR p_abonado::text IN ('NaN','Infinity','-Infinity')
 OR p_capital<0 OR p_interes<0 OR p_capital+p_interes<=0 OR p_abonado<0 OR p_abonado>p_capital+p_interes
 OR p_capital<>round(p_capital,2) OR p_interes<>round(p_interes,2) OR p_abonado<>round(p_abonado,2)
 OR p_regla IS DISTINCT FROM 'INTERES_PRIMERO_PROPUESTA_V1'
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Cuota o regla de simulacion invalida.'; END IF;
 interes_pagado:=least(p_abonado,p_interes);
 capital_pagado:=p_abonado-interes_pagado;
 RETURN jsonb_build_object('capitalPagado',capital_pagado,'interesPagado',interes_pagado,
 'capitalPendiente',p_capital-capital_pagado,'interesPendiente',p_interes-interes_pagado,
 'saldo',p_capital+p_interes-p_abonado,'regla',p_regla,'vinculante',false);
END $$;

-- Diagnostico por venta: no corrige diferencias, no declara mora ni modifica contrato.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(p_actor bigint,p_venta bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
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
 'motivos',motivos,'cuotas',q.detalle,'vinculante',false,'permiteRegularizarAutomaticamente',false);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_desglosar_parcial_v1(numeric,numeric,numeric,text),
 sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(bigint,bigint)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(bigint,bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
