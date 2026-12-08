-- 234: fuente de lectura versionada, sin reemplazar lectores legados aun.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('idCuota',id_cuota,'numero',numero_cuota,'vencimiento',fecha_vencimiento,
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
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_resumen_versionado_v1(p_actor bigint,p_venta bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 RETURN sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(bigint),
 sgi_finanzas_privado.sp_fin_prepago_resumen_versionado_v1(bigint,bigint)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_resumen_versionado_v1(bigint,bigint)
 TO sigi_app_user,sgi_backend_user;
COMMIT;
